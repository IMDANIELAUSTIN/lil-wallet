//
//  PortfolioBalanceAggregatorTests.swift
//  SaltTests
//

import Foundation
import Testing
@testable import Salt

@Suite("Unified Multi-Rail Net Worth & Stablecoin Aggregation")
struct PortfolioBalanceAggregatorTests {
    @Test("Live Circle Gateway balance prevents single-chain USDC double counting and sums multi-rail net worth")
    @MainActor
    func liveGatewayDeduplicationAndMultiRailNetWorth() {
        let ethToken = Token(
            id: "eth",
            name: "Ethereum",
            symbol: "ETH",
            quantity: "1000000000000000000", // 1 ETH
            price: Price(value: 2650.0, relative_change: 2.0),
            iconURL: nil
        )
        let localUSDCToken = Token(
            id: "usdc",
            name: "USD Coin",
            symbol: "USDC",
            quantity: "200000000000000000000", // 200 USDC on single chain
            price: Price(value: 1.0, relative_change: 0.0),
            iconURL: nil
        )

        let liveUnified = UnifiedStablecoinBalanceDTO(
            asset: "USDC",
            network: "mainnet",
            unifiedTotal: "500.00",
            gasSponsorshipAvailable: true,
            breakdowns: [
                StablecoinChainBreakdownDTO(chain: "Ethereum", amount: "200.00", isTestnet: false),
                StablecoinChainBreakdownDTO(chain: "Base", amount: "300.00", isTestnet: false)
            ],
            provider: "circle-gateway-live"
        )

        let summary = PortfolioBalanceAggregator.summarize(
            tokens: [ethToken, localUSDCToken],
            unifiedBalance: liveUnified,
            bitcoinSats: 100_000, // 0.001 BTC @ $100k = $100
            cashuSats: 50_000,   // 0.0005 BTC @ $100k = $50
            btcPriceUSD: 100_000.0,
            environment: .mainnet
        )

        #expect(summary.isUnifiedGatewayLive == true)
        #expect(abs(summary.unifiedStablecoinUSD - 500.0) < 0.001)
        #expect(abs(summary.nonStablecoinPortfolioUSD - 2650.0) < 0.001)
        #expect(abs(summary.bitcoinUSD - 100.0) < 0.001)
        #expect(abs(summary.cashuUSD - 50.0) < 0.001)
        #expect(abs(summary.volatileAssetsUSD - 2800.0) < 0.001)
        #expect(abs(summary.overallNetWorthUSD - 3300.0) < 0.001)
        #expect(abs((summary.unifiedStablecoinUSD + summary.volatileAssetsUSD) - summary.overallNetWorthUSD) < 0.001)
    }

    @Test("Standby backend falls back to local USDC token without dropping balance")
    @MainActor
    func standbyBackendUsesLocalUSDCFallback() {
        let ethToken = Token(
            id: "eth",
            name: "Ethereum",
            symbol: "ETH",
            quantity: "1450000000000000000", // 1.45 ETH @ $2650 = $3842.50
            price: Price(value: 2650.0, relative_change: 2.0),
            iconURL: nil
        )
        let demoUSDC = Token(
            id: "usdc",
            name: "USD Coin",
            symbol: "USDC",
            quantity: "1250000000000000000000", // $1250 USDC
            price: Price(value: 1.0, relative_change: 0.0),
            iconURL: nil
        )

        let standby = UnifiedStablecoinBalanceDTO.emptyStandby(for: .testnet)
        let summary = PortfolioBalanceAggregator.summarize(
            tokens: [ethToken, demoUSDC],
            unifiedBalance: standby,
            bitcoinSats: 0,
            cashuSats: 0,
            btcPriceUSD: nil,
            environment: .testnet
        )

        #expect(summary.isUnifiedGatewayLive == false)
        #expect(abs(summary.unifiedStablecoinUSD - 1250.0) < 0.001)
        #expect(abs(summary.volatileAssetsUSD - 3842.5) < 0.001)
        #expect(abs(summary.overallNetWorthUSD - 5092.5) < 0.001)

        let ethBreakdown = summary.effectiveChainBreakdowns.first { $0.chain == "Ethereum Sepolia" }
        #expect(ethBreakdown?.amount == "1250.00")
    }

    @Test("USD string parser handles comma grouping, currency symbols, and invalid inputs safely")
    func parseUSDStringEdgeCases() {
        #expect(abs(PortfolioBalanceAggregator.parseUSDString("1,250.75") - 1250.75) < 0.0001)
        #expect(abs(PortfolioBalanceAggregator.parseUSDString(" $42.50 ") - 42.5) < 0.0001)
        #expect(PortfolioBalanceAggregator.parseUSDString("") == 0)
        #expect(PortfolioBalanceAggregator.parseUSDString("-10.00") == 0)
        #expect(PortfolioBalanceAggregator.parseUSDString("not-a-number") == 0)
    }

    @Test("Empty wallet state yields zero net worth and zero stablecoin total")
    @MainActor
    func emptyWalletState() {
        let summary = PortfolioBalanceAggregator.summarize(
            tokens: [],
            unifiedBalance: .emptyStandby(for: .testnet),
            bitcoinSats: 0,
            cashuSats: 0,
            btcPriceUSD: nil,
            environment: .testnet
        )

        #expect(summary.overallNetWorthUSD == 0)
        #expect(summary.unifiedStablecoinUSD == 0)
        #expect(summary.volatileAssetsUSD == 0)
    }
}
