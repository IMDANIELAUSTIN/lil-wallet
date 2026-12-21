//
//  SaltExchangeSecurityCodeCodec.swift
//  Salt
//
//  Compact, memory-hard passphrase encryption envelope (`SENC` v1) protecting
//  Cashu eCash NFC cards (Bearer "Salt Cash", Self, or P2PK Checks) and P2P
//  Bluetooth transfers with an optional sender-set Salt Exchange Security Code.
//
//  Wire format (41 bytes fixed overhead — fits comfortably inside 504B NTAG215):
//    [0..<4]     Magic: "SENC" (0x53 0x45 0x4E 0x43)
//    [4]         Profile: 0x01 = Argon2id (8 MiB, t=2, p=1), 0x02 = FastTest (1 MiB, t=2, p=1)
//    [5..<13]    8-byte CSPRNG salt
//    [13..<25]   12-byte ChaCha20-Poly1305 nonce
//    [25..<N-16] Ciphertext (raw V4 CBOR Cashu payload or UTF-8 token)
//    [N-16..<N]  16-byte Poly1305 authentication tag
//

import Foundation
import CryptoKit
import Security

enum SaltExchangeSecurityCodeError: LocalizedError, Equatable, Sendable {
    case codeTooShort(minimum: Int)
    case codeTooLong(maximum: Int)
    case invalidEnvelope
    case incorrectSecurityCode
    case randomGenerationFailed
    case encryptionFailed(String)

    var errorDescription: String? {
        switch self {
        case .codeTooShort(let minimum):
            return "Security code must be at least \(minimum) characters."
        case .codeTooLong(let maximum):
            return "Security code must be \(maximum) characters or fewer."
        case .invalidEnvelope:
            return "This Salt encrypted payload is malformed or uses an unsupported version."
        case .incorrectSecurityCode:
            return "Incorrect Salt Exchange Security Code. Please check the code with the sender and try again."
        case .randomGenerationFailed:
            return "Unable to generate cryptographic randomness on this device."
        case .encryptionFailed(let detail):
            return "Security code encryption failed: \(detail)"
        }
    }
}

enum SaltExchangeSecurityCodeCodec {
    static let nfcEncryptedMimeType = "application/vnd.salt.cashu.v4.enc"
    static let stringTransportPrefix = "saltenc:"
    static let magicBytes: [UInt8] = [0x53, 0x45, 0x4E, 0x43] // "SENC"
    static let saltLength = 8
    static let nonceLength = 12
    static let tagLength = 16
    static let headerLength = 4 + 1 + saltLength + nonceLength // 25 bytes
    /// Total fixed overhead added to plaintext bytes (`25B header + 16B Poly1305 tag = 41B`).
    static let envelopeOverheadBytes = headerLength + tagLength
    static let minimumCodeLength = 4
    static let maximumCodeLength = 64

    enum Profile: UInt8, Sendable {
        /// 8 MiB memory-hard Argon2id (~50-90ms on iPhone, resistant to offline PIN cracking on stolen NFC cards).
        case standardInteractive = 0x01
        /// 1 MiB Argon2id profile strictly for fast automated unit tests.
        case fastUnitTest = 0x02

        var argon2Parameters: Argon2idParameters {
            switch self {
            case .standardInteractive:
                return Argon2idParameters(memoryKiB: 8_192, iterations: 2, parallelism: 1, tagLength: 32)
            case .fastUnitTest:
                return .fastUnitTest
            }
        }
    }

    static func normalizedCode(_ rawCode: String) throws -> String {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumCodeLength else {
            throw SaltExchangeSecurityCodeError.codeTooShort(minimum: minimumCodeLength)
        }
        guard trimmed.count <= maximumCodeLength else {
            throw SaltExchangeSecurityCodeError.codeTooLong(maximum: maximumCodeLength)
        }
        return trimmed
    }

    static func isEncryptedEnvelope(_ data: Data) -> Bool {
        guard data.count > envelopeOverheadBytes else { return false }
        return Array(data.prefix(4)) == magicBytes
    }

    static func encrypt(
        _ plaintext: Data,
        code: String,
        profile: Profile = .standardInteractive
    ) throws -> Data {
        let cleanCode = try normalizedCode(code)
        var passwordBytes = Data(cleanCode.utf8)
        defer { SaltSecretHygiene.zeroize(&passwordBytes) }

        let salt = try randomBytes(count: saltLength)
        let nonceBytes = try randomBytes(count: nonceLength)
        let aad = buildAAD(profileByte: profile.rawValue, salt: salt)

        var derivedKeyData: Data
        do {
            derivedKeyData = try Argon2idKDF.deriveKey(
                password: passwordBytes,
                salt: salt,
                associatedData: aad,
                parameters: profile.argon2Parameters
            )
        } catch {
            throw SaltExchangeSecurityCodeError.encryptionFailed(error.localizedDescription)
        }
        defer { SaltSecretHygiene.zeroize(&derivedKeyData) }

        let key = SymmetricKey(data: derivedKeyData)
        do {
            let nonce = try ChaChaPoly.Nonce(data: nonceBytes)
            let sealed = try ChaChaPoly.seal(plaintext, using: key, nonce: nonce, authenticating: aad)

            var out = Data(capacity: envelopeOverheadBytes + plaintext.count)
            out.append(contentsOf: magicBytes)
            out.append(profile.rawValue)
            out.append(salt)
            out.append(nonceBytes)
            out.append(sealed.ciphertext)
            out.append(sealed.tag)
            return out
        } catch {
            throw SaltExchangeSecurityCodeError.encryptionFailed(error.localizedDescription)
        }
    }

    static func decrypt(_ envelope: Data, code: String) throws -> Data {
        guard isEncryptedEnvelope(envelope) else {
            throw SaltExchangeSecurityCodeError.invalidEnvelope
        }
        let cleanCode = try normalizedCode(code)
        var passwordBytes = Data(cleanCode.utf8)
        defer { SaltSecretHygiene.zeroize(&passwordBytes) }

        let profileByte = envelope[envelope.startIndex + 4]
        guard let profile = Profile(rawValue: profileByte) else {
            throw SaltExchangeSecurityCodeError.invalidEnvelope
        }

        let saltStart = envelope.startIndex + 5
        let nonceStart = saltStart + saltLength
        let cipherStart = nonceStart + nonceLength
        let tagStart = envelope.endIndex - tagLength
        guard cipherStart < tagStart else {
            throw SaltExchangeSecurityCodeError.invalidEnvelope
        }

        let salt = Data(envelope[saltStart..<nonceStart])
        let nonceData = Data(envelope[nonceStart..<cipherStart])
        let ciphertext = Data(envelope[cipherStart..<tagStart])
        let tag = Data(envelope[tagStart..<envelope.endIndex])
        let aad = buildAAD(profileByte: profileByte, salt: salt)

        var derivedKeyData: Data
        do {
            derivedKeyData = try Argon2idKDF.deriveKey(
                password: passwordBytes,
                salt: salt,
                associatedData: aad,
                parameters: profile.argon2Parameters
            )
        } catch {
            throw SaltExchangeSecurityCodeError.invalidEnvelope
        }
        defer { SaltSecretHygiene.zeroize(&derivedKeyData) }

        let key = SymmetricKey(data: derivedKeyData)
        do {
            let nonce = try ChaChaPoly.Nonce(data: nonceData)
            let sealedBox = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try ChaChaPoly.open(sealedBox, using: key, authenticating: aad)
        } catch {
            throw SaltExchangeSecurityCodeError.incorrectSecurityCode
        }
    }

    static func encodeTransportString(_ envelope: Data) -> String {
        stringTransportPrefix + CashuTokenV4Codec.base64URLEncode(envelope)
    }

    static func decodeTransportString(_ raw: String) -> Data? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix(stringTransportPrefix) else { return nil }
        let encoded = String(trimmed.dropFirst(stringTransportPrefix.count))
        guard let data = CashuTokenV4Codec.base64URLDecode(encoded), isEncryptedEnvelope(data) else {
            return nil
        }
        return data
    }

    static func generateNumericCode(digits: Int = 6) -> String {
        let count = max(minimumCodeLength, min(12, digits))
        var result = ""
        result.reserveCapacity(count)
        while result.count < count {
            var byte: UInt8 = 0
            let status = SecRandomCopyBytes(kSecRandomDefault, 1, &byte)
            guard status == errSecSuccess else { break }
            // Rejection sample < 250 for exact uniform distribution across 0...9
            if byte < 250 {
                result.append(String(byte % 10))
            }
        }
        while result.count < count {
            result.append(String(Int.random(in: 0...9)))
        }
        return result
    }

    private static func buildAAD(profileByte: UInt8, salt: Data) -> Data {
        var aad = Data("salt.exchange.seccode.v1".utf8)
        aad.append(profileByte)
        aad.append(salt)
        return aad
    }

    private static func randomBytes(count: Int) throws -> Data {
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { buf -> OSStatus in
            guard let ptr = buf.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, ptr)
        }
        guard status == errSecSuccess else {
            throw SaltExchangeSecurityCodeError.randomGenerationFailed
        }
        return bytes
    }
}
