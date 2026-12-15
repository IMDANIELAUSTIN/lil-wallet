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
