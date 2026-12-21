//
//  BitcoinBDKAndEntropyTests.swift
//  SaltTests
//
//  Verifies RFC 9106 Argon2id KAT, live BitcoinDevKit 3.2.0 mnemonic/BIP-84/BIP-86/SQLite persistence,
//  SensorDiceEntropyEngine CSPRNG + hybrid HKDF mixing, GF(2^8) Shamir's Secret Sharing,
//  BIP-39 PBKDF2-HMAC-SHA512, Argon2id + X-Wing recovery envelopes, and iCloud backup exclusion.
//

import Foundation
import Testing
import BitcoinDevKit
@testable import Salt

@Suite("BDK 3.2.0, Argon2id & Post-Quantum-Ready Recovery")
struct BitcoinBDKAndEntropyTests {
    @Test("RFC 9106 Section 5.3 Argon2id Official Known-Answer Test")
    func rfc9106Argon2idTestVector() throws {
        let password = Data(repeating: 0x01, count: 32)
        let salt = Data(repeating: 0x02, count: 16)
        let secret = Data(repeating: 0x03, count: 8)
        let associatedData = Data(repeating: 0x04, count: 12)

        let tag = try Argon2idKDF.deriveKey(
            password: password,
            salt: salt,
            secret: secret,
            associatedData: associatedData,
            parameters: .rfc9106TestVector
        )
        let hex = tag.map { String(format: "%02x", $0) }.joined()
        #expect(hex == "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659")
    }

    @Test("Live BitcoinDevKit 3.2.0 derives 24-word & 12-word mnemonics and BIP-84 / BIP-86 addresses")
    func bdkMnemonicAndAccountStandards() throws {
        let zeroEntropy32 = Data(repeating: 0x00, count: 32)
        let bip84Signet = try BitcoinWalletService.derivePreviewAddresses(
            entropy: zeroEntropy32,
            scriptStandard: .bip84NativeSegWit,
            network: .signet
        )
        #expect(bip84Signet.mnemonic.split(separator: " ").count == 24)
        #expect(bip84Signet.firstReceiveAddress.hasPrefix("tb1q"))

        let bip84Mainnet = try BitcoinWalletService.derivePreviewAddresses(
            entropy: zeroEntropy32,
            scriptStandard: .bip84NativeSegWit,
            network: .mainnet
        )
        #expect(bip84Mainnet.firstReceiveAddress.hasPrefix("bc1q"))

        let bip86Mainnet = try BitcoinWalletService.derivePreviewAddresses(
            entropy: zeroEntropy32,
            scriptStandard: .bip86Taproot,
            network: .mainnet
        )
        #expect(bip86Mainnet.firstReceiveAddress.hasPrefix("bc1p"))

        let zeroEntropy16 = Data(repeating: 0x00, count: 16)
        let words12 = try BitcoinWalletService.derivePreviewAddresses(
            entropy: zeroEntropy16,
            scriptStandard: .bip84NativeSegWit,
            network: .signet
        )
        #expect(words12.mnemonic.split(separator: " ").count == 12)
    }

    @Test("BitcoinDevKit 3.2.0 SQLite Persister creates, persists, and reloads address index")
    func bdkSqlitePersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("salt-bdk-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbPath = tempDir.appendingPathComponent("wallet.sqlite").path
        let mnemonic = try Mnemonic.fromEntropy(entropy: Data(repeating: 0x42, count: 32))
        let secretKey = DescriptorSecretKey(networkKind: .test, mnemonic: mnemonic, password: nil)
        let ext = Descriptor.newBip84(secretKey: secretKey, keychainKind: .external, networkKind: .test)
        let int = Descriptor.newBip84(secretKey: secretKey, keychainKind: .internal, networkKind: .test)

        let extStr = ext.toStringWithSecret()
        let intStr = int.toStringWithSecret()

        let persister1 = try Persister.newSqlite(path: dbPath)
        let wallet1 = try BitcoinDevKit.Wallet(
            descriptor: ext,
            changeDescriptor: int,
            network: .signet,
            persister: persister1
        )
        let addr0 = wallet1.revealNextAddress(keychain: .external)
        _ = try wallet1.persist(persister: persister1)

        let reloadedExt = try Descriptor(descriptor: extStr, networkKind: .test)
        let reloadedInt = try Descriptor(descriptor: intStr, networkKind: .test)
        let persister2 = try Persister.newSqlite(path: dbPath)
        let wallet2 = try BitcoinDevKit.Wallet.load(
            descriptor: reloadedExt,
            changeDescriptor: reloadedInt,
            persister: persister2
        )
        let addr1 = wallet2.revealNextAddress(keychain: .external)
        #expect(addr0.index == 0)
        #expect(addr1.index == 1)
        #expect(addr0.address.description != addr1.address.description)
    }

    @Test("SensorDiceEntropyEngine maintains CSPRNG floor and mixes dual dice cleanly")
    @MainActor
    func hybridEntropyMixing() throws {
        let (csprngA, receiptA) = try SensorDiceEntropyEngine.generateCSPRNGEntropy(byteCount: 32)
        let (csprngB, _) = try SensorDiceEntropyEngine.generateCSPRNGEntropy(byteCount: 32)
        #expect(csprngA.count == 32)
        #expect(csprngA != csprngB)
        #expect(receiptA.mode == .appleCSPRNGOnly)
        #expect(receiptA.bitStrength == 256)

        let engine = SensorDiceEntropyEngine()
        engine.ingestDiceRoll(DiceRollSample(die1Face: 3, die2Face: 5, impactImpulse: 4.2, orientationHash: 99, manualEntry: false))
        engine.ingestManualCasinoDice(die1: 6, die2: 2)
        let (mixed, receiptMixed) = try engine.finalizeMixedEntropy(byteCount: 32)
        #expect(mixed.count == 32)
        #expect(receiptMixed.mode == .appleCSPRNGPlusDualDice)
        #expect(receiptMixed.rollCount == 2)
    }

    @Test("2-of-3 Shamir Secret Sharing reconstructs from any pair and rejects tampering")
    func shamirSecretSharingRoundTrip() throws {
        let secret = Data((0..<32).map { UInt8($0 ^ 0xA5) })
        let shares = try ShamirSecretSharing.split(secret: secret, threshold: 2, totalShares: 3)
        #expect(shares.count == 3)

        let parsed = try shares.map { try ShamirShare.parse($0.encodedString) }
        #expect(try ShamirSecretSharing.reconstruct(shares: [parsed[0], parsed[1]]) == secret)
        #expect(try ShamirSecretSharing.reconstruct(shares: [parsed[0], parsed[2]]) == secret)
        #expect(try ShamirSecretSharing.reconstruct(shares: [parsed[1], parsed[2]]) == secret)

        #expect(throws: ShamirRecoveryError.self) {
            _ = try ShamirSecretSharing.reconstruct(shares: [parsed[0]])
        }

        var tamperedChars = Array(parsed[0].encodedString)
        let tamperIdx = tamperedChars.count - 4
        tamperedChars[tamperIdx] = (tamperedChars[tamperIdx] == "A") ? "B" : "A"
        let tampered = String(tamperedChars)
        #expect(throws: ShamirRecoveryError.self) {
            _ = try ShamirShare.parse(String(tampered))
        }
    }

    @Test("BIP-39 PBKDF2-HMAC-SHA512 vector and Argon2id + X-Wing recovery envelope round-trip")
    func bip39AndEncryptedBackupRoundTrip() async throws {
        let testMnemonic = Array(repeating: "abandon", count: 11).joined(separator: " ") + " about"
        let bip39Seed = try BIP39StandardSeedKDF.deriveSeed(mnemonicPhrase: testMnemonic, passphrase: "TREZOR")
        let bip39HexPrefix = bip39Seed.prefix(16).map { String(format: "%02x", $0) }.joined()
        #expect(bip39HexPrefix == "c55257c360c07c72029aebc1b53c05ed")

        let cashuMeta = CashuNUT13RecoveryMetadata(
            mintURLs: ["https://testnut.cashu.space"],
            keysetCounters: ["009a1f293253e41e": 4],
            trackedProofCount: 4,
            trackedBalanceSats: 150,
            custodialRiskNotice: CashuWalletService.mintCustodialRiskDisclosure
        )
        let layout = SaltMultiChainDerivationLayout.layout(
            isolationMode: .unifiedMultiChain,
            bitcoinAccountPath: "m/84'/1'/0'"
        )
        let payload = SaltRecoveryBackupPayload(
            mnemonicPhrase: testMnemonic,
            wordCount: 12,
            scriptStandardRaw: BitcoinScriptStandard.bip84NativeSegWit.rawValue,
            networkRaw: BitcoinNetworkRail.signet.rawValue,
            hasOptionalBIP39Passphrase: false,
            derivationLayout: layout,
            cashuRecovery: cashuMeta,
            entropyReceipt: nil
        )

        let envelopeData = try await SaltBackupCodec.exportEncryptedBackup(
            payload: payload,
            password: "correct-horse-battery-staple",
            includeXWing: true,
            argon2Params: .fastUnitTest
        )
        let envelope = try JSONDecoder().decode(SaltRecoveryEnvelopeV1.self, from: envelopeData)
        #expect(envelope.schemaVersion == 1)
        #expect(envelope.kdfAlgorithm == "argon2id-v13")
        #expect(envelope.kemAlgorithm == "xwing-mlkem768-x25519")
        #expect(envelope.cashuRecovery?.mintURLs == ["https://testnut.cashu.space"])

        let restored = try await SaltBackupCodec.importEncryptedBackup(
            envelopeData,
            password: "correct-horse-battery-staple"
        )
        #expect(restored == payload)

        await #expect(throws: SaltBackupError.self) {
            _ = try await SaltBackupCodec.importEncryptedBackup(envelopeData, password: "wrong-password-123")
        }
    }

    @Test("SaltVault directory is excluded from iCloud/iTunes backups")
    func vaultDirectoryExcludedFromBackup() throws {
        let dir = SaltSecretHygiene.ensureExcludedFromBackupDirectory()
        let values = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }
}
