//
//  MarketDataService.swift
//  Salt
//
//  Unified Stock Exchange (NASDAQ / NYSE) and Crypto Market data coordinator backed by
//  Salt's zero-secret Cloudflare Worker KV cache (`/v1/markets/series`), plus normalized
//  percentage-return & market-hours carry-forward math for Swift Charts comparison.
//

import Foundation
import Observation

enum MarketAssetClass: String, Codable, Sendable {
    case stock
    case crypto
}

enum SaltAssetUtilityCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case cashAndStablecoin = "Cash & Stablecoins"
    case bondAndTreasury = "Bonds & Treasuries"
    case broadETF = "Broad ETFs"
    case individualStock = "Stocks"
    case digitalAsset = "Crypto"

    var id: String { rawValue }

    var utilityNote: String {
        switch self {
        case .cashAndStablecoin:
            return "1:1 liquid stability for near-term spending and emergency reserves."
        case .bondAndTreasury:
            return "Fixed-income ballast prioritizing steady yield and capital preservation."
        case .broadETF:
            return "Diversified baskets owning hundreds of productive businesses at low cost."
        case .individualStock:
            return "Targeted equity ownership in specific companies you understand."
        case .digitalAsset:
            return "Open, 24/7 cryptographic settlement and programmable monetary rails."
        }
    }
}

enum MarketTimeRange: String, CaseIterable, Identifiable, Codable, Sendable {
    case oneDay = "1D"
    case oneWeek = "1W"
    case oneMonth = "1M"
    case threeMonths = "3M"
    case oneYear = "1Y"

    var id: String { rawValue }
}

struct MarketCandle: Codable, Equatable, Identifiable, Sendable {
    var id: TimeInterval { timestamp }
    let timestamp: TimeInterval
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let isMarketClosed: Bool?

    var date: Date {
        Date(timeIntervalSince1970: timestamp)
    }
}

struct MarketAssetSeries: Codable, Equatable, Identifiable, Sendable {
    var id: String { symbol }
    let symbol: String
    let name: String
    let exchange: String
    let assetClass: MarketAssetClass
    let currentPrice: Double
    let changePercent: Double
    let candles: [MarketCandle]
    var isPreviewData: Bool

    enum CodingKeys: String, CodingKey {
        case symbol
        case name
        case exchange
        case assetClass
        case currentPrice
        case changePercent
        case candles
        case isPreviewData
    }

    init(
        symbol: String,
        name: String,
        exchange: String,
        assetClass: MarketAssetClass,
        currentPrice: Double,
        changePercent: Double,
        candles: [MarketCandle],
        isPreviewData: Bool = false
    ) {
        self.symbol = symbol
        self.name = name
        self.exchange = exchange
        self.assetClass = assetClass
        self.currentPrice = currentPrice
        self.changePercent = changePercent
        self.candles = candles
        self.isPreviewData = isPreviewData
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.symbol = try container.decode(String.self, forKey: .symbol)
        self.name = try container.decode(String.self, forKey: .name)
        self.exchange = try container.decode(String.self, forKey: .exchange)
        self.assetClass = try container.decode(MarketAssetClass.self, forKey: .assetClass)
        self.currentPrice = try container.decode(Double.self, forKey: .currentPrice)
        self.changePercent = try container.decode(Double.self, forKey: .changePercent)
        self.candles = try container.decode([MarketCandle].self, forKey: .candles)
        self.isPreviewData = try container.decodeIfPresent(Bool.self, forKey: .isPreviewData) ?? false
    }
}

struct NormalizedWatchlistPoint: Identifiable, Equatable, Sendable {
    let id: String
    let symbol: String
    let assetClass: MarketAssetClass
    let timestamp: Date
    let percentReturn: Double
    let rawPriceUSD: Double
    let isMarketClosedCarryForward: Bool
}

struct MarketCatalogItem: Identifiable, Equatable, Sendable {
    var id: String { symbol }
    let symbol: String
    let name: String
    let exchange: String
    let assetClass: MarketAssetClass
    let utilityCategory: SaltAssetUtilityCategory
    let seedPrice: Double
    let annualizedDrift: Double

    init(
        symbol: String,
        name: String,
        exchange: String,
        assetClass: MarketAssetClass,
        utilityCategory: SaltAssetUtilityCategory? = nil,
        seedPrice: Double,
        annualizedDrift: Double
    ) {
        self.symbol = symbol
        self.name = name
        self.exchange = exchange
        self.assetClass = assetClass
        if let utilityCategory {
            self.utilityCategory = utilityCategory
        } else {
            self.utilityCategory = assetClass == .crypto ? .digitalAsset : .individualStock
        }
        self.seedPrice = seedPrice
        self.annualizedDrift = annualizedDrift
    }
}

/// Pure normalized % comparison and equity-market-hours carry-forward engine so 24/7 crypto
/// (`BTC`, `ETH`) and NASDAQ/NYSE stocks (`AAPL`, `NVDA`, `SPY`) plot cleanly on a shared time axis.
enum WatchlistNormalizationEngine {
    static func normalizeSeries(_ seriesList: [MarketAssetSeries]) -> [NormalizedWatchlistPoint] {
        guard !seriesList.isEmpty else { return [] }

        // Build sorted unified timestamp grid (sampled to <= 90 timestamps for crisp rendering)
        var allTimestamps = Set<TimeInterval>()
        for s in seriesList {
            for c in s.candles {
                allTimestamps.insert(c.timestamp)
            }
        }
        let sortedAll = allTimestamps.sorted()
        guard !sortedAll.isEmpty else { return [] }

        let strideStep = max(1, sortedAll.count / 90)
        var unifiedGrid: [TimeInterval] = []
        for idx in Swift.stride(from: 0, to: sortedAll.count, by: strideStep) {
            unifiedGrid.append(sortedAll[idx])
        }
        if let last = sortedAll.last, unifiedGrid.last != last {
            unifiedGrid.append(last)
        }

        var output: [NormalizedWatchlistPoint] = []
        output.reserveCapacity(seriesList.count * unifiedGrid.count)

        for series in seriesList {
            let sortedCandles = series.candles.sorted { $0.timestamp < $1.timestamp }
            guard let baseline = sortedCandles.first(where: { $0.close > 0 })?.close else { continue }

            var candleIndex = 0
            for ts in unifiedGrid {
                while candleIndex + 1 < sortedCandles.count && sortedCandles[candleIndex + 1].timestamp <= ts {
                    candleIndex += 1
                }
                let refCandle = sortedCandles[candleIndex]
                // Carry forward latest known equity close across weekend/off-hours gaps
                let pct = ((refCandle.close - baseline) / baseline) * 100.0
                let isCarryForward = (series.assetClass == .stock) && (
                    refCandle.isMarketClosed == true || abs(ts - refCandle.timestamp) > 4 * 3600
                )

                output.append(NormalizedWatchlistPoint(
                    id: "\(series.symbol):\(Int(ts))",
                    symbol: series.symbol,
                    assetClass: series.assetClass,
                    timestamp: Date(timeIntervalSince1970: ts),
                    percentReturn: pct,
                    rawPriceUSD: refCandle.close,
                    isMarketClosedCarryForward: isCarryForward
                ))
            }
        }

        return output
    }
}

private struct BackendMarketsResponse: Decodable, Sendable {
    let range: String
    let series: [MarketAssetSeries]
}

@MainActor
@Observable
final class MarketDataService {
    static let shared = MarketDataService()

    private static let watchlistDefaultsKey = "salt.watchlist.symbols.v1"

    static let catalog: [MarketCatalogItem] = [
        MarketCatalogItem(symbol: "SGOV", name: "iShares 0-3 Month Treasury Bond ETF", exchange: "NYSE Arca", assetClass: .stock, utilityCategory: .bondAndTreasury, seedPrice: 100.45, annualizedDrift: 0.045),
        MarketCatalogItem(symbol: "BND", name: "Vanguard Total Bond Market ETF", exchange: "NASDAQ", assetClass: .stock, utilityCategory: .bondAndTreasury, seedPrice: 73.20, annualizedDrift: 0.04),
        MarketCatalogItem(symbol: "VTI", name: "Vanguard Total Stock Market ETF", exchange: "NYSE Arca", assetClass: .stock, utilityCategory: .broadETF, seedPrice: 294, annualizedDrift: 0.075),
        MarketCatalogItem(symbol: "SPY", name: "SPDR S&P 500 ETF", exchange: "NYSE Arca", assetClass: .stock, utilityCategory: .broadETF, seedPrice: 604, annualizedDrift: 0.06),
        MarketCatalogItem(symbol: "QQQ", name: "Invesco QQQ Trust", exchange: "NASDAQ", assetClass: .stock, utilityCategory: .broadETF, seedPrice: 522, annualizedDrift: 0.09),
        MarketCatalogItem(symbol: "AAPL", name: "Apple Inc.", exchange: "NASDAQ", assetClass: .stock, utilityCategory: .individualStock, seedPrice: 238, annualizedDrift: 0.08),
        MarketCatalogItem(symbol: "MSFT", name: "Microsoft Corp.", exchange: "NASDAQ", assetClass: .stock, utilityCategory: .individualStock, seedPrice: 446, annualizedDrift: 0.07),
        MarketCatalogItem(symbol: "NVDA", name: "NVIDIA Corp.", exchange: "NASDAQ", assetClass: .stock, utilityCategory: .individualStock, seedPrice: 142, annualizedDrift: 0.22),
        MarketCatalogItem(symbol: "COIN", name: "Coinbase Global", exchange: "NASDAQ", assetClass: .stock, utilityCategory: .individualStock, seedPrice: 295, annualizedDrift: 0.16),
        MarketCatalogItem(symbol: "BTC", name: "Bitcoin", exchange: "Crypto Spot", assetClass: .crypto, utilityCategory: .digitalAsset, seedPrice: 96_400, annualizedDrift: 0.14),
        MarketCatalogItem(symbol: "ETH", name: "Ethereum", exchange: "Crypto Spot", assetClass: .crypto, utilityCategory: .digitalAsset, seedPrice: 3_420, annualizedDrift: 0.11),
        MarketCatalogItem(symbol: "SOL", name: "Solana", exchange: "Crypto Spot", assetClass: .crypto, utilityCategory: .digitalAsset, seedPrice: 218, annualizedDrift: 0.18),
        MarketCatalogItem(symbol: "USDC", name: "USD Coin", exchange: "Circle Arc", assetClass: .crypto, utilityCategory: .cashAndStablecoin, seedPrice: 1.00, annualizedDrift: 0.001)
    ]

    var watchlistSymbols: [String]
    var selectedRange: MarketTimeRange = .oneMonth
    private(set) var seriesBySymbol: [String: MarketAssetSeries] = [:]
    private(set) var isLoading: Bool = false
    private(set) var usingPreviewFallback: Bool = false

    private init() {
        let saved = UserDefaults.standard.stringArray(forKey: Self.watchlistDefaultsKey)
        self.watchlistSymbols = (saved?.isEmpty == false) ? saved! : ["BTC", "ETH", "AAPL", "NVDA", "SPY"]
    }

    var orderedWatchlistSeries: [MarketAssetSeries] {
        watchlistSymbols.compactMap { seriesBySymbol[$0] }
    }

    var normalizedWatchlistPoints: [NormalizedWatchlistPoint] {
        WatchlistNormalizationEngine.normalizeSeries(orderedWatchlistSeries)
    }

    func addSymbol(_ rawSymbol: String) {
        let cleaned = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty, !watchlistSymbols.contains(cleaned) else { return }
        watchlistSymbols.append(cleaned)
        UserDefaults.standard.set(watchlistSymbols, forKey: Self.watchlistDefaultsKey)
        Task { await refreshWatchlist() }
    }

    func removeSymbol(_ symbol: String) {
        watchlistSymbols.removeAll { $0.caseInsensitiveCompare(symbol) == .orderedSame }
        UserDefaults.standard.set(watchlistSymbols, forKey: Self.watchlistDefaultsKey)
    }

    func refreshWatchlist(range: MarketTimeRange? = nil) async {
        if let range {
            selectedRange = range
        }
        guard !watchlistSymbols.isEmpty else {
            seriesBySymbol = [:]
            return
        }

        isLoading = true
        defer { isLoading = false }

        let activeRange = selectedRange
        let querySymbols = watchlistSymbols.joined(separator: ",")
        let encodedSymbols = querySymbols.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? querySymbols

        var fetchedMap: [String: MarketAssetSeries] = [:]
        var usedFallback = false

        if SaltBackendConfig.isConfigured {
            do {
                let response: BackendMarketsResponse = try await SaltBackendClient.shared.fetchGET(
                    path: "/v1/markets/series?symbols=\(encodedSymbols)&range=\(activeRange.rawValue)",
                    responseType: BackendMarketsResponse.self,
                    requireAttestHeaders: false
                )
                for s in response.series where s.candles.count >= 2 {
                    fetchedMap[s.symbol.uppercased()] = s
                }
            } catch {
                usedFallback = true
            }
        } else {
            usedFallback = true
        }

        for sym in watchlistSymbols {
            let upper = sym.uppercased()
            if fetchedMap[upper] == nil {
                fetchedMap[upper] = generateDeterministicPreviewSeries(symbol: upper, range: activeRange)
                usedFallback = true
            }
        }

        seriesBySymbol = fetchedMap
        usingPreviewFallback = usedFallback
    }

    func fetchSingleSeries(
        symbol: String,
        name: String? = nil,
        assetClass: MarketAssetClass = .crypto,
        range: MarketTimeRange
    ) async -> MarketAssetSeries {
        let upper = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if SaltBackendConfig.isConfigured,
           let encoded = upper.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let resp: BackendMarketsResponse = try? await SaltBackendClient.shared.fetchGET(
               path: "/v1/markets/series?symbols=\(encoded)&range=\(range.rawValue)",
               responseType: BackendMarketsResponse.self,
               requireAttestHeaders: false
           ),
           let matched = resp.series.first,
           matched.candles.count >= 2 {
            return matched
        }
        return generateDeterministicPreviewSeries(
            symbol: upper,
            explicitName: name,
            explicitAssetClass: assetClass,
            range: range
        )
    }

    // MARK: - Honest Offline / Sandbox Preview Curve Generator

    private func generateDeterministicPreviewSeries(
        symbol: String,
        explicitName: String? = nil,
        explicitAssetClass: MarketAssetClass? = nil,
        range: MarketTimeRange
    ) -> MarketAssetSeries {
        let meta = Self.catalog.first { $0.symbol == symbol }
        let name = explicitName ?? meta?.name ?? symbol
        let exchange = meta?.exchange ?? ((explicitAssetClass == .crypto) ? "Crypto Spot" : "NASDAQ")
        let assetClass = explicitAssetClass ?? meta?.assetClass ?? .stock
        let basePrice = meta?.seedPrice ?? max(15.0, Double(symbol.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 400))
        let drift = meta?.annualizedDrift ?? 0.08

        let windowSeconds: TimeInterval
        let stepCount: Int
        switch range {
        case .oneDay: windowSeconds = 86_400; stepCount = 48
        case .oneWeek: windowSeconds = 7 * 86_400; stepCount = 56
        case .oneMonth: windowSeconds = 30 * 86_400; stepCount = 60
        case .threeMonths: windowSeconds = 90 * 86_400; stepCount = 72
        case .oneYear: windowSeconds = 365 * 86_400; stepCount = 80
        }

        let now = floor(Date().timeIntervalSince1970 / 300) * 300
        let start = now - windowSeconds
        let stepSize = windowSeconds / Double(max(1, stepCount - 1))

        let seedOffset = Double(symbol.unicodeScalars.reduce(17) { ($0 * 31) + Int($1.value) } % 97) / 10.0
        var candles: [MarketCandle] = []
        candles.reserveCapacity(stepCount)

        var lastEquityClose: Double?
        let calendar = Calendar(identifier: .gregorian)

        for idx in 0..<stepCount {
            let ts = start + (Double(idx) * stepSize)
            let progress = Double(idx) / Double(max(1, stepCount - 1))
            let wave = sin((progress * .pi * 3.5) + seedOffset) * 0.045
                + cos((progress * .pi * 9.0) + seedOffset * 0.7) * 0.018
            let trend = (progress - 0.5) * drift * 0.85
            let rawPrice = max(0.01, basePrice * (1.0 + wave + trend))

            let date = Date(timeIntervalSince1970: ts)
            let weekday = calendar.component(.weekday, from: date)
            let isWeekend = (weekday == 1 || weekday == 7)
            let isClosed = (assetClass == .stock) && isWeekend

            let effectiveClose: Double
            if isClosed, let carried = lastEquityClose {
                effectiveClose = carried
            } else {
                effectiveClose = rawPrice
                if assetClass == .stock {
                    lastEquityClose = rawPrice
                }
            }

            candles.append(MarketCandle(
                timestamp: ts,
                open: effectiveClose * 0.996,
                high: effectiveClose * 1.007,
                low: effectiveClose * 0.993,
                close: effectiveClose,
                isMarketClosed: isClosed
            ))
        }

        let first = candles.first?.close ?? basePrice
        let last = candles.last?.close ?? basePrice
        let change = first > 0 ? ((last - first) / first) * 100.0 : 0

        return MarketAssetSeries(
            symbol: symbol,
            name: name,
            exchange: exchange,
            assetClass: assetClass,
            currentPrice: last,
            changePercent: change,
            candles: candles,
            isPreviewData: true
        )
    }
}
