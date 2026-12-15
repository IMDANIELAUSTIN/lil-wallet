//
//  UnifiedStablecoinService.swift
//  Salt
//
//  Chain-abstracted Unified USDC / EURC balance and gas-sponsored action executor powered by
//  Cloudflare's @circle-fin/app-kit + Bridge Kit relay with UUID idempotency guarantees.
//

import Foundation
import Observation

enum StablecoinRailAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case send = "Send"
    case receive = "Receive"
    case bridge = "Bridge"
    case swap = "Swap"
    case earn = "Earn"
    case borrow = "Borrow"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .send: return "arrow.up.right"
        case .receive: return "arrow.down.left"
        case .bridge: return "arrow.left.arrow.right"
        case .swap: return "arrow.triangle.2.circlepath"
        case .earn: return "chart.line.uptrend.xyaxis"
        case .borrow: return "building.columns"
        }
    }
}

struct StablecoinChainBreakdownDTO: Codable, Identifiable, Equatable, Sendable {
    var id: String { chain }
    let chain: String
    let amount: String
    let isTestnet: Bool
}

struct UnifiedStablecoinBalanceDTO: Codable, Equatable, Sendable {
    let asset: String
    let network: String
    let unifiedTotal: String
    let gasSponsorshipAvailable: Bool
    let breakdowns: [StablecoinChainBreakdownDTO]
    let provider: String

    var unifiedTotalDouble: Double {
        PortfolioBalanceAggregator.parseUSDString(unifiedTotal)
    }

    static func emptyStandby(for environment: SaltNetworkEnvironment, asset: String = "USDC") -> UnifiedStablecoinBalanceDTO {
        let isTestnet = (environment == .testnet)
        let breakdowns: [StablecoinChainBreakdownDTO] = isTestnet
            ? [
                StablecoinChainBreakdownDTO(chain: "Arc Testnet", amount: "0.00", isTestnet: true),
                StablecoinChainBreakdownDTO(chain: "Ethereum Sepolia", amount: "0.00", isTestnet: true),
                StablecoinChainBreakdownDTO(chain: "Base Sepolia", amount: "0.00", isTestnet: true)
            ]
            : [
                StablecoinChainBreakdownDTO(chain: "Arc Mainnet", amount: "0.00", isTestnet: false),
                StablecoinChainBreakdownDTO(chain: "Ethereum", amount: "0.00", isTestnet: false),
                StablecoinChainBreakdownDTO(chain: "Base", amount: "0.00", isTestnet: false),
                StablecoinChainBreakdownDTO(chain: "Arbitrum", amount: "0.00", isTestnet: false)
            ]
        return UnifiedStablecoinBalanceDTO(
            asset: asset,
            network: isTestnet ? "testnet" : "mainnet",
            unifiedTotal: "0.00",
            gasSponsorshipAvailable: true,
            breakdowns: breakdowns,
            provider: "circle-gateway-relay-standby"
        )
    }
}

struct StablecoinOperationResponseDTO: Codable, Sendable {
    let txId: String?
    let idempotencyKey: String?
    let status: String?
    let rail: String?
    let gasSponsored: Bool?
    let idempotencyReplayed: Bool?
    let message: String?
}

@MainActor
@Observable
final class UnifiedStablecoinService {
    static let shared = UnifiedStablecoinService()

    var unifiedBalance = UnifiedStablecoinBalanceDTO.emptyStandby(for: .testnet)
    var isLoading = false
    var lastStatusMessage: String?
    var lastUpdatedAddress: String?

    private init() {}

    func resetForEnvironment(_ environment: SaltNetworkEnvironment) {
        unifiedBalance = .emptyStandby(for: environment)
        lastUpdatedAddress = nil
    }

    func refreshUnifiedBalance(address: String, environment: SaltNetworkEnvironment) async {
        let cleanAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanAddress.lowercased().hasPrefix("0x"), cleanAddress.count == 42 else {
            resetForEnvironment(environment)
            return
        }

        let targetNetwork = (environment == .mainnet) ? "mainnet" : "testnet"
        if unifiedBalance.network != targetNetwork ||
            lastUpdatedAddress?.caseInsensitiveCompare(cleanAddress) != .orderedSame {
            unifiedBalance = .emptyStandby(for: environment)
        }
        lastUpdatedAddress = cleanAddress

        isLoading = true
        defer { isLoading = false }

        let path = "/v1/stablecoins/unified-balance?address=\(cleanAddress)&network=\(targetNetwork)"
        if let dto = try? await SaltBackendClient.shared.fetchGET(
            path: path,
            responseType: UnifiedStablecoinBalanceDTO.self
        ) {
            unifiedBalance = dto
        }
    }

    /// Executes Receive / Send / Bridge / Swap / Earn / Borrow against Circle App Kit via Worker relay,
    /// persisting an immutable UUID `idempotencyKey` locally so retries never double-charge or double-sponsor gas.
    func submitOperation(
        action: StablecoinRailAction,
        asset: String = "USDC",
        amount: String,
        sourceChain: String,
        destinationChain: String?,
        sourceAddress: String,
        destinationAddress: String?,
        gasSponsored: Bool = true,
        environment: SaltNetworkEnvironment
    ) async -> PendingOperationIntent {
        var signature: String?
        if EthereumWalletService.shared.custodyKind(for: sourceAddress) == .sovereign {
            let eip712Payload = GatewayEIP712BurnIntentPayload(
                chainId: environment == .mainnet ? 1 : 5042002,
                assetSymbol: asset,
                amountDecimal: amount,
                sourceChain: sourceChain,
                destinationChain: destinationChain ?? sourceChain,
                destinationAddress: destinationAddress ?? sourceAddress,
                nonceHex: UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                maxFeeUsdc: gasSponsored ? "0.00" : "0.25"
            )
            signature = try? await EthereumWalletService.shared.signGatewayEIP712Intent(
                eip712Payload,
                activeAddress: sourceAddress
            )
        }

        let payloadDict: [String: Any] = [
            "action": action.rawValue.lowercased(),
            "network": environment == .mainnet ? "mainnet" : "testnet",
            "sourceAddress": sourceAddress,
            "destinationAddress": destinationAddress ?? sourceAddress,
            "amount": amount,
            "asset": asset,
            "sourceChain": sourceChain,
            "destinationChain": destinationChain ?? sourceChain,
            "eip712Signature": signature ?? "",
            "gasSponsored": gasSponsored
        ]
        let bodyData = (try? JSONSerialization.data(withJSONObject: payloadDict, options: [.sortedKeys])) ?? Data()

        let intent = await IdempotentOutboxStore.shared.createIntent(
            endpoint: "/v1/stablecoins/operate",
            body: bodyData,
            rail: "circle_arc",
            summaryTitle: "\(action.rawValue) \(amount) \(asset)"
        )

        await dispatchExistingIntent(intent)
        return intent
    }

    /// Safely retries a timed-out request reusing the EXACT same `idempotencyKey` UUID.
    func dispatchExistingIntent(_ intent: PendingOperationIntent) async {
        do {
            let response = try await SaltBackendClient.shared.executeIdempotentIntent(
                intent,
                responseType: StablecoinOperationResponseDTO.self
            )
            let mappedState = PendingOperationIntent.State(rawValue: response.status ?? "initiated") ?? .initiated
            await IdempotentOutboxStore.shared.updateIntent(
                idempotencyKey: intent.idempotencyKey,
                state: mappedState,
                serverTxID: response.txId
            )
            lastStatusMessage = response.idempotencyReplayed == true
                ? "Replayed original intent safely (key \(intent.idempotencyKey.uuidString.prefix(8)))."
                : (response.message ?? "Operation submitted via Circle relay.")
        } catch {
            lastStatusMessage = "Connection interrupted — queued safely with UUID \(intent.idempotencyKey.uuidString.prefix(8)) for idempotent retry."
        }
        await RealtimeStatusCoordinator.shared.refreshOutbox()
    }
}
