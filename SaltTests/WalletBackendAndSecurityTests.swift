//
//  WalletBackendAndSecurityTests.swift
//  SaltTests
//

import Foundation
import Testing
@testable import Salt

@Suite("Hybrid PQ Vault, Contacts & Idempotent Outbox")
struct WalletBackendAndSecurityTests {
    @Test("Contact key parser normalizes compressed hex, x-only hex, and npub1 keys")
    func contactKeyParsingAndNpubRoundTrip() throws {
        let compressed = "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        let xOnly = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"

        #expect(ContactKeyParser.normalizeSecp256k1CompressedHex(compressed) == compressed)
        #expect(ContactKeyParser.normalizeSecp256k1CompressedHex(xOnly) == compressed)

        let npub = try #require(Bech32CashuCodec.encodeNpub(fromCompressedPubkeyHex: compressed))
        #expect(npub.hasPrefix("npub1"))
        #expect(ContactKeyParser.normalizeSecp256k1CompressedHex("nostr:\(npub)") == compressed)

        #expect(ContactKeyParser.normalizeSecp256k1CompressedHex("04abcdef") == nil)
        #expect(ContactKeyParser.normalizeSecp256k1CompressedHex("npub1invalidchecksum000") == nil)
    }

    @Test("HybridPQVault seals codable values and exports X-Wing portable payloads")
    func hybridPQVaultRoundTrip() async throws {
        struct SecretNote: Codable, Equatable {
            let label: String
            let amount: UInt64
        }

        let original = SecretNote(label: "Sovereign Backup Check", amount: 42_000)
        let context = Data("salt.test.vault.context".utf8)
        let sealed = try await HybridPQVault.shared.sealCodable(original, context: context)
        let unsealed = try await HybridPQVault.shared.unsealCodable(SecretNote.self, from: sealed, context: context)
        #expect(unsealed == original)

        let rawBackup = Data("salt-xwing-portable-secret".utf8)
        let exported = try await HybridPQVault.shared.exportXWingEncryptedPayload(rawBackup)
        let imported = try await HybridPQVault.shared.importXWingEncryptedPayload(exported)
        #expect(imported == rawBackup)
    }

    @Test("Idempotent outbox preserves immutable UUID key across timeout retries and webhook updates")
    func idempotentOutboxIntentLifecycle() async throws {
        let store = IdempotentOutboxStore.shared
        let body = Data(#"{"action":"bridge","amount":"25.00"}"#.utf8)
        let intent = await store.createIntent(
            endpoint: "/v1/stablecoins/operate",
            body: body,
            rail: "circle_arc",
            summaryTitle: "Bridge 25 USDC"
        )

        #expect(intent.isTerminal == false)

        await store.updateIntent(
            idempotencyKey: intent.idempotencyKey,
            state: .initiated,
            serverTxID: "tx_test_\(intent.idempotencyKey.uuidString.prefix(6))"
        )
        await store.updateFromWebhook(
            txId: nil,
            idempotencyKey: intent.idempotencyKey,
            status: "confirmed",
            chainTxHash: "0xdeadbeef"
        )

        let all = await store.loadAll()
        let matched = try #require(all.first { $0.idempotencyKey == intent.idempotencyKey })
        #expect(matched.state == .confirmed)
        #expect(matched.isTerminal == true)
        #expect(matched.chainTxHash == "0xdeadbeef")
    }
}

@Suite("BitcoinDevKit Sovereign Wallet (BIP-84 Default & BIP-86 Taproot)")
@MainActor
struct BitcoinDevKitWalletTests {
    private func makeIsolatedVaultDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SaltBDKTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("BitcoinDevKit is linked and active in Salt target")
    func bdkLinkedFlagActive() {
        #expect(BitcoinWalletService.shared.isBDKLinked == true)
    }

    @Test("Provisions BIP-84 Native SegWit default & BIP-86 Taproot wallets, rotates fresh addresses, and reloads persisted SQLite vault")
    func provisionRotateAndReloadWallets() async throws {
        let tempDir = makeIsolatedVaultDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = BitcoinWalletService(storageDirectory: tempDir, initialNetwork: .signet)
        #expect(service.hasSovereignWallet == false)

        try await service.createOrLoadSovereignWallet(syncAfterLoad: false)
        #expect(service.hasSovereignWallet == true)
        #expect(service.selectedScriptStandard == .bip84NativeSegWit)

        let firstAddress = service.currentReceiveAddress
        #expect(firstAddress.hasPrefix("tb1q"))

        let bip21 = service.buildBIP21RequestURI(sats: 10_000)
        #expect(bip21 == "bitcoin:\(firstAddress)?amount=0.0001")

        let secondAddress = service.rotateFreshReceiveAddress()
        #expect(secondAddress.hasPrefix("tb1q"))
        #expect(secondAddress != firstAddress)
        #expect(service.rotatedReceiveCount == 1)

        // Reload from persisted HybridPQVault descriptors + SQLite DB in a fresh service instance.
        let reloaded = BitcoinWalletService(storageDirectory: tempDir, initialNetwork: .signet)
        #expect(reloaded.hasSovereignWallet == true)
        try await reloaded.createOrLoadSovereignWallet(syncAfterLoad: false)
        #expect(reloaded.currentReceiveAddress.hasPrefix("tb1q"))

        // Explicitly provision BIP-86 Taproot in an isolated vault.
        let taprootDir = makeIsolatedVaultDirectory()
        defer { try? FileManager.default.removeItem(at: taprootDir) }
        let taprootService = BitcoinWalletService(storageDirectory: taprootDir, initialNetwork: .signet)
        try await taprootService.createOrLoadSovereignWallet(scriptStandard: .bip86Taproot, syncAfterLoad: false)
        #expect(taprootService.currentReceiveAddress.hasPrefix("tb1p"))
    }

    @Test("Migrates legacy pending-bdk placeholder descriptor file to a live BIP-84 wallet")
    func migratesLegacyPendingPlaceholder() async throws {
        let tempDir = makeIsolatedVaultDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = BitcoinWalletService(storageDirectory: tempDir, initialNetwork: .signet)
        let placeholder = SealedBitcoinDescriptorMaterial(
            externalDescriptor: "pending-bdk-taproot-0123456789abcdef",
            internalDescriptor: "pending-bdk-change-0123456789abcdef",
            createdAt: Date()
        )
        let sealed = try await HybridPQVault.shared.sealCodable(placeholder, context: BitcoinWalletService.vaultContext)
        try sealed.write(to: service.storageURL(for: .signet), options: [.atomic])
        service.refreshStoredDescriptorState()
        #expect(service.hasSovereignWallet == true)

        try await service.createOrLoadSovereignWallet(syncAfterLoad: false)
        #expect(service.currentReceiveAddress.hasPrefix("tb1q"))
    }

    @Test("Validates addresses across networks and surfaces insufficient funds for unfunded wallet")
    func validatesAddressAndInsufficientFunds() async throws {
        let tempDir = makeIsolatedVaultDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let signetService = BitcoinWalletService(storageDirectory: tempDir, initialNetwork: .signet)
        try await signetService.createOrLoadSovereignWallet(syncAfterLoad: false)
        let validSignetAddress = signetService.currentReceiveAddress

        // Malformed address fails with invalidAddress
        do {
            _ = try await signetService.sendBitcoin(to: "not-a-valid-address", amountSats: 1_000, feeRate: 2.0)
            Issue.record("Expected invalidAddress for malformed destination")
        } catch let error as BitcoinWalletError {
            #expect(error == .invalidAddress)
        }

        // Derive a real mainnet BIP-84 address and ensure Signet rejects cross-network destination
        let mainnetService = BitcoinWalletService(storageDirectory: tempDir, initialNetwork: .mainnet)
        try await mainnetService.createOrLoadSovereignWallet(syncAfterLoad: false)
        let validMainnetAddress = mainnetService.currentReceiveAddress
        #expect(validMainnetAddress.hasPrefix("bc1q"))

        do {
            _ = try await signetService.sendBitcoin(to: validMainnetAddress, amountSats: 1_000, feeRate: 2.0)
            Issue.record("Expected invalidAddress for mainnet destination on signet")
        } catch let error as BitcoinWalletError {
            #expect(error == .invalidAddress)
        }

        // Valid signet destination on an unfunded wallet throws insufficientFunds
        do {
            _ = try await signetService.sendBitcoin(to: validSignetAddress, amountSats: 10_000, feeRate: 2.0)
            Issue.record("Expected insufficientFunds for unfunded wallet")
        } catch let error as BitcoinWalletError {
            #expect(error == .insufficientFunds)
        }
    }

    @Test("Switching global environment resets active BDK wallet handle and derives target network addresses")
    func environmentSwitchResetsWalletState() async throws {
        let tempDir = makeIsolatedVaultDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let service = BitcoinWalletService(storageDirectory: tempDir, initialNetwork: .signet)
        try await service.createOrLoadSovereignWallet(syncAfterLoad: false)
        #expect(service.currentReceiveAddress.hasPrefix("tb1q"))

        service.syncWithGlobalEnvironment(.mainnet)
        #expect(service.selectedNetwork == .mainnet)
        #expect(service.currentReceiveAddress.isEmpty)

        try await service.createOrLoadSovereignWallet(syncAfterLoad: false)
        #expect(service.currentReceiveAddress.hasPrefix("bc1q"))
    }
}
