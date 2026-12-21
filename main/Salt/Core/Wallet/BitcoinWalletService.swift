//
//  BitcoinWalletService.swift
//  Salt
//
//  Non-custodial Bitcoin Mainnet & Testnet4/Signet wallet backed by BitcoinDevKit (`bdk-swift` 3.2.0),
//  HybridPQVault secret sealing, fresh-address rotation, BIP-84 Native SegWit default + BIP-86 Taproot,
//  and off-MainActor Esplora sync & PSBT signing.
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
        case .testnet: return "Bitcoin Testnet4"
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

enum BitcoinScriptStandard: String, CaseIterable, Identifiable, Codable, Sendable {
    case bip84NativeSegWit
    case bip86Taproot

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bip84NativeSegWit: return "BIP-84 Native SegWit"
        case .bip86Taproot: return "BIP-86 Taproot"
        }
    }

    var shortBadge: String {
        switch self {
        case .bip84NativeSegWit: return "BIP-84 · bc1q/tb1q"
        case .bip86Taproot: return "BIP-86 · bc1p/tb1p"
        }
    }

    var securityNote: String {
        switch self {
        case .bip84NativeSegWit:
            return "Default Bitcoin account standard. Keeps public keys hashed (HASH160) behind bc1q/tb1q until spent."
        case .bip86Taproot:
            return "Taproot account standard (bc1p/tb1p). Exposes x-only public keys directly in unspent outputs."
        }
    }

    func derivationPath(for network: BitcoinNetworkRail) -> String {
        let coinType = (network == .mainnet) ? "0'" : "1'"
        switch self {
        case .bip84NativeSegWit: return "m/84'/\(coinType)/0'"
        case .bip86Taproot: return "m/86'/\(coinType)/0'"
        }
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

struct BitcoinTransactionSummary: Identifiable, Equatable, Sendable {
    let id: String
    let sentSats: UInt64
    let receivedSats: UInt64
    let netSats: Int64
    let isConfirmed: Bool
    let confirmationHeight: UInt32?
    let timestamp: Date?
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
    case invalidMnemonic
    case walletNotInitialized
    case insufficientFunds
<<<<<<< Updated upstream
    case signingIncomplete
=======
>>>>>>> Stashed changes
    case mainnetReviewRequired

    var errorDescription: String? {
        switch self {
        case .sdkNotLinked:
            return "Add `bitcoindevkit/bdk-swift` (`BitcoinDevKit` >= 3.2.0) in Xcode Package Dependencies to enable live Bitcoin SPV/Esplora signing."
        case .invalidAddress:
            return "Enter a valid Bitcoin address matching the active network."
        case .invalidMnemonic:
            return "Enter a valid 12-word or 24-word BIP-39 recovery phrase."
        case .walletNotInitialized:
            return "Create or import a Bitcoin vault key first."
        case .insufficientFunds:
            return "Balance is insufficient to cover the amount plus mining fee."
<<<<<<< Updated upstream
        case .signingIncomplete:
            return "Unable to finalize Bitcoin PSBT signature with the sovereign key."
=======
>>>>>>> Stashed changes
        case .mainnetReviewRequired:
            return "Complete the Pre-Mainnet Cryptographic Review & Recovery Drill confirmation before using real Mainnet funds."
        }
    }
}

struct SealedBitcoinDescriptorMaterial: Codable, Sendable {
    let externalDescriptor: String
    let internalDescriptor: String
    let createdAt: Date
    let scriptStandard: BitcoinScriptStandard?
    let wordCount: Int?
    let hasPassphrase: Bool?
    let isolationMode: SaltSeedIsolationMode?
    let derivationLayout: SaltMultiChainDerivationLayout?
    let entropyReceipt: EntropyForgeReceipt?
    var backupVerified: Bool?
    let mnemonicWords: String?
<<<<<<< Updated upstream

    init(
        externalDescriptor: String,
        internalDescriptor: String,
        createdAt: Date,
        scriptStandard: BitcoinScriptStandard? = nil,
        wordCount: Int? = nil,
        hasPassphrase: Bool? = nil,
        isolationMode: SaltSeedIsolationMode? = nil,
        derivationLayout: SaltMultiChainDerivationLayout? = nil,
        entropyReceipt: EntropyForgeReceipt? = nil,
        backupVerified: Bool? = nil,
        mnemonicWords: String? = nil
    ) {
        self.externalDescriptor = externalDescriptor
        self.internalDescriptor = internalDescriptor
        self.createdAt = createdAt
        self.scriptStandard = scriptStandard
        self.wordCount = wordCount
        self.hasPassphrase = hasPassphrase
        self.isolationMode = isolationMode
        self.derivationLayout = derivationLayout
        self.entropyReceipt = entropyReceipt
        self.backupVerified = backupVerified
        self.mnemonicWords = mnemonicWords
    }
=======
>>>>>>> Stashed changes
}

@MainActor
@Observable
final class BitcoinWalletService {
    static let shared = BitcoinWalletService()

    var selectedNetwork: BitcoinNetworkRail = .signet
    var selectedScriptStandard: BitcoinScriptStandard = .bip84NativeSegWit
    var selectedIsolationMode: SaltSeedIsolationMode = .unifiedMultiChain
    var balance = BitcoinBalanceSummary(confirmedSats: 0, unconfirmedSats: 0)
    var currentReceiveAddress: String = ""
    var rotatedReceiveCount: Int = 0
    var feePresets: [BitcoinFeeSelection] = BitcoinFeeSelection.presets
    var selectedFeePreset: BitcoinFeeSelection = BitcoinFeeSelection.presets[1]
    var transactions: [BitcoinTransactionSummary] = []
    var isSyncing = false
    var statusMessage: String?
    var hasSovereignWallet = false
    var activeWordCount: Int = 24
    var hasOptionalPassphrase = false
    var isBackupVerified = false
    var lastEntropyReceipt: EntropyForgeReceipt?
    var activeDerivationLayout: SaltMultiChainDerivationLayout?

    #if canImport(BitcoinDevKit)
    private var bdkWallet: BitcoinDevKit.Wallet?
    private var bdkPersister: Persister?
<<<<<<< Updated upstream
    private var loadedWalletNetwork: BitcoinNetworkRail?
=======
>>>>>>> Stashed changes
    #endif

    private let customStorageDirectory: URL?
    static let seedFilePrefix = "salt_btc_seed_"
    static let vaultContext = Data("salt.bitcoin.descriptor.v1".utf8)
    private static let esploraTimeoutSeconds: UInt64 = 15

    var isBDKLinked: Bool {
        #if canImport(BitcoinDevKit)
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
        let nextRail: BitcoinNetworkRail = (env == .mainnet) ? .mainnet : .signet
<<<<<<< Updated upstream
        guard nextRail != selectedNetwork else {
            refreshStoredDescriptorState()
            return
        }
=======
        guard nextRail != selectedNetwork else { return }
>>>>>>> Stashed changes
        selectedNetwork = nextRail
        #if canImport(BitcoinDevKit)
        bdkWallet = nil
        bdkPersister = nil
<<<<<<< Updated upstream
        loadedWalletNetwork = nil
        #endif
        transactions = []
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
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } else {
            dir = SaltSecretHygiene.ensureExcludedFromBackupDirectory()
        }
=======
        #endif
        transactions = []
        balance = BitcoinBalanceSummary(confirmedSats: 0, unconfirmedSats: 0)
        refreshStoredDescriptorState()
    }

    private func storageURL(for network: BitcoinNetworkRail) -> URL {
        let dir = SaltSecretHygiene.ensureExcludedFromBackupDirectory()
>>>>>>> Stashed changes
        return dir.appendingPathComponent("\(Self.seedFilePrefix)\(network.rawValue).sealed.bin")
    }

    private func sqliteURL(for network: BitcoinNetworkRail) -> URL {
        storageURL(for: network).deletingPathExtension().appendingPathExtension("bdk.sqlite")
    }

    func refreshStoredDescriptorState() {
        let exists = FileManager.default.fileExists(atPath: storageURL(for: selectedNetwork).path)
        hasSovereignWallet = exists
        if !exists {
            currentReceiveAddress = ""
            isBackupVerified = false
            lastEntropyReceipt = nil
            activeDerivationLayout = nil
        }
    }

    // MARK: - Provision, Load, and Import

<<<<<<< Updated upstream
    /// Default quick creation or load using Apple's hardware CSPRNG (24-word BIP-39 + BIP-84 Native SegWit default).
    func createOrLoadSovereignWallet(
        scriptStandard: BitcoinScriptStandard? = nil,
        syncAfterLoad: Bool = true
    ) async throws {
        statusMessage = nil

        #if canImport(BitcoinDevKit)
        let network = selectedNetwork
        if let existing = bdkWallet, loadedWalletNetwork == network {
            hasSovereignWallet = true
            if currentReceiveAddress.isEmpty {
                let info = existing.nextUnusedAddress(keychain: .external)
                if let persister = bdkPersister {
                    _ = try? existing.persist(persister: persister)
                }
                currentReceiveAddress = info.address.description
            }
            updateBalance(from: existing)
            refreshTransactionHistory(from: existing)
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
        let (_, netKind) = Self.bdkNetwork(for: network)
=======
    /// Default quick creation or load using Apple's hardware CSPRNG (24-word BIP-39 + BIP-84 Native SegWit).
    func createOrLoadSovereignWallet() async throws {
        statusMessage = nil

        #if canImport(BitcoinDevKit)
        let url = storageURL(for: selectedNetwork)
>>>>>>> Stashed changes

        if let encrypted = try? Data(contentsOf: url),
           let sealed = try? await HybridPQVault.shared.unsealCodable(
               SealedBitcoinDescriptorMaterial.self,
               from: encrypted,
               context: Self.vaultContext
           ) {
<<<<<<< Updated upstream
            if sealed.externalDescriptor.hasPrefix("pending-bdk-") ||
                sealed.internalDescriptor.hasPrefix("pending-bdk-") ||
                (try? Descriptor(descriptor: sealed.externalDescriptor, networkKind: netKind)) == nil ||
                (try? Descriptor(descriptor: sealed.internalDescriptor, networkKind: netKind)) == nil {
                // Clean up pre-BDK placeholder so user receives a genuine BDK wallet
                cleanupStoredVaultFiles(for: network)
            } else {
                try loadWalletFromSealedMaterial(sealed, network: network)
                if syncAfterLoad {
                    await syncEsplora()
                }
=======
            if sealed.externalDescriptor.hasPrefix("pending-bdk-") {
                // Clean up pre-BDK placeholder so user receives a genuine BDK wallet
                cleanupStoredVaultFiles(for: selectedNetwork)
            } else {
                try loadWalletFromSealedMaterial(sealed, network: selectedNetwork)
                await syncEsplora()
>>>>>>> Stashed changes
                return
            }
        }

        // Fresh default provisioning: 24-word (256-bit) BIP-39 via Apple SecRandomCopyBytes + BIP-84 Native SegWit
        var (entropy, receipt) = try SensorDiceEntropyEngine.generateCSPRNGEntropy(byteCount: 32)
        defer { SaltSecretHygiene.zeroize(&entropy) }

        _ = try await provisionSovereignWallet(
            entropy: entropy,
            passphrase: "",
<<<<<<< Updated upstream
            scriptStandard: scriptStandard ?? selectedScriptStandard,
            isolationMode: selectedIsolationMode,
            entropyReceipt: receipt,
            network: network,
            syncAfterLoad: syncAfterLoad
=======
            scriptStandard: .bip84NativeSegWit,
            isolationMode: .unifiedMultiChain,
            entropyReceipt: receipt,
            network: selectedNetwork
>>>>>>> Stashed changes
        )
        #else
        throw BitcoinWalletError.sdkNotLinked
        #endif
    }

    /// Provisions a new sovereign Bitcoin wallet from verified entropy (Apple CSPRNG or CSPRNG + 3D Dual Dice).
    /// Returns the newly generated BIP-39 mnemonic words for one-time user verification.
    @discardableResult
    func provisionSovereignWallet(
        entropy: Data,
        passphrase: String,
        scriptStandard: BitcoinScriptStandard,
        isolationMode: SaltSeedIsolationMode,
        entropyReceipt: EntropyForgeReceipt,
<<<<<<< Updated upstream
        network: BitcoinNetworkRail? = nil,
        syncAfterLoad: Bool = true
=======
        network: BitcoinNetworkRail? = nil
>>>>>>> Stashed changes
    ) async throws -> String {
        statusMessage = nil
        let targetNetwork = network ?? selectedNetwork
        selectedNetwork = targetNetwork

        #if canImport(BitcoinDevKit)
        var entropyCopy = entropy
        defer { SaltSecretHygiene.zeroize(&entropyCopy) }

        let mnemonic = try Mnemonic.fromEntropy(entropy: entropyCopy)
        let mnemonicPhrase = mnemonic.description
        let wordCount = mnemonicPhrase.split(separator: " ").count

        try await persistAndActivateWallet(
            mnemonic: mnemonic,
            mnemonicPhrase: mnemonicPhrase,
            wordCount: wordCount,
            passphrase: passphrase,
            scriptStandard: scriptStandard,
            isolationMode: isolationMode,
            entropyReceipt: entropyReceipt,
            backupVerified: false,
            network: targetNetwork
        )
<<<<<<< Updated upstream
        if syncAfterLoad {
            await syncEsplora()
        }
=======
        await syncEsplora()
>>>>>>> Stashed changes
        return mnemonicPhrase
        #else
        throw BitcoinWalletError.sdkNotLinked
        #endif
    }

    /// Imports / restores an existing 12-word or 24-word BIP-39 recovery phrase.
    func importSovereignWallet(
        mnemonicPhrase: String,
        passphrase: String,
        scriptStandard: BitcoinScriptStandard,
        isolationMode: SaltSeedIsolationMode,
<<<<<<< Updated upstream
        network: BitcoinNetworkRail? = nil,
        syncAfterLoad: Bool = true
=======
        network: BitcoinNetworkRail? = nil
>>>>>>> Stashed changes
    ) async throws {
        statusMessage = nil
        let normalized = mnemonicPhrase
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        let words = normalized.split(separator: " ")
        guard words.count == 12 || words.count == 24 else {
            throw BitcoinWalletError.invalidMnemonic
        }

        #if canImport(BitcoinDevKit)
        let targetNetwork = network ?? selectedNetwork
        selectedNetwork = targetNetwork

        let mnemonic: Mnemonic
        do {
            mnemonic = try Mnemonic.fromString(mnemonic: normalized)
        } catch {
            throw BitcoinWalletError.invalidMnemonic
        }

        let receipt = EntropyForgeReceipt(
            mode: .appleCSPRNGOnly,
            createdAt: Date(),
            bitStrength: words.count == 24 ? 256 : 128,
            rollCount: 0,
            sensorFrameCount: 0,
            estimatedPhysicalEntropyBits: Double(words.count == 24 ? 256 : 128),
            mixingAlgorithm: "Imported BIP-39 Phrase"
        )

        try await persistAndActivateWallet(
            mnemonic: mnemonic,
            mnemonicPhrase: normalized,
            wordCount: words.count,
            passphrase: passphrase,
            scriptStandard: scriptStandard,
            isolationMode: isolationMode,
            entropyReceipt: receipt,
            backupVerified: true,
            network: targetNetwork
        )
<<<<<<< Updated upstream
        if syncAfterLoad {
            await syncEsplora()
        }
=======
        await syncEsplora()
>>>>>>> Stashed changes
        #else
        throw BitcoinWalletError.sdkNotLinked
        #endif
    }

    func markBackupVerified() async throws {
        let url = storageURL(for: selectedNetwork)
        guard let encrypted = try? Data(contentsOf: url) else {
            throw BitcoinWalletError.walletNotInitialized
        }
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
        try await BiometricSpendAuthorizer.authorizeSpend(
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
        #endif
    }

    // MARK: - Address Rotation & BIP-21

    /// Always reveals a fresh single-use receive address (never reusing public keys) and persists the index.
    @discardableResult
    func rotateFreshReceiveAddress() -> String {
        #if canImport(BitcoinDevKit)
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

    // MARK: - Off-MainActor Esplora Sync

    func syncEsplora() async {
        #if canImport(BitcoinDevKit)
        guard let wallet = bdkWallet, loadedWalletNetwork == selectedNetwork else { return }
        let targetNetwork = selectedNetwork
        let endpoint = targetNetwork.esploraEndpoint
        let timeout = Self.esploraTimeoutSeconds
        isSyncing = true
        defer { isSyncing = false }

        do {
            let request = try wallet.startFullScan().build()
<<<<<<< Updated upstream
            let (update, estimates) = try await Task.detached(priority: .userInitiated) {
                let client = EsploraClient(url: endpoint, proxy: nil, timeout: timeout)
=======
            let endpoint = selectedNetwork.esploraEndpoint

            let (update, estimates) = try await Task.detached(priority: .userInitiated) {
                let client = EsploraClient(url: endpoint, proxy: nil, timeout: 15)
>>>>>>> Stashed changes
                let update = try client.fullScan(request: request, stopGap: 20, parallelRequests: 4)
                let fees = try? client.getFeeEstimates()
                return (update, fees)
            }.value

<<<<<<< Updated upstream
            guard bdkWallet === wallet, selectedNetwork == targetNetwork else { return }
=======
>>>>>>> Stashed changes
            try wallet.applyUpdate(update: update)
            if let persister = bdkPersister {
                _ = try? wallet.persist(persister: persister)
            }

<<<<<<< Updated upstream
            updateBalance(from: wallet)
            let freshUnused = wallet.nextUnusedAddress(keychain: .external)
            if freshUnused.address.description != currentReceiveAddress {
                currentReceiveAddress = freshUnused.address.description
                if let persister = bdkPersister {
                    _ = try? wallet.persist(persister: persister)
                }
            }
            updateFeePresets(from: estimates)
            refreshTransactionHistory(from: wallet)
            statusMessage = "Synced \(targetNetwork.displayName)"
=======
            let bal = wallet.balance()
            balance = BitcoinBalanceSummary(
                confirmedSats: bal.confirmed.toSat(),
                unconfirmedSats: (bal.trustedPending.toSat() + bal.untrustedPending.toSat())
            )
            updateFeePresets(from: estimates)
            refreshTransactionHistory(from: wallet)
            statusMessage = "Synced \(selectedNetwork.displayName)"
>>>>>>> Stashed changes
        } catch {
            guard selectedNetwork == targetNetwork else { return }
            statusMessage = "Sync failed: \(error.localizedDescription)"
        }
        #else
        statusMessage = BitcoinWalletError.sdkNotLinked.localizedDescription
        #endif
    }

    // MARK: - Live PSBT Signing & Broadcast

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
        if bdkWallet == nil || loadedWalletNetwork != selectedNetwork {
            try await createOrLoadSovereignWallet()
        }
        guard let wallet = bdkWallet else {
            throw BitcoinWalletError.walletNotInitialized
        }

<<<<<<< Updated upstream
        let targetNetwork = selectedNetwork
        let (bdkNet, _) = Self.bdkNetwork(for: targetNetwork)
=======
        let (bdkNet, _) = Self.bdkNetwork(for: selectedNetwork)
>>>>>>> Stashed changes
        let recipient: Address
        do {
            recipient = try Address(address: trimmed, network: bdkNet)
        } catch {
            throw BitcoinWalletError.invalidAddress
<<<<<<< Updated upstream
        }
        guard recipient.isValidForNetwork(network: bdkNet) else {
            throw BitcoinWalletError.invalidAddress
        }

        let clampedSatVb = UInt64(max(1.0, feeRate.rounded(.up)))
        let feeRateObj = try FeeRate.fromSatPerVb(satVb: clampedSatVb)
        let psbt: Psbt
        do {
            psbt = try TxBuilder()
                .addRecipient(script: recipient.scriptPubkey(), amount: Amount.fromSat(satoshi: amountSats))
                .feeRate(feeRate: feeRateObj)
                .finish(wallet: wallet)
        } catch CreateTxError.InsufficientFunds, CreateTxError.NoUtxosSelected {
            throw BitcoinWalletError.insufficientFunds
        } catch CreateTxError.CoinSelection(let message) where message.localizedCaseInsensitiveContains("insufficient") {
            throw BitcoinWalletError.insufficientFunds
        }
=======
        }

        let feeRateObj = try FeeRate.fromSatPerVb(satVb: UInt64(max(1, feeRate)))
        let psbt = try TxBuilder()
            .addRecipient(script: recipient.scriptPubkey(), amount: Amount.fromSat(satoshi: amountSats))
            .feeRate(feeRate: feeRateObj)
            .finish(wallet: wallet)
>>>>>>> Stashed changes

        let finalized = try wallet.sign(psbt: psbt)
        guard finalized else {
            throw BitcoinWalletError.signingIncomplete
        }
        let tx = try psbt.extractTx()
        let txid = tx.computeTxid().description
<<<<<<< Updated upstream
        let endpoint = targetNetwork.esploraEndpoint
        let timeout = Self.esploraTimeoutSeconds

        try await Task.detached(priority: .userInitiated) {
            let client = EsploraClient(url: endpoint, proxy: nil, timeout: timeout)
=======
        let endpoint = selectedNetwork.esploraEndpoint

        try await Task.detached(priority: .userInitiated) {
            let client = EsploraClient(url: endpoint, proxy: nil, timeout: 15)
>>>>>>> Stashed changes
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

    // MARK: - Private BDK Helpers

    #if canImport(BitcoinDevKit)
    nonisolated private static func bdkNetwork(for rail: BitcoinNetworkRail) -> (BitcoinDevKit.Network, BitcoinDevKit.NetworkKind) {
        switch rail {
        case .mainnet: return (.bitcoin, .main)
        case .testnet: return (.testnet4, .test)
        case .signet: return (.signet, .test)
        }
    }

<<<<<<< Updated upstream
    private func updateBalance(from wallet: BitcoinDevKit.Wallet) {
        let bal = wallet.balance()
        balance = BitcoinBalanceSummary(
            confirmedSats: bal.confirmed.toSat(),
            unconfirmedSats: (bal.trustedPending.toSat() + bal.untrustedPending.toSat())
        )
    }

=======
>>>>>>> Stashed changes
    private func persistAndActivateWallet(
        mnemonic: Mnemonic,
        mnemonicPhrase: String,
        wordCount: Int,
        passphrase: String,
        scriptStandard: BitcoinScriptStandard,
        isolationMode: SaltSeedIsolationMode,
        entropyReceipt: EntropyForgeReceipt,
        backupVerified: Bool,
        network: BitcoinNetworkRail
    ) async throws {
        cleanupStoredVaultFiles(for: network)

        let (_, netKind) = Self.bdkNetwork(for: network)
        let secretKey = DescriptorSecretKey(
            networkKind: netKind,
            mnemonic: mnemonic,
            password: passphrase.isEmpty ? nil : passphrase
        )
        let ext: Descriptor
        let int: Descriptor
        switch scriptStandard {
        case .bip84NativeSegWit:
            ext = Descriptor.newBip84(secretKey: secretKey, keychainKind: .external, networkKind: netKind)
            int = Descriptor.newBip84(secretKey: secretKey, keychainKind: .internal, networkKind: netKind)
        case .bip86Taproot:
            ext = Descriptor.newBip86(secretKey: secretKey, keychainKind: .external, networkKind: netKind)
            int = Descriptor.newBip86(secretKey: secretKey, keychainKind: .internal, networkKind: netKind)
        }

        let layout = SaltMultiChainDerivationLayout.layout(
            isolationMode: isolationMode,
            bitcoinAccountPath: scriptStandard.derivationPath(for: network)
        )

        let material = SealedBitcoinDescriptorMaterial(
            externalDescriptor: ext.toStringWithSecret(),
            internalDescriptor: int.toStringWithSecret(),
            createdAt: Date(),
            scriptStandard: scriptStandard,
            wordCount: wordCount,
            hasPassphrase: !passphrase.isEmpty,
            isolationMode: isolationMode,
            derivationLayout: layout,
            entropyReceipt: entropyReceipt,
            backupVerified: backupVerified,
            mnemonicWords: mnemonicPhrase
        )

        let url = storageURL(for: network)
        let sealed = try await HybridPQVault.shared.sealCodable(material, context: Self.vaultContext)
        try sealed.write(to: url, options: [.atomic, .completeFileProtection])

        try loadWalletFromSealedMaterial(material, network: network)
    }

    private func loadWalletFromSealedMaterial(
        _ sealed: SealedBitcoinDescriptorMaterial,
        network: BitcoinNetworkRail
    ) throws {
        let (bdkNet, netKind) = Self.bdkNetwork(for: network)
        let extDescriptor = try Descriptor(descriptor: sealed.externalDescriptor, networkKind: netKind)
        let intDescriptor = try Descriptor(descriptor: sealed.internalDescriptor, networkKind: netKind)
        let dbPath = sqliteURL(for: network).path
        let persister = try Persister.newSqlite(path: dbPath)

        let loaded: BitcoinDevKit.Wallet
        if let existing = try? BitcoinDevKit.Wallet.load(
            descriptor: extDescriptor,
            changeDescriptor: intDescriptor,
            persister: persister
        ) {
            loaded = existing
        } else {
            loaded = try BitcoinDevKit.Wallet(
                descriptor: extDescriptor,
                changeDescriptor: intDescriptor,
                network: bdkNet,
                persister: persister
            )
            _ = try? loaded.persist(persister: persister)
        }

        bdkWallet = loaded
        bdkPersister = persister
<<<<<<< Updated upstream
        loadedWalletNetwork = network
=======
>>>>>>> Stashed changes
        hasSovereignWallet = true
        selectedScriptStandard = sealed.scriptStandard ?? .bip86Taproot
        selectedIsolationMode = sealed.isolationMode ?? .unifiedMultiChain
        activeWordCount = sealed.wordCount ?? 12
        hasOptionalPassphrase = sealed.hasPassphrase ?? false
        isBackupVerified = sealed.backupVerified ?? false
        lastEntropyReceipt = sealed.entropyReceipt
        activeDerivationLayout = sealed.derivationLayout ?? SaltMultiChainDerivationLayout.layout(
            isolationMode: selectedIsolationMode,
            bitcoinAccountPath: selectedScriptStandard.derivationPath(for: network)
        )

        if selectedIsolationMode == .unifiedMultiChain {
            EthereumWalletService.shared.unifiedDerivationPath = activeDerivationLayout?.evmAccountPath
        } else {
            EthereumWalletService.shared.unifiedDerivationPath = nil
        }

        let info = loaded.nextUnusedAddress(keychain: .external)
        _ = try? loaded.persist(persister: persister)
        currentReceiveAddress = info.address.description

<<<<<<< Updated upstream
        updateBalance(from: loaded)
=======
        let bal = loaded.balance()
        balance = BitcoinBalanceSummary(
            confirmedSats: bal.confirmed.toSat(),
            unconfirmedSats: (bal.trustedPending.toSat() + bal.untrustedPending.toSat())
        )
>>>>>>> Stashed changes
        refreshTransactionHistory(from: loaded)
    }

    private func cleanupStoredVaultFiles(for network: BitcoinNetworkRail) {
        let fm = FileManager.default
        let sealedURL = storageURL(for: network)
        let dbURL = sqliteURL(for: network)
        try? fm.removeItem(at: sealedURL)
        try? fm.removeItem(at: dbURL)
        try? fm.removeItem(at: URL(fileURLWithPath: dbURL.path + "-wal"))
        try? fm.removeItem(at: URL(fileURLWithPath: dbURL.path + "-shm"))
    }

    private func updateFeePresets(from estimates: [UInt16: Double]?) {
        guard let estimates, !estimates.isEmpty else {
            feePresets = BitcoinFeeSelection.presets
            return
        }
        let eco = Float(max(1.0, estimates[6] ?? estimates[12] ?? 2.0))
        let std = Float(max(Double(eco), estimates[2] ?? estimates[3] ?? 8.0))
        let pri = Float(max(Double(std), estimates[1] ?? 18.0))
        feePresets = [
            BitcoinFeeSelection(id: "eco", label: "Economy (~1 hr)", satPerVByte: eco, estimatedTarget: "6 blocks"),
            BitcoinFeeSelection(id: "std", label: "Standard (~20 min)", satPerVByte: std, estimatedTarget: "2 blocks"),
            BitcoinFeeSelection(id: "pri", label: "Priority (~Next Block)", satPerVByte: pri, estimatedTarget: "1 block")
        ]
        if let updated = feePresets.first(where: { $0.id == selectedFeePreset.id }) {
            selectedFeePreset = updated
        }
    }

    private func refreshTransactionHistory(from wallet: BitcoinDevKit.Wallet) {
        let canonical = wallet.transactions()
        let mapped: [BitcoinTransactionSummary] = canonical.map { item in
            let sr = wallet.sentAndReceived(tx: item.transaction)
            let sent = sr.sent.toSat()
            let recv = sr.received.toSat()
            let net = Int64(recv) - Int64(sent)

            let confirmed: Bool
            let height: UInt32?
            let ts: Date?
            switch item.chainPosition {
            case let .confirmed(confirmationBlockTime, _):
                confirmed = true
                height = confirmationBlockTime.blockId.height
                ts = Date(timeIntervalSince1970: TimeInterval(confirmationBlockTime.confirmationTime))
            case let .unconfirmed(timestamp):
                confirmed = false
                height = nil
                ts = timestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            }

            return BitcoinTransactionSummary(
                id: item.transaction.computeTxid().description,
                sentSats: sent,
                receivedSats: recv,
                netSats: net,
                isConfirmed: confirmed,
                confirmationHeight: height,
                timestamp: ts
            )
        }
        transactions = mapped.sorted { ($0.timestamp ?? .distantFuture) > ($1.timestamp ?? .distantFuture) }
    }
    #endif
}
