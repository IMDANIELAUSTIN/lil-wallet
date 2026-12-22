//
//  NFCTransactionJournal.swift
//  Salt
//
//  Encrypted local write journal preserving Cashu proofs, raw CBOR payloads, and
//  CDK `operationId`s across premature NFC card removal, read-back mismatch, or
//  process termination so funds can always be retried onto a card or reclaimed to wallet.
//

import Foundation

enum NFCWriteJournalState: String, Codable, Equatable, Sendable {
    case prepared
    case writing
    case verifiedOnCard
    case interruptedNeedsRecovery
    case reclaimedToWallet
    case abandoned

    var needsUserRecovery: Bool {
        self == .interruptedNeedsRecovery || self == .writing
    }

    var displayLabel: String {
        switch self {
        case .prepared: return "Prepared"
        case .writing: return "Writing (Interrupted)"
        case .verifiedOnCard: return "Verified on Card"
        case .interruptedNeedsRecovery: return "Needs Recovery"
        case .reclaimedToWallet: return "Reclaimed to Wallet"
        case .abandoned: return "Cleared"
        }
    }
}

struct NFCWriteJournalEntry: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let checkId: UUID
    let environment: CashuMintEnvironment
    let mintURL: String
    let amountSats: UInt64
    let recipientLabel: String
    let recipientPubkeyHex: String?
    let cdkOperationId: String?
    let encodedToken: String
    let rawCBORByteCount: Int
    var state: NFCWriteJournalState
    var lastError: String?
    let createdAt: Date
    var updatedAt: Date
}

/// Encrypted, backup-excluded write-ahead journal for physical and simulated NFC card writes.
actor NFCTransactionJournal {
    static let shared = NFCTransactionJournal()

    private static let fileName = "salt_nfc_write_journal.sealed.bin"
    private static let vaultContext = Data("salt.nfc.journal.v1".utf8)
    private static let maxEntries = 64

    private let customStorageDirectory: URL?
    private var entriesCache: [NFCWriteJournalEntry]?

    init(storageDirectory: URL? = nil) {
        self.customStorageDirectory = storageDirectory
    }

    func allEntries() async -> [NFCWriteJournalEntry] {
        if let entriesCache {
            return entriesCache
        }
        let url = fileURL()
        guard let sealed = try? Data(contentsOf: url),
              let decoded = try? await HybridPQVault.shared.unsealCodable(
                  [NFCWriteJournalEntry].self,
                  from: sealed,
                  context: Self.vaultContext
              ) else {
            entriesCache = []
            return []
        }
        entriesCache = decoded
        return decoded
    }

    func entriesNeedingRecovery() async -> [NFCWriteJournalEntry] {
        await allEntries().filter { $0.state.needsUserRecovery }
    }

    @discardableResult
    func recordPreparedWrite(
        checkId: UUID,
        environment: CashuMintEnvironment,
        mintURL: String,
        amountSats: UInt64,
        recipientLabel: String,
        recipientPubkeyHex: String?,
        cdkOperationId: String?,
        encodedToken: String,
        rawCBORByteCount: Int
    ) async -> NFCWriteJournalEntry {
        let now = Date()
        let entry = NFCWriteJournalEntry(
            id: UUID(),
            checkId: checkId,
            environment: environment,
            mintURL: mintURL,
            amountSats: amountSats,
            recipientLabel: recipientLabel,
            recipientPubkeyHex: recipientPubkeyHex,
            cdkOperationId: cdkOperationId,
            encodedToken: encodedToken,
            rawCBORByteCount: rawCBORByteCount,
            state: .prepared,
            lastError: nil,
            createdAt: now,
            updatedAt: now
        )
        var all = await allEntries()
        all.insert(entry, at: 0)
        await persist(Array(all.prefix(Self.maxEntries)))
        return entry
    }

    func updateState(
        id: UUID,
        state: NFCWriteJournalState,
        error: String? = nil
    ) async -> NFCWriteJournalEntry? {
        var all = await allEntries()
        guard let idx = all.firstIndex(where: { $0.id == id }) else { return nil }
        all[idx].state = state
        all[idx].lastError = error
        all[idx].updatedAt = Date()
        await persist(all)
        return all[idx]
    }

    func removeEntry(id: UUID) async {
        var all = await allEntries()
        all.removeAll { $0.id == id }
        await persist(all)
    }

    private func persist(_ entries: [NFCWriteJournalEntry]) async {
        entriesCache = entries
        guard let sealed = try? await HybridPQVault.shared.sealCodable(
            entries,
            context: Self.vaultContext
        ) else { return }
        try? sealed.write(to: fileURL(), options: [.atomic, .completeFileProtection])
    }

    private func fileURL() -> URL {
        let baseDir: URL
        if let customStorageDirectory {
            try? FileManager.default.createDirectory(at: customStorageDirectory, withIntermediateDirectories: true)
            baseDir = customStorageDirectory
        } else {
            baseDir = SaltSecretHygiene.ensureExcludedFromBackupDirectory()
                .appendingPathComponent("NFCJournal", isDirectory: true)
            try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        }
        return baseDir.appendingPathComponent(Self.fileName)
    }
}
