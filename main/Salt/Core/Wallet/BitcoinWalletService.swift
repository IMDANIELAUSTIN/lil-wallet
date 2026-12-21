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
#if canImport(BitcoinDevKit)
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

enum BitcoinWalletError: LocalizedError, Sendable {
    case sdkNotLinked
    case invalidAddress
    case walletNotInitialized
    case insufficientFunds

    var errorDescription: String? {
        switch self {
        case .sdkNotLinked:
            return "Add `bitcoindevkit/bdk-swift` (`BitcoinDevKit` >= 3.2.0) in Xcode Package Dependencies to enable live Bitcoin SPV/Esplora signing."
        case .invalidAddress:
            return "Enter a valid Bitcoin address matching the active network."
        case .walletNotInitialized:
            return "Create or import a Bitcoin vault key first."
        case .insufficientFunds:
            return "Balance is insufficient to cover the amount plus mining fee."
        }
    }
}

private struct SealedBitcoinDescriptorMaterial: Codable, Sendable {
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

    #if canImport(BitcoinDevKit)
    private var bdkWallet: BitcoinDevKit.Wallet?
    #endif

    private static let seedFilePrefix = "salt_btc_seed_"
    private static let vaultContext = Data("salt.bitcoin.descriptor.v1".utf8)

    var isBDKLinked: Bool {
        #if canImport(BitcoinDevKit)
        return true
        #else
        return false
        #endif
    }

    private init() {
        refreshStoredDescriptorState()
    }

    func syncWithGlobalEnvironment(_ env: SaltNetworkEnvironment) {
        selectedNetwork = (env == .mainnet) ? .mainnet : .signet
        refreshStoredDescriptorState()
    }

    private func storageURL(for network: BitcoinNetworkRail) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SaltVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(Self.seedFilePrefix)\(network.rawValue).sealed.bin")
    }

    func refreshStoredDescriptorState() {
        let exists = FileManager.default.fileExists(atPath: storageURL(for: selectedNetwork).path)
        hasSovereignWallet = exists
        if !exists {
            currentReceiveAddress = ""
        }
    }

    func createOrLoadSovereignWallet() async throws {
        statusMessage = nil

        #if canImport(BitcoinDevKit)
        let bdkNet: BitcoinDevKit.Network = switch selectedNetwork {
        case .mainnet: .bitcoin
        case .testnet: .testnet4
        case .signet: .signet
        }

        let url = storageURL(for: selectedNetwork)
        let externalDesc: String
        let internalDesc: String

        if let encrypted = try? Data(contentsOf: url),
           let sealed = try? await HybridPQVault.shared.unsealCodable(
               SealedBitcoinDescriptorMaterial.self,
               from: encrypted,
               context: Self.vaultContext
           ) {
            externalDesc = sealed.externalDescriptor
            internalDesc = sealed.internalDescriptor
        } else {
            let mnemonic = Mnemonic(wordCount: .words12)
            let secretKey = DescriptorSecretKey(network: bdkNet, mnemonic: mnemonic, password: nil)
            let ext = Descriptor.newBip86(secretKey: secretKey, keychain: .external, network: bdkNet)
            let int = Descriptor.newBip86(secretKey: secretKey, keychain: .internal, network: bdkNet)
            externalDesc = ext.descriptionWithSecret(secretKey: secretKey)
            internalDesc = int.descriptionWithSecret(secretKey: secretKey)

            let material = SealedBitcoinDescriptorMaterial(
                externalDescriptor: externalDesc,
                internalDescriptor: internalDesc,
                createdAt: Date()
            )
            let sealed = try await HybridPQVault.shared.sealCodable(material, context: Self.vaultContext)
            try sealed.write(to: url, options: [.atomic, .completeFileProtection])
        }

        let extDescriptor = try Descriptor(descriptor: externalDesc, network: bdkNet)
        let intDescriptor = try Descriptor(descriptor: internalDesc, network: bdkNet)
        let dbPath = url.deletingPathExtension().appendingPathExtension("bdk.sqlite").path
        let conn = try Connection(path: dbPath)
        let loaded = try BitcoinDevKit.Wallet(
            descriptor: extDescriptor,
            changeDescriptor: intDescriptor,
            network: bdkNet,
            connection: conn
        )
        bdkWallet = loaded
        hasSovereignWallet = true
        rotateFreshReceiveAddress()
        await syncEsplora()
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
<<<<<<< Updated upstream
        hasSovereignWallet = true
        statusMessage = BitcoinWalletError.sdkNotLinked.localizedDescription
=======
        var sealed = try await HybridPQVault.shared.unsealCodable(
            SealedBitcoinDescriptorMaterial.self,
            from: encrypted,
            context: Self.vaultContext
        )
        sealed.backupVerified = true
        let resealed = try await HybridPQVault.shared.sealCodable(sealed, context: Self.vaultContext)
        try resealed.write(to: url, options: [.atomic, .completeFileProtection])
        isBackupVerified = true
    }

    /// Face ID / Passcode gated access to the sealed recovery phrase and derivation layout.
    func revealRecoveryMaterial() async throws -> (
        mnemonic: String,
        wordCount: Int,
        scriptStandard: BitcoinScriptStandard,
        layout: SaltMultiChainDerivationLayout,
        entropyReceipt: EntropyForgeReceipt?
    ) {
        try await BiometricSpendAuthorizer.authorizeIfRequired(
            action: .recoveryReveal,
            reason: "Authenticate to access your sovereign recovery phrase and backup tools."
        )
        let url = storageURL(for: selectedNetwork)
        guard let encrypted = try? Data(contentsOf: url) else {
            throw BitcoinWalletError.walletNotInitialized
        }
        let sealed = try await HybridPQVault.shared.unsealCodable(
            SealedBitcoinDescriptorMaterial.self,
            from: encrypted,
            context: Self.vaultContext
        )
        guard let phrase = sealed.mnemonicWords, !phrase.isEmpty else {
            throw BitcoinWalletError.walletNotInitialized
        }
        let standard = sealed.scriptStandard ?? .bip84NativeSegWit
        let layout = sealed.derivationLayout ?? SaltMultiChainDerivationLayout.layout(
            isolationMode: sealed.isolationMode ?? .unifiedMultiChain,
            bitcoinAccountPath: standard.derivationPath(for: selectedNetwork)
        )
        return (
            phrase,
            sealed.wordCount ?? phrase.split(separator: " ").count,
            standard,
            layout,
            sealed.entropyReceipt
        )
    }

    func buildRecoveryBackupPayload() async throws -> SaltRecoveryBackupPayload {
        let revealed = try await revealRecoveryMaterial()
        let cashuMeta = (revealed.layout.isolationMode == .unifiedMultiChain)
            ? CashuWalletService.shared.exportNUT13RecoveryMetadata()
            : nil

        return SaltRecoveryBackupPayload(
            mnemonicPhrase: revealed.mnemonic,
            wordCount: revealed.wordCount,
            scriptStandardRaw: revealed.scriptStandard.rawValue,
            networkRaw: selectedNetwork.rawValue,
            hasOptionalBIP39Passphrase: hasOptionalPassphrase,
            derivationLayout: revealed.layout,
            cashuRecovery: cashuMeta,
            entropyReceipt: revealed.entropyReceipt
        )
    }

    /// Pure deterministic derivation helper (used by UI previews and unit tests without touching persistent state).
    nonisolated static func derivePreviewAddresses(
        entropy: Data,
        passphrase: String = "",
        scriptStandard: BitcoinScriptStandard = .bip84NativeSegWit,
        network: BitcoinNetworkRail = .signet
    ) throws -> (mnemonic: String, firstReceiveAddress: String, externalDescriptorPublic: String) {
        #if canImport(BitcoinDevKit)
        let (bdkNet, netKind) = bdkNetwork(for: network)
        let mnemonic = try Mnemonic.fromEntropy(entropy: entropy)
        let secretKey = DescriptorSecretKey(
            networkKind: netKind,
            mnemonic: mnemonic,
            password: passphrase.isEmpty ? nil : passphrase
        )
        let ext: Descriptor
        switch scriptStandard {
        case .bip84NativeSegWit:
            ext = Descriptor.newBip84(secretKey: secretKey, keychainKind: .external, networkKind: netKind)
        case .bip86Taproot:
            ext = Descriptor.newBip86(secretKey: secretKey, keychainKind: .external, networkKind: netKind)
        }
        let address = try ext.deriveAddress(index: 0, network: bdkNet)
        return (mnemonic.description, address.description, ext.description)
        #else
        throw BitcoinWalletError.sdkNotLinked
>>>>>>> Stashed changes
        #endif
    }

    /// Always reveals a fresh single-use receive address (never reusing public keys) for stronger privacy & PQ hygiene.
    @discardableResult
    func rotateFreshReceiveAddress() -> String {
        #if canImport(BitcoinDevKit)
        if let wallet = bdkWallet {
            let info = wallet.revealNextAddress(keychain: .external)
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
        #if canImport(BitcoinDevKit)
        guard let wallet = bdkWallet else { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            let client = EsploraClient(url: selectedNetwork.esploraEndpoint)
            let request = wallet.startFullScan().build()
            let update = try client.fullScan(request: request, stopGap: 20, parallelRequests: 4)
            try wallet.applyUpdate(update: update)
            let bal = wallet.balance()
            balance = BitcoinBalanceSummary(
                confirmedSats: bal.confirmed.toSat(),
                unconfirmedSats: (bal.trustedPending.toSat() + bal.untrustedPending.toSat())
            )
            statusMessage = "Synced \(selectedNetwork.displayName)"
        } catch {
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

        #if canImport(BitcoinDevKit)
        if bdkWallet == nil {
            try await createOrLoadSovereignWallet()
        }
        guard let wallet = bdkWallet else {
            throw BitcoinWalletError.walletNotInitialized
        }

        let bdkNet: BitcoinDevKit.Network = switch selectedNetwork {
        case .mainnet: .bitcoin
        case .testnet: .testnet4
        case .signet: .signet
        }

        let recipient = try Address(address: trimmed, network: bdkNet)
        let psbt = try TxBuilder()
            .addRecipient(script: recipient.scriptPubkey(), amount: Amount.fromSat(satoshi: amountSats))
            .feeRate(feeRate: FeeRate.fromSatPerVb(satPerVb: UInt64(max(1, feeRate))))
            .finish(wallet: wallet)

        _ = try wallet.sign(psbt: psbt)
        let tx = try psbt.extractTx()
        let txid = tx.computeTxid()
        let client = EsploraClient(url: selectedNetwork.esploraEndpoint)
        try client.broadcast(transaction: tx)

        let payloadDict: [String: Any] = [
            "rail": "bitcoin",
            "operation": "send",
            "network": selectedNetwork == .mainnet ? "mainnet" : "testnet",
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
