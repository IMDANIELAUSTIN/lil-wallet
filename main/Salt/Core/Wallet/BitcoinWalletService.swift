//
//  BitcoinWalletService.swift
//  Salt
//
//  Non-custodial Bitcoin Mainnet & Testnet/Signet wallet backed by BitcoinDevKit (`bdk-swift`),
//  HybridPQVault secret sealing, fresh-address rotation (quantum hygiene), and Esplora sync.
//

import Foundation
import CryptoKit
import Observation
#if SALT_ENABLE_BDK
import BitcoinDevKit
#endif

enum BitcoinNetworkRail: String, CaseIterable, Identifiable, Codable, Sendable {
    case mainnet
    case testnet
    case signet

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mainnet: return "Bitcoin Mainnet"
        case .testnet: return "Bitcoin Testnet"
        case .signet: return "Bitcoin Signet (Learning)"
        }
    }

    var esploraEndpoint: String {
        switch self {
        case .mainnet: return "https://mempool.space/api"
        case .testnet: return "https://mempool.space/testnet4/api"
        case .signet: return "https://mutinynet.com/api"
        }
    }

    var hrpPrefix: String {
        self == .mainnet ? "bc1" : "tb1"
    }
}

#if SALT_ENABLE_BDK
extension BitcoinNetworkRail {
    var bdkNetwork: BitcoinDevKit.Network {
        switch self {
        case .mainnet: return .bitcoin
        case .testnet: return .testnet4
        case .signet: return .signet
        }
    }

    var bdkNetworkKind: BitcoinDevKit.NetworkKind {
        switch self {
        case .mainnet: return .main
        case .testnet, .signet: return .test
        }
    }
}
#endif

struct BitcoinBalanceSummary: Equatable, Sendable {
    let confirmedSats: UInt64
    let unconfirmedSats: UInt64
    var totalSats: UInt64 { confirmedSats + unconfirmedSats }

    var btcFormatted: String {
        let btc = Decimal(totalSats) / Decimal(100_000_000)
        return btc.formatted(.number.precision(.fractionLength(8)))
    }
}

struct BitcoinFeeSelection: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let satPerVByte: Float
    let estimatedTarget: String

    static let presets: [BitcoinFeeSelection] = [
        BitcoinFeeSelection(id: "eco", label: "Economy (~1 hr)", satPerVByte: 2.0, estimatedTarget: "6 blocks"),
        BitcoinFeeSelection(id: "std", label: "Standard (~20 min)", satPerVByte: 8.0, estimatedTarget: "2 blocks"),
        BitcoinFeeSelection(id: "pri", label: "Priority (~Next Block)", satPerVByte: 18.0, estimatedTarget: "1 block")
    ]
}

enum BitcoinWalletError: LocalizedError, Equatable, Sendable {
    case sdkNotLinked
    case invalidAddress
    case walletNotInitialized
    case insufficientFunds
    case signingIncomplete

    var errorDescription: String? {
        switch self {
        case .sdkNotLinked:
            return "Add `bitcoindevkit/bdk-swift` (`BitcoinDevKit` >= 3.2.0) in Xcode Package Dependencies and define `SALT_ENABLE_BDK` to enable live Bitcoin SPV/Esplora signing."
        case .invalidAddress:
            return "Enter a valid Bitcoin address matching the active network."
        case .walletNotInitialized:
            return "Create or import a Bitcoin vault key first."
        case .insufficientFunds:
            return "Balance is insufficient to cover the amount plus mining fee."
        case .signingIncomplete:
            return "Unable to finalize Bitcoin PSBT signature with the sovereign Taproot key."
        }
    }
}

struct SealedBitcoinDescriptorMaterial: Codable, Sendable {
    let externalDescriptor: String
    let internalDescriptor: String
    let createdAt: Date
}

@MainActor
@Observable
final class BitcoinWalletService {
    static let shared = BitcoinWalletService()

    var selectedNetwork: BitcoinNetworkRail = .signet
    var balance = BitcoinBalanceSummary(confirmedSats: 0, unconfirmedSats: 0)
    var currentReceiveAddress: String = ""
    var rotatedReceiveCount: Int = 0
    var selectedFeePreset: BitcoinFeeSelection = BitcoinFeeSelection.presets[1]
    var isSyncing = false
    var statusMessage: String?
    var hasSovereignWallet = false

    #if SALT_ENABLE_BDK
    private var bdkWallet: BitcoinDevKit.Wallet?
    private var bdkPersister: Persister?
    private var loadedWalletNetwork: BitcoinNetworkRail?
    #endif

    private let customStorageDirectory: URL?
    static let seedFilePrefix = "salt_btc_seed_"
    static let vaultContext = Data("salt.bitcoin.descriptor.v1".utf8)
    private static let esploraTimeoutSeconds: UInt64 = 15

    var isBDKLinked: Bool {
        #if SALT_ENABLE_BDK
        return true
        #else
        return false
        #endif
    }

    internal init(storageDirectory: URL? = nil, initialNetwork: BitcoinNetworkRail? = nil) {
        self.customStorageDirectory = storageDirectory
        if let initialNetwork {
            self.selectedNetwork = initialNetwork
        } else {
            self.selectedNetwork = (SaltBackendConfig.networkEnvironment == .mainnet) ? .mainnet : .signet
        }
        refreshStoredDescriptorState()
    }

    func syncWithGlobalEnvironment(_ env: SaltNetworkEnvironment) {
        let target: BitcoinNetworkRail = (env == .mainnet) ? .mainnet : .signet
        guard selectedNetwork != target else {
            refreshStoredDescriptorState()
            return
        }
        selectedNetwork = target
        #if SALT_ENABLE_BDK
        bdkWallet = nil
        bdkPersister = nil
        loadedWalletNetwork = nil
        #endif
        balance = BitcoinBalanceSummary(confirmedSats: 0, unconfirmedSats: 0)
        currentReceiveAddress = ""
        rotatedReceiveCount = 0
        statusMessage = nil
        refreshStoredDescriptorState()
    }

    internal func storageURL(for network: BitcoinNetworkRail) -> URL {
        let dir: URL
        if let customStorageDirectory {
            dir = customStorageDirectory
        } else {
            dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SaltVault", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(Self.seedFilePrefix)\(network.rawValue).sealed.bin")
    }

    private func sqliteURL(for network: BitcoinNetworkRail) -> URL {
        storageURL(for: network).deletingPathExtension().appendingPathExtension("bdk.sqlite")
    }

    private func removeSQLiteFiles(at dbURL: URL) {
        let fm = FileManager.default
        let paths = [dbURL.path, "\(dbURL.path)-wal", "\(dbURL.path)-shm"]
        for path in paths where fm.fileExists(atPath: path) {
            try? fm.removeItem(atPath: path)
        }
    }

    #if SALT_ENABLE_BDK
    private func updateBalance(from wallet: BitcoinDevKit.Wallet) {
        let bal = wallet.balance()
        balance = BitcoinBalanceSummary(
            confirmedSats: bal.confirmed.toSat(),
            unconfirmedSats: bal.trustedPending.toSat() + bal.untrustedPending.toSat()
        )
    }
    #endif

    func refreshStoredDescriptorState() {
        let exists = FileManager.default.fileExists(atPath: storageURL(for: selectedNetwork).path)
        hasSovereignWallet = exists
        if !exists {
            currentReceiveAddress = ""
        }
    }

    func createOrLoadSovereignWallet(syncAfterLoad: Bool = true) async throws {
        statusMessage = nil

        #if SALT_ENABLE_BDK
        let network = selectedNetwork
        let bdkNet = network.bdkNetwork
        let bdkNetKind = network.bdkNetworkKind

        if let existing = bdkWallet, loadedWalletNetwork == network {
            hasSovereignWallet = true
            if currentReceiveAddress.isEmpty {
                let receiveInfo = existing.nextUnusedAddress(keychain: .external)
                if let persister = bdkPersister {
                    _ = try? existing.persist(persister: persister)
                }
                currentReceiveAddress = receiveInfo.address.description
            }
            updateBalance(from: existing)
            if syncAfterLoad {
                await syncEsplora()
            }
            return
        }

        // Release any open SQLite handle from a different network before opening the target DB.
        bdkWallet = nil
        bdkPersister = nil
        loadedWalletNetwork = nil

        let url = storageURL(for: network)
        let dbURL = sqliteURL(for: network)
        let externalDesc: String
        let internalDesc: String
        var generatedFreshDescriptors = false

        if let encrypted = try? Data(contentsOf: url),
           let sealed = try? await HybridPQVault.shared.unsealCodable(
               SealedBitcoinDescriptorMaterial.self,
               from: encrypted,
               context: Self.vaultContext
           ),
           !sealed.externalDescriptor.hasPrefix("pending-bdk-"),
           !sealed.internalDescriptor.hasPrefix("pending-bdk-"),
           (try? Descriptor(descriptor: sealed.externalDescriptor, networkKind: bdkNetKind)) != nil,
           (try? Descriptor(descriptor: sealed.internalDescriptor, networkKind: bdkNetKind)) != nil {
            externalDesc = sealed.externalDescriptor
            internalDesc = sealed.internalDescriptor
        } else {
            let mnemonic = Mnemonic(wordCount: .words12)
            let secretKey = DescriptorSecretKey(networkKind: bdkNetKind, mnemonic: mnemonic, password: nil)
            let ext = Descriptor.newBip86(secretKey: secretKey, keychainKind: .external, networkKind: bdkNetKind)
            let int = Descriptor.newBip86(secretKey: secretKey, keychainKind: .internal, networkKind: bdkNetKind)
            externalDesc = ext.toStringWithSecret()
            internalDesc = int.toStringWithSecret()
            generatedFreshDescriptors = true

            let material = SealedBitcoinDescriptorMaterial(
                externalDescriptor: externalDesc,
                internalDescriptor: internalDesc,
                createdAt: Date()
            )
            let sealed = try await HybridPQVault.shared.sealCodable(material, context: Self.vaultContext)
            try sealed.write(to: url, options: [.atomic, .completeFileProtection])
            removeSQLiteFiles(at: dbURL)
        }

        let extDescriptor = try Descriptor(descriptor: externalDesc, networkKind: bdkNetKind)
        let intDescriptor = try Descriptor(descriptor: internalDesc, networkKind: bdkNetKind)
        let persister = try Persister.newSqlite(path: dbURL.path)

        let loaded: BitcoinDevKit.Wallet
        if generatedFreshDescriptors {
            loaded = try BitcoinDevKit.Wallet(
                descriptor: extDescriptor,
                changeDescriptor: intDescriptor,
                network: bdkNet,
                persister: persister
            )
        } else {
            do {
                loaded = try BitcoinDevKit.Wallet.load(
                    descriptor: extDescriptor,
                    changeDescriptor: intDescriptor,
                    persister: persister
                )
            } catch LoadWithPersistError.CouldNotLoad {
                loaded = try BitcoinDevKit.Wallet(
                    descriptor: extDescriptor,
                    changeDescriptor: intDescriptor,
                    network: bdkNet,
                    persister: persister
                )
            }
        }

        bdkPersister = persister
        bdkWallet = loaded
        loadedWalletNetwork = network
        hasSovereignWallet = true

        let receiveInfo = loaded.nextUnusedAddress(keychain: .external)
        _ = try? loaded.persist(persister: persister)
        currentReceiveAddress = receiveInfo.address.description
        updateBalance(from: loaded)

        if syncAfterLoad {
            await syncEsplora()
        }
        #else
        // Persist a sealed placeholder descriptor commitment until BDK SPM framework is linked in Xcode.
        let url = storageURL(for: selectedNetwork)
        if !FileManager.default.fileExists(atPath: url.path) {
            let entropy = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
            let material = SealedBitcoinDescriptorMaterial(
                externalDescriptor: "pending-bdk-taproot-\(entropy.prefix(16))",
                internalDescriptor: "pending-bdk-change-\(entropy.prefix(16))",
                createdAt: Date()
            )
            let sealed = try await HybridPQVault.shared.sealCodable(material, context: Self.vaultContext)
            try sealed.write(to: url, options: [.atomic, .completeFileProtection])
        }
        hasSovereignWallet = true
        statusMessage = BitcoinWalletError.sdkNotLinked.localizedDescription
        #endif
    }

    /// Always reveals a fresh single-use receive address (never reusing public keys) for stronger privacy & PQ hygiene.
    @discardableResult
    func rotateFreshReceiveAddress() -> String {
        #if SALT_ENABLE_BDK
        if let wallet = bdkWallet {
            let info = wallet.revealNextAddress(keychain: .external)
            if let persister = bdkPersister {
                _ = try? wallet.persist(persister: persister)
            }
            currentReceiveAddress = info.address.description
            rotatedReceiveCount += 1
            return currentReceiveAddress
        }
        #endif
        return currentReceiveAddress
    }

    func buildBIP21RequestURI(sats: UInt64?) -> String {
        let addr = currentReceiveAddress.isEmpty ? rotateFreshReceiveAddress() : currentReceiveAddress
        guard !addr.isEmpty else { return "" }
        guard let sats, sats > 0 else {
            return "bitcoin:\(addr)"
        }
        let btc = Decimal(sats) / Decimal(100_000_000)
        return "bitcoin:\(addr)?amount=\(btc)"
    }

    func syncEsplora() async {
        #if SALT_ENABLE_BDK
        guard let wallet = bdkWallet, loadedWalletNetwork == selectedNetwork else { return }
        let targetNetwork = selectedNetwork
        let endpoint = targetNetwork.esploraEndpoint
        let timeout = Self.esploraTimeoutSeconds
        isSyncing = true
        defer { isSyncing = false }

        do {
            let request = try wallet.startFullScan().build()
            let update = try await Task.detached(priority: .userInitiated) {
                let client = EsploraClient(url: endpoint, timeout: timeout)
                return try client.fullScan(request: request, stopGap: 20, parallelRequests: 4)
            }.value

            guard bdkWallet === wallet, selectedNetwork == targetNetwork else { return }
            try wallet.applyUpdate(update: update)
            if let persister = bdkPersister {
                _ = try? wallet.persist(persister: persister)
            }
            updateBalance(from: wallet)

            let freshUnused = wallet.nextUnusedAddress(keychain: .external)
            if freshUnused.address.description != currentReceiveAddress {
                currentReceiveAddress = freshUnused.address.description
                if let persister = bdkPersister {
                    _ = try? wallet.persist(persister: persister)
                }
            }
            statusMessage = "Synced \(targetNetwork.displayName)"
        } catch {
            guard selectedNetwork == targetNetwork else { return }
            statusMessage = "Sync failed: \(error.localizedDescription)"
        }
        #else
        statusMessage = BitcoinWalletError.sdkNotLinked.localizedDescription
        #endif
    }

    func sendBitcoin(
        to destinationAddress: String,
        amountSats: UInt64,
        feeRate: Float
    ) async throws -> PendingOperationIntent {
        let trimmed = destinationAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BitcoinWalletError.invalidAddress
        }
        guard amountSats > 0 else {
            throw BitcoinWalletError.insufficientFunds
        }

        #if SALT_ENABLE_BDK
        if bdkWallet == nil || loadedWalletNetwork != selectedNetwork {
            try await createOrLoadSovereignWallet()
        }
        guard let wallet = bdkWallet else {
            throw BitcoinWalletError.walletNotInitialized
        }

        let targetNetwork = selectedNetwork
        let bdkNet = targetNetwork.bdkNetwork
        let endpoint = targetNetwork.esploraEndpoint
        let timeout = Self.esploraTimeoutSeconds

        let recipient: Address
        do {
            recipient = try Address(address: trimmed, network: bdkNet)
        } catch {
            throw BitcoinWalletError.invalidAddress
        }
        guard recipient.isValidForNetwork(network: bdkNet) else {
            throw BitcoinWalletError.invalidAddress
        }

        let clampedSatVb = UInt64(max(1.0, feeRate.rounded(.up)))
        let parsedFeeRate = try FeeRate.fromSatPerVb(satVb: clampedSatVb)

        let psbt: Psbt
        do {
            psbt = try TxBuilder()
                .addRecipient(script: recipient.scriptPubkey(), amount: Amount.fromSat(satoshi: amountSats))
                .feeRate(feeRate: parsedFeeRate)
                .finish(wallet: wallet)
        } catch CreateTxError.InsufficientFunds, CreateTxError.NoUtxosSelected {
            throw BitcoinWalletError.insufficientFunds
        } catch CreateTxError.CoinSelection(let message) where message.localizedCaseInsensitiveContains("insufficient") {
            throw BitcoinWalletError.insufficientFunds
        }

        let finalized = try wallet.sign(psbt: psbt)
        guard finalized else {
            throw BitcoinWalletError.signingIncomplete
        }
        let tx = try psbt.extractTx()
        let txid = tx.computeTxid().description

        try await Task.detached(priority: .userInitiated) {
            let client = EsploraClient(url: endpoint, timeout: timeout)
            try client.broadcast(transaction: tx)
        }.value

        if let persister = bdkPersister {
            _ = try? wallet.persist(persister: persister)
        }

        let payloadDict: [String: Any] = [
            "rail": "bitcoin",
            "operation": "send",
            "network": targetNetwork == .mainnet ? "mainnet" : "testnet",
            "amountDisplay": "\(amountSats) sats",
            "assetSymbol": "BTC",
            "chainTxHash": txid,
            "gasSponsored": false
        ]
        let bodyData = (try? JSONSerialization.data(withJSONObject: payloadDict, options: [.sortedKeys])) ?? Data()
        let intent = await IdempotentOutboxStore.shared.createIntent(
            endpoint: "/v1/transfers/track",
            body: bodyData,
            rail: "bitcoin",
            summaryTitle: "Send \(amountSats) sats"
        )

        struct TrackResponse: Decodable { let txId: String?; let status: String? }
        if SaltBackendConfig.isConfigured,
           let tracked = try? await SaltBackendClient.shared.executeIdempotentIntent(intent, responseType: TrackResponse.self) {
            await IdempotentOutboxStore.shared.updateIntent(
                idempotencyKey: intent.idempotencyKey,
                state: .initiated,
                serverTxID: tracked.txId,
                chainTxHash: txid
            )
        } else {
            await IdempotentOutboxStore.shared.updateIntent(
                idempotencyKey: intent.idempotencyKey,
                state: .initiated,
                chainTxHash: txid
            )
        }
        await RealtimeStatusCoordinator.shared.refreshOutbox()
        await syncEsplora()
        return intent
        #else
        throw BitcoinWalletError.sdkNotLinked
        #endif
    }
}
