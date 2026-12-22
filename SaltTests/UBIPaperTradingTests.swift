//
//  UBIPaperTradingTests.swift
//  SaltTests
//

import Foundation
import Testing
@testable import Salt

@Suite("Simple Mode UBI Paper Trading & Diversification")
struct UBIPaperTradingTests {
    @Test("UBI paper service grants Cycle #1 $1,000, supports recurring cycles, and updates cost basis")
    @MainActor
    func ubiCyclesAndOrders() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("salt-ubi-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let service = UBIPaperTradingService(storageURL: tempURL)
        #expect(service.cycleNumber == 1)
        #expect(abs(service.availableCashUSD - 1_000.0) < 0.001)

        try service.executeOrder(
            symbol: "SGOV",
            name: "iShares 0-3 Month Treasury Bond ETF",
            category: .bondAndTreasury,
            side: .buy,
            usdAmount: 300.0,
            unitPrice: 100.0
        )
        #expect(abs(service.availableCashUSD - 700.0) < 0.001)
        #expect(service.positions.count == 1)
        #expect(abs(service.positions[0].quantity - 3.0) < 0.0001)

        service.claimNextUBICycle()
        #expect(service.cycleNumber == 2)
        #expect(abs(service.availableCashUSD - 1_700.0) < 0.001)

        #expect(throws: UBIPaperTradingError.self) {
            try service.executeOrder(
                symbol: "BTC",
                name: "Bitcoin",
                category: .digitalAsset,
                side: .buy,
                usdAmount: 5_000.0,
                unitPrice: 96_000.0
            )
        }
    }

    @Test("Diversification scoring rewards balanced Bonds + ETF + Crypto over single-asset concentration")
    @MainActor
    func diversificationScoring() {
        let prices = ["SGOV": 100.0, "VTI": 300.0, "BTC": 100_000.0]

        let balanced = UBIPaperTradingService.computeDiversification(
            availableCashUSD: 250.0,
            positions: [
                PaperPosition(symbol: "SGOV", name: "Treasury ETF", category: .bondAndTreasury, quantity: 2.5, averageCostUSD: 100.0),
                PaperPosition(symbol: "VTI", name: "Total Market ETF", category: .broadETF, quantity: 1.0, averageCostUSD: 300.0),
                PaperPosition(symbol: "BTC", name: "Bitcoin", category: .digitalAsset, quantity: 0.002, averageCostUSD: 100_000.0)
            ],
            pricesBySymbol: prices
        )

        let concentrated = UBIPaperTradingService.computeDiversification(
            availableCashUSD: 0.0,
            positions: [
                PaperPosition(symbol: "BTC", name: "Bitcoin", category: .digitalAsset, quantity: 0.01, averageCostUSD: 100_000.0)
            ],
            pricesBySymbol: prices
        )

        #expect(balanced.score > concentrated.score)
        #expect(balanced.isWellDiversified == true)
        #expect(concentrated.isWellDiversified == false)
    }
}
