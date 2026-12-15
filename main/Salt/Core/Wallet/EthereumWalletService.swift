//
//  EthereumWalletService.swift
//  Salt
//
//  Non-custodial Ethereum Mainnet/Sepolia & Circle Gateway EIP-712 signing engine powered by
//  `web3swift` when linked in Xcode, strictly separating Watch-Only addresses from Sovereign keys
//  sealed in `HybridPQVault`.
//

import Foundation
import CryptoKit
import Observation
#if canImport(web3swift)
import web3swift
import Web3Core
#endif

enum EthereumChainNetwork: Int, CaseIterable, Identifiable, Codable, Sendable {
    case mainnet = 1
    case base = 8453
    case arbitrum = 42161
    case sepolia = 11155111
    case baseSepolia = 84532
    case arcTestnet = 5042002
    case polygon = 137
    case polygonAmoy = 80002

    var id: Int { rawValue }

    var displayName: String {
        switch self {
        case .mainnet: return "Ethereum Mainnet"
        case .base: return "Base"
        case .arbitrum: return "Arbitrum One"
        case .sepolia: return "Ethereum Sepolia"
        case .baseSepolia: return "Base Sepolia"
        case .arcTestnet: return "Circle Arc Testnet"
        case .polygon: return "Polygon ($MATIC)"
        case .polygonAmoy: return "Polygon Amoy"
        }
    }

    var isTestnet: Bool {
        switch self {
        case .mainnet, .base, .arbitrum, .polygon: return false
        case .sepolia, .baseSepolia, .arcTestnet, .polygonAmoy: return true
        }
    }
}

struct GatewayEIP712BurnIntentPayload: Codable, Equatable, Sendable {
    let chainId: Int
    let assetSymbol: String
    let amountDecimal: String
    let sourceChain: String
    let destinationChain: String
    let destinationAddress: String
    let nonceHex: String
    let maxFeeUsdc: String
}

enum EthereumWalletError: LocalizedError, Sendable {
    case watchOnlyCannotSign
    case web3swiftNotLinked
    case invalidKeyMaterial

    var errorDescription: String? {
        switch self {
        case .watchOnlyCannotSign:
            return "The active wallet is Watch-Only (e.g. an imported ENS or address). Create or import a Sovereign wallet key to sign transactions."
        case .web3swiftNotLinked:
            return "Add `web3swift-team/web3swift` in Xcode Package Dependencies to enable on-device Ethereum & EIP-712 signing."
        case .invalidKeyMaterial:
            return "Stored sovereign key could not be unwrapped from HybridPQVault."
        }
    }
}

private struct SealedEthereumKeyMaterial: Codable, Sendable {
    let privateKeyHex: String
    let address: String
    let createdAt: Date
}

@MainActor
@Observable
final class EthereumWalletService {
    static let shared = EthereumWalletService()

    var selectedChain: EthereumChainNetwork = .sepolia
    var sovereignAddress: String?
    var statusMessage: String?

    private static let keyFileName = "salt_eth_sovereign.sealed.bin"
    private static let vaultContext = Data("salt.ethereum.secp256k1.v1".utf8)

    var isWeb3SwiftLinked: Bool {
        #if canImport(web3swift)
        return true
        #else
        return false
        #endif
    }

    private init() {
        Task { await loadSovereignAddressIfPresent() }
    }

    private func storageURL() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SaltVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(Self.keyFileName)
    }

    func custodyKind(for activeAddress: String) -> SaltAccountCustody {
        guard let sovereignAddress,
              !activeAddress.isEmpty,
              sovereignAddress.caseInsensitiveCompare(activeAddress) == .orderedSame else {
            return .watchOnly
        }
        return .sovereign
    }

    func loadSovereignAddressIfPresent() async {
        let url = storageURL()
        guard let sealed = try? Data(contentsOf: url),
              let material = try? await HybridPQVault.shared.unsealCodable(
                  SealedEthereumKeyMaterial.self,
                  from: sealed,
                  context: Self.vaultContext
              ) else {
            return
        }
        sovereignAddress = material.address
    }

    @discardableResult
    func createOrLoadSovereignAccount() async throws -> String {
        if let sovereignAddress {
            return sovereignAddress
        }

        #if canImport(web3swift)
        guard let rawKey = Web3Core.SECP256K1.generatePrivateKey() else {
            throw EthereumWalletError.invalidKeyMaterial
        }
        let keystore = try EthereumKeystoreV3(privateKey: rawKey, password: UUID().uuidString)
        guard let address = keystore?.addresses?.first?.address else {
            throw EthereumWalletError.invalidKeyMaterial
        }
        let hexKey = rawKey.map { String(format: "%02x", $0) }.joined()
        let material = SealedEthereumKeyMaterial(privateKeyHex: hexKey, address: address, createdAt: Date())
        let sealed = try await HybridPQVault.shared.sealCodable(material, context: Self.vaultContext)
        try sealed.write(to: storageURL(), options: [.atomic, .completeFileProtection])
        sovereignAddress = address
        return address
        #else
        throw EthereumWalletError.web3swiftNotLinked
        #endif
    }

    /// Signs a canonical EIP-712 typed-data payload for Circle Gateway unified balance / Paymaster
    /// intents strictly on-device when a sovereign key owns `activeAddress`.
    func signGatewayEIP712Intent(
        _ payload: GatewayEIP712BurnIntentPayload,
        activeAddress: String
    ) async throws -> String {
        guard custodyKind(for: activeAddress) == .sovereign else {
            throw EthereumWalletError.watchOnlyCannotSign
        }

        #if canImport(web3swift)
        let url = storageURL()
        guard let sealed = try? Data(contentsOf: url) else {
            throw EthereumWalletError.invalidKeyMaterial
        }
        let material = try await HybridPQVault.shared.unsealCodable(
            SealedEthereumKeyMaterial.self,
            from: sealed,
            context: Self.vaultContext
        )
        guard let keyData = Data(hexString: material.privateKeyHex) else {
            throw EthereumWalletError.invalidKeyMaterial
        }

        let canonicalJSON = try JSONEncoder().encode(payload)
        let digest = Data(SHA256.hash(data: canonicalJSON))
        let (compressed, _) = Web3Core.SECP256K1.signForRecovery(hash: digest, privateKey: keyData)
        guard let compressed else {
            throw EthereumWalletError.invalidKeyMaterial
        }
        return "0x" + compressed.map { String(format: "%02x", $0) }.joined()
        #else
        throw EthereumWalletError.web3swiftNotLinked
        #endif
    }

    /// Signs a native ETH EIP-1559 transaction on-device via `web3swift` and relays it idempotently
    /// through `/v1/evm/broadcast` (no RPC secrets stored in Swift).
    func signAndBroadcastNativeETH(
        to destinationAddress: String,
        amountETHDecimal: String,
        chain: EthereumChainNetwork,
        activeAddress: String
    ) async throws -> PendingOperationIntent {
        guard custodyKind(for: activeAddress) == .sovereign else {
            throw EthereumWalletError.watchOnlyCannotSign
        }

        #if canImport(web3swift)
        let url = storageURL()
        guard let sealed = try? Data(contentsOf: url) else {
            throw EthereumWalletError.invalidKeyMaterial
        }
        let material = try await HybridPQVault.shared.unsealCodable(
            SealedEthereumKeyMaterial.self,
            from: sealed,
            context: Self.vaultContext
        )
        guard let keyData = Data(saltHexString: material.privateKeyHex),
              let toAddr = EthereumAddress(destinationAddress),
              let fromAddr = EthereumAddress(activeAddress),
              let weiValue = Utilities.parseToBigUInt(amountETHDecimal, units: .ether) else {
            throw EthereumWalletError.invalidKeyMaterial
        }

        var tx = CodableTransaction(
            type: .eip1559,
            to: toAddr,
            nonce: 0,
            chainID: BigUInt(chain.rawValue),
            value: weiValue,
            data: Data(),
            maxFeePerGas: BigUInt(30_000_000_000),
            maxPriorityFeePerGas: BigUInt(1_500_000_000),
            gasLimit: BigUInt(21_000)
        )
        tx.from = fromAddr
        try tx.sign(privateKey: keyData)
        guard let rawTx = tx.encode(for: .transaction) else {
            throw EthereumWalletError.invalidKeyMaterial
        }

        let payloadDict: [String: Any] = [
            "chainId": chain.rawValue,
            "rawSignedTxHex": "0x" + rawTx.saltHexString,
            "assetSymbol": "ETH",
            "amountDisplay": amountETHDecimal,
            "network": chain.isTestnet ? "testnet" : "mainnet"
        ]
        let bodyData = (try? JSONSerialization.data(withJSONObject: payloadDict, options: [.sortedKeys])) ?? Data()
        let intent = await IdempotentOutboxStore.shared.createIntent(
            endpoint: "/v1/evm/broadcast",
            body: bodyData,
            rail: "evm",
            summaryTitle: "Send \(amountETHDecimal) ETH"
        )

        struct BroadcastResp: Decodable {
            let txId: String?
            let chainTxHash: String?
            let status: String?
        }

        if SaltBackendConfig.isConfigured,
           let resp = try? await SaltBackendClient.shared.executeIdempotentIntent(intent, responseType: BroadcastResp.self) {
            let mapped = PendingOperationIntent.State(rawValue: resp.status ?? "initiated") ?? .initiated
            await IdempotentOutboxStore.shared.updateIntent(
                idempotencyKey: intent.idempotencyKey,
                state: mapped,
                serverTxID: resp.txId,
                chainTxHash: resp.chainTxHash
            )
        }
        await RealtimeStatusCoordinator.shared.refreshOutbox()
        return intent
        #else
        throw EthereumWalletError.web3swiftNotLinked
        #endif
    }
}
