//
//  WatchlistNormalizationTests.swift
//  SaltTests
//

import Foundation
import Testing
@testable import Salt

@Suite("Unified Stock + Crypto Watchlist Normalization")
struct WatchlistNormalizationTests {
    @Test("Normalized % series align crypto 24/7 timestamps with stock carry-forward closes")
    func normalizedReturnWithEquityCarryForward() throws {
        let btc = MarketAssetSeries(
            symbol: "BTC",
            name: "Bitcoin",
            exchange: "Crypto Spot",
            assetClass: .crypto,
            currentPrice: 110_000,
            changePercent: 10,
            candles: [
                MarketCandle(timestamp: 1_000, open: 100_000, high: 100_000, low: 100_000, close: 100_000, isMarketClosed: false),
                MarketCandle(timestamp: 25_000, open: 105_000, high: 105_000, low: 105_000, close: 105_000, isMarketClosed: false),
                MarketCandle(timestamp: 50_000, open: 110_000, high: 110_000, low: 110_000, close: 110_000, isMarketClosed: false)
            ]
        )

        // Stock stops trading after t=1_000 (e.g. weekend carry-forward), resuming later
        let aapl = MarketAssetSeries(
            symbol: "AAPL",
            name: "Apple Inc.",
            exchange: "NASDAQ",
            assetClass: .stock,
            currentPrice: 210,
            changePercent: 5,
            candles: [
                MarketCandle(timestamp: 1_000, open: 200, high: 200, low: 200, close: 200, isMarketClosed: false),
                MarketCandle(timestamp: 50_000, open: 210, high: 210, low: 210, close: 210, isMarketClosed: false)
            ]
        )

        let points = WatchlistNormalizationEngine.normalizeSeries([btc, aapl])
        let btcPoints = points.filter { $0.symbol == "BTC" }
        let aaplPoints = points.filter { $0.symbol == "AAPL" }

        #expect(btcPoints.count == 3)
        #expect(aaplPoints.count == 3)

        #expect(abs(btcPoints[0].percentReturn - 0.0) < 0.001)
        #expect(abs(btcPoints[1].percentReturn - 5.0) < 0.001)
        #expect(abs(btcPoints[2].percentReturn - 10.0) < 0.001)

        // At t=25_000 (outside market close window), AAPL carries forward 0% without dropping to zero
        #expect(abs(aaplPoints[0].percentReturn - 0.0) < 0.001)
        #expect(abs(aaplPoints[1].percentReturn - 0.0) < 0.001)
        #expect(aaplPoints[1].isMarketClosedCarryForward == true)
        #expect(abs(aaplPoints[2].percentReturn - 5.0) < 0.001)
    }
}
