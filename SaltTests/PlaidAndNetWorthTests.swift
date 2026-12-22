//
//  PlaidAndNetWorthTests.swift
//  SaltTests
//

import Foundation
import Testing
@testable import Salt

@Suite("Plaid Traditional Finance & Abstracted Net Worth")
struct PlaidAndNetWorthTests {
    @Test("PortfolioBalanceAggregator combines Crypto, Unified Stablecoins, and Plaid TradFi into Abstracted Net Worth")
    @MainActor
    func abstractedNetWorthAggregation() {
        let eth = Token(
            id: "eth",
            name: "Ethereum",
            symbol: "ETH",
            quantity: "1000000000000000000", // 1 ETH = $3,000
            price: Price(value: 3_000.0, relative_change: 1.5),
            iconURL: nil
        )
        let unified = UnifiedStablecoinBalanceDTO(
            asset: "USDC",
            network: "mainnet",
            unifiedTotal: "500.00",
            gasSponsorshipAvailable: true,
            breakdowns: [],
            provider: "circle-gateway-live"
        )

        let summary = PortfolioBalanceAggregator.summarize(
            tokens: [eth],
            unifiedBalance: unified,
            bitcoinSats: 100_000, // $100 @ $100k
            cashuSats: 0,
            btcPriceUSD: 100_000.0,
            environment: .mainnet,
            plaidCashUSD: 2_450.0,
            plaidInvestmentsUSD: 6_350.0
        )

        #expect(abs(summary.plaidCashUSD - 2_450.0) < 0.001)
        #expect(abs(summary.plaidInvestmentsUSD - 6_350.0) < 0.001)
        #expect(abs(summary.tradFiTotalUSD - 8_800.0) < 0.001)
        #expect(abs(summary.liquidCashAndStablecoinsUSD - 2_950.0) < 0.001)
        #expect(abs(summary.overallNetWorthUSD - 12_400.0) < 0.001)
    }

    @Test("PlaidPortfolioService connects Sandbox Preview institutions and cleans up on disconnect")
    @MainActor
    func sandboxInstitutionLifecycle() async {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("salt-plaid-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let service = PlaidPortfolioService(storageURL: tempURL)
        #expect(service.totalTradFiUSD == 0)

        service.connectSandboxPreview(.bankAndBrokerage)
        #expect(service.institutions.count == 1)
        #expect(service.accounts.count == 3)
        #expect(service.holdings.count == 3)
        #expect(abs(service.totalCashUSD - 7_250.0) < 0.001)
        #expect(abs(service.totalInvestmentsUSD - 6_350.0) < 0.001)

        let id = service.institutions[0].id
        await service.disconnectInstitution(id: id)
        #expect(service.institutions.isEmpty)
        #expect(service.totalTradFiUSD == 0)
    }
}
