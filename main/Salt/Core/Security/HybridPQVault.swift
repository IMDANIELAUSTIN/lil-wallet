//
//  HybridPQVault.swift
//  Salt
//
//  Hybrid classical hardware + NIST post-quantum encryption vault for device secrets and backups.
//  Combines Secure Enclave P-256 (with Keychain P-256 fallback on Simulator) + CryptoKit ML-KEM-768
//  via HKDF<SHA256> and ChaCha20-Poly1305 AEAD, plus XWingMLKEM768X25519 for portable backups.
//

import Foundation
import CryptoKit
import Security
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

enum SaltKeychainStore {
    private static let service = "com.astndsgn.salt.vault"

    @discardableResult
    static func writeDeviceOnly(_ data: Data, for account: String) -> Bool {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        SecItemDelete(query as CFDictionary)

        let attributes: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData: data
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        return status == errSecSuccess
    }

    static func read(account: String) -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    static func delete(account: String) -> Bool {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

struct HybridPQSealedEnvelope: Codable, Equatable, Sendable {
    let version: Int
    let pqEncapsulatedKey: Data
    let combinedCiphertext: Data
    let createdAt: Date

    init(
        version: Int = 1,
        pqEncapsulatedKey: Data,
        combinedCiphertext: Data,
        createdAt: Date = Date()
    ) {
        self.version = version
        self.pqEncapsulatedKey = pqEncapsulatedKey
        self.combinedCiphertext = combinedCiphertext
        self.createdAt = createdAt
    }
}

struct HybridPQSecurityPosture: Equatable, Sendable {
    let hasSecureEnclave: Bool
    let storageProtectionLabel: String
    let requestAuthLabel: String
    let onChainRealityNote: String
}

enum HybridPQVaultError: LocalizedError, Sendable {
    case keyGenerationFailed(String)
    case corruptEnvelope
    case invalidBackupPublicKey

    var errorDescription: String? {
        switch self {
        case .keyGenerationFailed(let detail):
            return "Unable to provision hardware + post-quantum vault key: \(detail)"
        case .corruptEnvelope:
            return "Encrypted vault envelope could not be authenticated or decrypted."
        case .invalidBackupPublicKey:
            return "The X-Wing hybrid public key for backup encryption is invalid."
        }
    }
}

actor HybridPQVault {
    static let shared = HybridPQVault()

    private static let enclaveP256Tag = "salt.vault.enclave.p256.v1"
    private static let softwareP256FallbackTag = "salt.vault.software.p256.v1"
    private static let mlkem768Tag = "salt.vault.mlkem768.v1"
    private static let xwingBackupTag = "salt.vault.xwing.backup.v1"
    private static let hkdfSalt = Data("salt.hybrid-pq-vault.hkdf.v1".utf8)

    private init() {}

    nonisolated func securityPosture() -> HybridPQSecurityPosture {
        let enclaveReady = SecureEnclave.isAvailable
        return HybridPQSecurityPosture(
            hasSecureEnclave: enclaveReady,
            storageProtectionLabel: enclaveReady
                ? "Secure Enclave (P-256) + Keychain (Device-Only) + ML-KEM-768 Sealing"
                : "Device Keychain (P-256) + ML-KEM-768 + ChaCha20-Poly1305 Sealing",
            requestAuthLabel: "Apple App Attest + NIST ML-DSA-65",
            onChainRealityNote: "At-rest vault storage and X-Wing backups are post-quantum-ready (not quantum-proof). Apple's Secure Enclave protects keys using NIST P-256 and never directly signs Bitcoin or Ethereum transactions; on-device secp256k1 signatures execute in memory and follow today's chain cryptography."
        )
    }

    // MARK: - Persistent Hybrid Keys

    private func loadOrCreateClassicalSecret() throws -> SharedSecret {
        if SecureEnclave.isAvailable {
            let enclaveKey: SecureEnclave.P256.KeyAgreement.PrivateKey
            if let blob = SaltKeychainStore.read(account: Self.enclaveP256Tag),
               let existing = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob) {
                enclaveKey = existing
            } else {
                var accessError: Unmanaged<CFError>?
                guard let access = SecAccessControlCreateWithFlags(
                    nil,
                    kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                    [.privateKeyUsage],
                    &accessError
                ) else {
                    let msg = (accessError?.takeRetainedValue() as Error?)?.localizedDescription ?? "SecAccessControl failure"
                    throw HybridPQVaultError.keyGenerationFailed(msg)
                }
                enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
                SaltKeychainStore.writeDeviceOnly(enclaveKey.dataRepresentation, for: Self.enclaveP256Tag)
            }
            return try enclaveKey.sharedSecretFromKeyAgreement(with: enclaveKey.publicKey)
        } else {
            let key: P256.KeyAgreement.PrivateKey
            if let raw = SaltKeychainStore.read(account: Self.softwareP256FallbackTag),
               let existing = try? P256.KeyAgreement.PrivateKey(rawRepresentation: raw) {
                key = existing
            } else {
                key = P256.KeyAgreement.PrivateKey()
                SaltKeychainStore.writeDeviceOnly(key.rawRepresentation, for: Self.softwareP256FallbackTag)
            }
            return try key.sharedSecretFromKeyAgreement(with: key.publicKey)
        }
    }

    private func loadOrCreateMLKEM768Key() throws -> MLKEM768.PrivateKey {
        if let blob = SaltKeychainStore.read(account: Self.mlkem768Tag),
           let existing = try? MLKEM768.PrivateKey(integrityCheckedRepresentation: blob) {
            return existing
        }
        let generated = try MLKEM768.PrivateKey()
        SaltKeychainStore.writeDeviceOnly(generated.integrityCheckedRepresentation, for: Self.mlkem768Tag)
        return generated
    }

    func loadOrCreateXWingBackupKey() throws -> XWingMLKEM768X25519.PrivateKey {
        if let blob = SaltKeychainStore.read(account: Self.xwingBackupTag),
           let existing = try? XWingMLKEM768X25519.PrivateKey(integrityCheckedRepresentation: blob) {
            return existing
        }
        let generated = try XWingMLKEM768X25519.PrivateKey()
        SaltKeychainStore.writeDeviceOnly(generated.integrityCheckedRepresentation, for: Self.xwingBackupTag)
        return generated
    }

    private func deriveHybridAEADKey(
        classicalSecret: SharedSecret,
        pqSecret: SymmetricKey,
        context: Data
    ) -> SymmetricKey {
        var combinedIKM = Data()
        classicalSecret.withUnsafeBytes { combinedIKM.append(contentsOf: $0) }
        pqSecret.withUnsafeBytes { combinedIKM.append(contentsOf: $0) }

        let masterIKM = SymmetricKey(data: combinedIKM)
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: masterIKM,
            salt: Self.hkdfSalt,
            info: context,
            outputByteCount: 32
        )
    }

    // MARK: - Local At-Rest Sealing & Unsealing

    func seal(_ plaintext: Data, context: Data = Data("salt.default".utf8)) throws -> HybridPQSealedEnvelope {
        let classicalSecret = try loadOrCreateClassicalSecret()
        let pqPrivateKey = try loadOrCreateMLKEM768Key()
        let encapsulation = try pqPrivateKey.publicKey.encapsulate()

        let aeadKey = deriveHybridAEADKey(
            classicalSecret: classicalSecret,
            pqSecret: encapsulation.sharedSecret,
            context: context
        )

        let sealedBox = try ChaChaPoly.seal(plaintext, using: aeadKey, authenticating: context)
        return HybridPQSealedEnvelope(
            pqEncapsulatedKey: encapsulation.encapsulated,
            combinedCiphertext: sealedBox.combined
        )
    }

    func unseal(_ envelope: HybridPQSealedEnvelope, context: Data = Data("salt.default".utf8)) throws -> Data {
        let classicalSecret = try loadOrCreateClassicalSecret()
        let pqPrivateKey = try loadOrCreateMLKEM768Key()
        let pqSecret = try pqPrivateKey.decapsulate(envelope.pqEncapsulatedKey)

        let aeadKey = deriveHybridAEADKey(
            classicalSecret: classicalSecret,
            pqSecret: pqSecret,
            context: context
        )

        guard let box = try? ChaChaPoly.SealedBox(combined: envelope.combinedCiphertext) else {
            throw HybridPQVaultError.corruptEnvelope
        }
        return try ChaChaPoly.open(box, using: aeadKey, authenticating: context)
    }

    func sealCodable<T: Encodable>(_ value: T, context: Data) throws -> Data {
        let jsonData = try JSONEncoder().encode(value)
        let envelope = try seal(jsonData, context: context)
        return try JSONEncoder().encode(envelope)
    }

    func unsealCodable<T: Decodable>(_ type: T.Type, from data: Data, context: Data) throws -> T {
        let envelope = try JSONDecoder().decode(HybridPQSealedEnvelope.self, from: data)
        let plaintext = try unseal(envelope, context: context)
        return try JSONDecoder().decode(type, from: plaintext)
    }

    // MARK: - Portable Hybrid X-Wing Backup & Encrypted Check Sealing

    func exportXWingEncryptedPayload(_ plaintext: Data, recipientPublicKeyData: Data? = nil) throws -> Data {
        let recipientPublicKey: XWingMLKEM768X25519.PublicKey
        if let recipientPublicKeyData {
            guard let parsed = try? XWingMLKEM768X25519.PublicKey(rawRepresentation: recipientPublicKeyData) else {
                throw HybridPQVaultError.invalidBackupPublicKey
            }
            recipientPublicKey = parsed
        } else {
            recipientPublicKey = try loadOrCreateXWingBackupKey().publicKey
        }

        let encap = try recipientPublicKey.encapsulate()
        let symmetricKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: encap.sharedSecret,
            salt: Data("salt.xwing.backup.v1".utf8),
            info: Data(),
            outputByteCount: 32
        )
        let box = try ChaChaPoly.seal(plaintext, using: symmetricKey)
        let envelope = HybridPQSealedEnvelope(
            version: 2,
            pqEncapsulatedKey: encap.encapsulated,
            combinedCiphertext: box.combined
        )
        return try JSONEncoder().encode(envelope)
    }

    func importXWingEncryptedPayload(_ encodedEnvelope: Data) throws -> Data {
        let envelope = try JSONDecoder().decode(HybridPQSealedEnvelope.self, from: encodedEnvelope)
        let privateKey = try loadOrCreateXWingBackupKey()
        let shared = try privateKey.decapsulate(envelope.pqEncapsulatedKey)
        let symmetricKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: shared,
            salt: Data("salt.xwing.backup.v1".utf8),
            info: Data(),
            outputByteCount: 32
        )
        let box = try ChaChaPoly.SealedBox(combined: envelope.combinedCiphertext)
        return try ChaChaPoly.open(box, using: symmetricKey)
    }
}
