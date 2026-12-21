//
//  PostQuantumSeedRecovery.swift
//  Salt
//
//  Crypto-agile recovery, secret hygiene, Shamir's Secret Sharing over GF(2^8),
//  BIP-39 PBKDF2-HMAC-SHA512 compatibility, and Argon2id + X-Wing ("post-quantum-ready")
//  encrypted backup envelopes.
//

import Foundation
import CryptoKit
import CommonCrypto
import Security
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Secret Hygiene & Cloud-Backup Exclusion

enum SaltSecretHygiene {
    /// Overwrites mutable secret Data bytes with zeroes in-place.
    static func zeroize(_ data: inout Data) {
        guard !data.isEmpty else { return }
        data.resetBytes(in: 0..<data.count)
    }

    /// Returns `Application Support/SaltVault` marked `isExcludedFromBackup = true`
    /// so sealed vault files and SQLite wallet stores never enter iCloud/iTunes backups.
    static func ensureExcludedFromBackupDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var vaultDir = base.appendingPathComponent("SaltVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? vaultDir.setResourceValues(values)
        return vaultDir
    }

    /// Copies sensitive recovery text strictly locally with a short automatic expiration.
    @MainActor
    static func copyEphemeralToPasteboard(_ string: String, expirationSeconds: TimeInterval = 60) {
        #if canImport(UIKit)
        UIPasteboard.general.setItems(
            [[UIPasteboard.typeAutomatic: string]],
            options: [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(expirationSeconds)
            ]
        )
        #endif
    }
}

// MARK: - Multi-Chain Derivation & Cashu NUT-13 Recovery Metadata

enum SaltSeedIsolationMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case unifiedMultiChain
    case isolatedPerRail

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .unifiedMultiChain:
            return "Unified Recovery Phrase"
        case .isolatedPerRail:
            return "Isolated Bitcoin Vault (Advanced)"
        }
    }

    var summaryDescription: String {
        switch self {
        case .unifiedMultiChain:
            return "One 24-word BIP-39 phrase with separated derivation paths for Bitcoin, Ethereum & Base, and Cashu NUT-13."
        case .isolatedPerRail:
            return "Dedicated Bitcoin-only seed isolated from Ethereum and Cashu. Recommended if you want blast-radius isolation."
        }
    }

    static let unifiedRiskWarning = "If one unified recovery phrase is ever compromised, every chain derived from it (Bitcoin, Ethereum, Base, and Cashu) is exposed."
}

struct SaltMultiChainDerivationLayout: Codable, Equatable, Sendable {
    let isolationMode: SaltSeedIsolationMode
    let bitcoinAccountPath: String
    let evmAccountPath: String?
    let evmSupportedChains: [String]
    let cashuNUT13PathPrefix: String?

    static func layout(
        isolationMode: SaltSeedIsolationMode,
        bitcoinAccountPath: String
    ) -> SaltMultiChainDerivationLayout {
        switch isolationMode {
        case .unifiedMultiChain:
            return SaltMultiChainDerivationLayout(
                isolationMode: .unifiedMultiChain,
                bitcoinAccountPath: bitcoinAccountPath,
                evmAccountPath: "m/44'/60'/0'/0/0",
                evmSupportedChains: [
                    "Ethereum Mainnet (1) / Sepolia (11155111)",
                    "Base (8453) / Base Sepolia (84532)"
                ],
                cashuNUT13PathPrefix: "m/129372'/0'/{keyset_id_int}'/{counter}'"
            )
        case .isolatedPerRail:
            return SaltMultiChainDerivationLayout(
                isolationMode: .isolatedPerRail,
                bitcoinAccountPath: bitcoinAccountPath,
                evmAccountPath: nil,
                evmSupportedChains: [],
                cashuNUT13PathPrefix: nil
            )
        }
    }
}

struct CashuNUT13RecoveryMetadata: Codable, Equatable, Sendable {
    let mintURLs: [String]
    let keysetCounters: [String: UInt32]
    let trackedProofCount: Int
    let trackedBalanceSats: UInt64
    let custodialRiskNotice: String
}

// MARK: - BIP-39 PBKDF2-HMAC-SHA512 Compatibility KDF

enum BIP39StandardSeedKDF {
    /// Derives the canonical 64-byte BIP-39 binary seed using PBKDF2-HMAC-SHA512 (2048 rounds),
    /// strictly where BIP-39 interoperability requires PBKDF2.
    static func deriveSeed(mnemonicPhrase: String, passphrase: String = "") throws -> Data {
        let normalizedMnemonic = mnemonicPhrase.decomposedStringWithCompatibilityMapping
        let normalizedSalt = ("mnemonic" + passphrase).decomposedStringWithCompatibilityMapping
        let passwordData = Data(normalizedMnemonic.utf8)
        let saltData = Data(normalizedSalt.utf8)

        var derived = Data(count: 64)
        let status: Int32 = derived.withUnsafeMutableBytes { outBuf in
            passwordData.withUnsafeBytes { passBuf in
                saltData.withUnsafeBytes { saltBuf in
                    guard let outPtr = outBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                          let passPtr = passBuf.baseAddress?.assumingMemoryBound(to: Int8.self),
                          let saltPtr = saltBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                        return Int32(kCCParamError)
                    }
                    return CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr,
                        passwordData.count,
                        saltPtr,
                        saltData.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512),
                        2048,
                        outPtr,
                        64
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw NSError(domain: "Salt.BIP39SeedKDF", code: Int(status))
        }
        return derived
    }
}

// MARK: - Pure-Swift GF(2^8) Shamir's Secret Sharing (Information-Theoretically PQ-Safe)

enum ShamirRecoveryError: LocalizedError, Sendable {
    case invalidThresholdOrCount
    case emptySecret
    case insufficientShares(required: Int, provided: Int)
    case invalidShareFormat
    case checksumMismatch(Int)
    case duplicateShareIndex(UInt8)
    case mismatchedShareMetadata

    var errorDescription: String? {
        switch self {
        case .invalidThresholdOrCount:
            return "Threshold must be between 2 and total shares (up to 255)."
        case .emptySecret:
            return "Cannot split an empty secret."
        case .insufficientShares(let required, let provided):
            return "Need at least \(required) shares to recover (provided \(provided))."
        case .invalidShareFormat:
            return "Recovery share format is invalid or corrupted."
        case .checksumMismatch(let index):
            return "Recovery share #\(index) failed its SHA-256 integrity checksum."
        case .duplicateShareIndex(let index):
            return "Duplicate recovery share #\(index); each share must be distinct."
        case .mismatchedShareMetadata:
            return "Recovery shares do not belong to the same threshold set or secret length."
        }
    }
}

struct ShamirShare: Codable, Equatable, Identifiable, Sendable {
    let version: UInt8
    let threshold: UInt8
    let totalShares: UInt8
    let index: UInt8
    let payload: Data
    let checksumHex: String

    var id: String { "\(version)-\(threshold)-\(totalShares)-\(index)-\(checksumHex)" }

    var encodedString: String {
        var combined = Data()
        combined.append(payload)
        combined.append(Self.computeChecksumBytes(version: version, threshold: threshold, totalShares: totalShares, index: index, payload: payload))
        let b64 = combined.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "salt-pqshare-v\(version)-\(threshold)of\(totalShares)-\(index)-\(b64)"
    }

    static func parse(_ string: String) throws -> ShamirShare {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-", maxSplits: 5, omittingEmptySubsequences: false)
        // Expected: ["salt", "pqshare", "v1", "2of3", "1", "<base64url>"]
        guard parts.count == 6,
              parts[0] == "salt",
              parts[1] == "pqshare",
              parts[2].hasPrefix("v"),
              let version = UInt8(parts[2].dropFirst()),
              version == 1 else {
            throw ShamirRecoveryError.invalidShareFormat
        }
        let thresholdParts = parts[3].split(separator: "of")
        guard thresholdParts.count == 2,
              let threshold = UInt8(thresholdParts[0]),
              let total = UInt8(thresholdParts[1]),
              let index = UInt8(parts[4]),
              index >= 1 else {
            throw ShamirRecoveryError.invalidShareFormat
        }
        var b64 = String(parts[5])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let decoded = Data(base64Encoded: b64), decoded.count > 8 else {
            throw ShamirRecoveryError.invalidShareFormat
        }
        let payload = decoded.dropLast(8)
        let expectedChecksum = decoded.suffix(8)
        let actualChecksum = computeChecksumBytes(
            version: version,
            threshold: threshold,
            totalShares: total,
            index: index,
            payload: Data(payload)
        )
        guard expectedChecksum == actualChecksum else {
            throw ShamirRecoveryError.checksumMismatch(Int(index))
        }
        return ShamirShare(
            version: version,
            threshold: threshold,
            totalShares: total,
            index: index,
            payload: Data(payload),
            checksumHex: actualChecksum.map { String(format: "%02x", $0) }.joined()
        )
    }

    fileprivate static func computeChecksumBytes(
        version: UInt8,
        threshold: UInt8,
        totalShares: UInt8,
        index: UInt8,
        payload: Data
    ) -> Data {
        var input = Data([version, threshold, totalShares, index])
        input.append(payload)
        return Data(SHA256.hash(data: input).prefix(8))
    }
}

enum ShamirSecretSharing {
    static func split(secret: Data, threshold: Int = 2, totalShares: Int = 3) throws -> [ShamirShare] {
        guard !secret.isEmpty else { throw ShamirRecoveryError.emptySecret }
        guard threshold >= 2, totalShares >= threshold, totalShares <= 255 else {
            throw ShamirRecoveryError.invalidThresholdOrCount
        }

        var coeffBuffer = Data(count: (threshold - 1) * secret.count)
        defer { SaltSecretHygiene.zeroize(&coeffBuffer) }

        let status = coeffBuffer.withUnsafeMutableBytes { buf -> OSStatus in
            guard let ptr = buf.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buf.count, ptr)
        }
        guard status == errSecSuccess else {
            throw EntropyEngineError.csprngUnavailable(status)
        }

        var shares: [ShamirShare] = []
        shares.reserveCapacity(totalShares)

        for shareNum in 1...totalShares {
            let x = UInt8(shareNum)
            var payload = Data(count: secret.count)
            for byteIdx in 0..<secret.count {
                // Evaluate polynomial f(x) = secret[byteIdx] + a_1*x + ... + a_{k-1}*x^{k-1} in GF(2^8)
                var y = secret[byteIdx]
                var xPow: UInt8 = 1
                for degree in 1..<threshold {
                    xPow = gfMul(xPow, x)
                    let coeff = coeffBuffer[(degree - 1) * secret.count + byteIdx]
                    y ^= gfMul(coeff, xPow)
                }
                payload[byteIdx] = y
            }
            let checksum = ShamirShare.computeChecksumBytes(
                version: 1,
                threshold: UInt8(threshold),
                totalShares: UInt8(totalShares),
                index: x,
                payload: payload
            )
            shares.append(
                ShamirShare(
                    version: 1,
                    threshold: UInt8(threshold),
                    totalShares: UInt8(totalShares),
                    index: x,
                    payload: payload,
                    checksumHex: checksum.map { String(format: "%02x", $0) }.joined()
                )
            )
        }
        return shares
    }

    static func reconstruct(shares: [ShamirShare]) throws -> Data {
        guard let first = shares.first else {
            throw ShamirRecoveryError.insufficientShares(required: 2, provided: 0)
        }
        let threshold = Int(first.threshold)
        guard shares.count >= threshold else {
            throw ShamirRecoveryError.insufficientShares(required: threshold, provided: shares.count)
        }

        var seen = Set<UInt8>()
        for share in shares {
            guard share.version == first.version,
                  share.threshold == first.threshold,
                  share.totalShares == first.totalShares,
                  share.payload.count == first.payload.count else {
                throw ShamirRecoveryError.mismatchedShareMetadata
            }
            let expected = ShamirShare.computeChecksumBytes(
                version: share.version,
                threshold: share.threshold,
                totalShares: share.totalShares,
                index: share.index,
                payload: share.payload
            ).map { String(format: "%02x", $0) }.joined()
            guard expected == share.checksumHex else {
                throw ShamirRecoveryError.checksumMismatch(Int(share.index))
            }
            if !seen.insert(share.index).inserted {
                throw ShamirRecoveryError.duplicateShareIndex(share.index)
            }
        }

        let active = Array(shares.prefix(threshold))
        let secretLength = first.payload.count
        var reconstructed = Data(count: secretLength)

        for byteIdx in 0..<secretLength {
            var acc: UInt8 = 0
            for i in 0..<active.count {
                let xi = active[i].index
                let yi = active[i].payload[byteIdx]
                var num: UInt8 = 1
                var den: UInt8 = 1
                for j in 0..<active.count where i != j {
                    let xj = active[j].index
                    num = gfMul(num, xj) // 0 ^ xj
                    den = gfMul(den, xi ^ xj)
                }
                let lagrange = gfMul(yi, gfMul(num, gfInv(den)))
                acc ^= lagrange
            }
            reconstructed[byteIdx] = acc
        }
        return reconstructed
    }

    // GF(2^8) arithmetic modulo AES polynomial x^8 + x^4 + x^3 + x + 1 (0x11B)
    private static func gfMul(_ aIn: UInt8, _ bIn: UInt8) -> UInt8 {
        var a = aIn
        var b = bIn
        var p: UInt8 = 0
        for _ in 0..<8 {
            if (b & 1) != 0 { p ^= a }
            let hiBit = (a & 0x80) != 0
            a <<= 1
            if hiBit { a ^= 0x1B }
            b >>= 1
        }
        return p
    }

    private static func gfInv(_ a: UInt8) -> UInt8 {
        // Fermat's little theorem in GF(2^8): a^254 = a^{-1}
        var result: UInt8 = 1
        var base = a
        var exp: UInt8 = 254
        while exp > 0 {
            if (exp & 1) != 0 { result = gfMul(result, base) }
            base = gfMul(base, base)
            exp >>= 1
        }
        return result
    }
}

// MARK: - Crypto-Agile Versioned Recovery Backup Envelope (Argon2id + X-Wing)

struct SaltRecoveryBackupPayload: Codable, Equatable, Sendable {
    let mnemonicPhrase: String
    let wordCount: Int
    let scriptStandardRaw: String
    let networkRaw: String
    let hasOptionalBIP39Passphrase: Bool
    let derivationLayout: SaltMultiChainDerivationLayout
    let cashuRecovery: CashuNUT13RecoveryMetadata?
    let entropyReceipt: EntropyForgeReceipt?
}

struct SaltRecoveryEnvelopeV1: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let kdfAlgorithm: String
    let argon2Params: Argon2idParameters
    let kdfSalt: Data
    let kemAlgorithm: String
    let aeadAlgorithm: String
    let wrappedPayload: Data
    let derivationLayout: SaltMultiChainDerivationLayout
    let cashuRecovery: CashuNUT13RecoveryMetadata?
    let createdAt: Date
}

enum SaltBackupError: LocalizedError, Sendable {
    case weakPassword
    case unsupportedSchema(Int)
    case decryptionFailed

    var errorDescription: String? {
        switch self {
        case .weakPassword:
            return "Choose a backup password of at least 10 characters."
        case .unsupportedSchema(let version):
            return "Unsupported backup envelope schema v\(version)."
        case .decryptionFailed:
            return "Could not decrypt backup. Verify your password or device X-Wing recovery key."
        }
    }
}

enum SaltBackupCodec {
    static func exportEncryptedBackup(
        payload: SaltRecoveryBackupPayload,
        password: String,
        includeXWing: Bool = true,
        argon2Params: Argon2idParameters = .productionMobile
    ) async throws -> Data {
        guard password.count >= 10 else {
            throw SaltBackupError.weakPassword
        }

        var salt = Data(count: 16)
        _ = salt.withUnsafeMutableBytes { buf in
            SecRandomCopyBytes(kSecRandomDefault, 16, buf.baseAddress!)
        }

        let saltCopy = salt
        let paramsCopy = argon2Params
        let passwordCopy = password
        var derivedKeyData = try await Task.detached(priority: .userInitiated) { @Sendable in
            var passwordData = Data(passwordCopy.utf8)
            defer { SaltSecretHygiene.zeroize(&passwordData) }
            return try Argon2idKDF.deriveKey(
                password: passwordData,
                salt: saltCopy,
                associatedData: Data("salt.recovery.v1".utf8),
                parameters: paramsCopy
            )
        }.value
        defer {
            SaltSecretHygiene.zeroize(&derivedKeyData)
        }

        var jsonPlaintext = try JSONEncoder().encode(payload)
        defer { SaltSecretHygiene.zeroize(&jsonPlaintext) }

        let aeadKey = SymmetricKey(data: derivedKeyData)
        let aad = Data("salt.recovery.v1|\(argon2Params.memoryKiB)|\(argon2Params.iterations)".utf8)
        let sealedBox = try ChaChaPoly.seal(jsonPlaintext, using: aeadKey, authenticating: aad)

        let finalWrapped: Data
        let kemLabel: String
        if includeXWing {
            finalWrapped = try await HybridPQVault.shared.exportXWingEncryptedPayload(sealedBox.combined)
            kemLabel = "xwing-mlkem768-x25519"
        } else {
            finalWrapped = sealedBox.combined
            kemLabel = "none"
        }

        let envelope = SaltRecoveryEnvelopeV1(
            schemaVersion: 1,
            kdfAlgorithm: "argon2id-v13",
            argon2Params: argon2Params,
            kdfSalt: salt,
            kemAlgorithm: kemLabel,
            aeadAlgorithm: "chacha20-poly1305",
            wrappedPayload: finalWrapped,
            derivationLayout: payload.derivationLayout,
            cashuRecovery: payload.cashuRecovery,
            createdAt: Date()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    static func importEncryptedBackup(_ data: Data, password: String) async throws -> SaltRecoveryBackupPayload {
        let envelope = try JSONDecoder().decode(SaltRecoveryEnvelopeV1.self, from: data)
        guard envelope.schemaVersion == 1 else {
            throw SaltBackupError.unsupportedSchema(envelope.schemaVersion)
        }

        let innerCombined: Data
        if envelope.kemAlgorithm == "xwing-mlkem768-x25519" {
            innerCombined = try await HybridPQVault.shared.importXWingEncryptedPayload(envelope.wrappedPayload)
        } else {
            innerCombined = envelope.wrappedPayload
        }

        let saltCopy = envelope.kdfSalt
        let paramsCopy = envelope.argon2Params
        let passwordCopy = password
        var derivedKeyData = try await Task.detached(priority: .userInitiated) { @Sendable in
            var passwordData = Data(passwordCopy.utf8)
            defer { SaltSecretHygiene.zeroize(&passwordData) }
            return try Argon2idKDF.deriveKey(
                password: passwordData,
                salt: saltCopy,
                associatedData: Data("salt.recovery.v1".utf8),
                parameters: paramsCopy
            )
        }.value
        defer {
            SaltSecretHygiene.zeroize(&derivedKeyData)
        }

        do {
            let aeadKey = SymmetricKey(data: derivedKeyData)
            let aad = Data("salt.recovery.v1|\(envelope.argon2Params.memoryKiB)|\(envelope.argon2Params.iterations)".utf8)
            let box = try ChaChaPoly.SealedBox(combined: innerCombined)
            var plaintext = try ChaChaPoly.open(box, using: aeadKey, authenticating: aad)
            defer { SaltSecretHygiene.zeroize(&plaintext) }
            return try JSONDecoder().decode(SaltRecoveryBackupPayload.self, from: plaintext)
        } catch {
            throw SaltBackupError.decryptionFailed
        }
    }
}
