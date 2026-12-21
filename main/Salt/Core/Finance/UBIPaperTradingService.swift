//
//  UBIPaperTradingService.swift
//  Salt
//
//  Simple Mode simulated Universal Basic Income (UBI) paper-trading engine.
//  Encourages steady, diversified allocation across Bonds, Broad ETFs, Stocks,
//  Bitcoin, Ethereum, and Stablecoins without speculative leverage.
//

import Foundation
import Observation

enum PaperOrderSide: String, CaseIterable, Identifiable, Codable, Sendable {
    case buy = "Buy"
    case sell = "Sell"
    var id: String { rawValue }
}

enum PaperTradeKind: String, Codable, Sendable {
    case ubiGrant
    case buy
    case sell
}

struct PaperPosition: Identifiable, Codable, Equatable, Sendable {
    var id: String { symbol }
    let symbol: String
    let name: String
    let category: SaltAssetUtilityCategory
    var quantity: Double
    var averageCostUSD: Double

    func currentValue(unitPrice: Double) -> Double {
        max(0, quantity * max(0, unitPrice))
    }
}

struct PaperTradeRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let kind: PaperTradeKind
    let symbol: String
    let usdAmount: Double
    let quantity: Double
    let unitPriceUSD: Double
    let note: String
}

struct UBIDiversificationReport: Equatable, Sendable {
    let score: Int
    let weightsByCategory: [SaltAssetUtilityCategory: Double]
    let headline: String
    let coachingNote: String
    let isWellDiversified: Bool
}

enum UBIPaperTradingError: LocalizedError, Sendable {
    case invalidAmount
    case insufficientCash(available: Double)
    case insufficientHoldings(symbol: String, availableUSD: Double)

    var errorDescription: String? {
        switch self {
        case .invalidAmount:
            return "Enter a valid positive dollar amount and price."
        case .insufficientCash(let available):
            return String(format: "Only $%.2f in simulated UBI cash is available. Claim the next UBI cycle or choose a smaller amount.", available)
        case let .insufficientHoldings(symbol, availableUSD):
            return String(format: "You currently hold $%.2f of %@ in your simulated portfolio.", availableUSD, symbol)
        }
    }
}

private struct UBIPaperPersistedState: Codable, Sendable {
    var cycleNumber: Int
    var stipendPerCycleUSD: Double
    var lifetimeUBIGrantedUSD: Double
    var availableCashUSD: Double
    var positions: [PaperPosition]
    var trades: [PaperTradeRecord]
}

@MainActor
@Observable
final class UBIPaperTradingService {
    static let shared = UBIPaperTradingService()

    private let storageURL: URL
    private(set) var cycleNumber: Int = 1
    private(set) var stipendPerCycleUSD: Double = 1_000.0
    private(set) var lifetimeUBIGrantedUSD: Double = 1_000.0
    private(set) var availableCashUSD: Double = 1_000.0
    private(set) var positions: [PaperPosition] = []
    private(set) var trades: [PaperTradeRecord] = []

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SaltVault", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.storageURL = dir.appendingPathComponent("salt_ubi_paper_portfolio.json")
        }
        loadOrInitialize()
    }

    func claimNextUBICycle() {
        cycleNumber += 1
        availableCashUSD += stipendPerCycleUSD
        lifetimeUBIGrantedUSD += stipendPerCycleUSD
        trades.insert(
            PaperTradeRecord(
                id: UUID(),
                timestamp: Date(),
                kind: .ubiGrant,
                symbol: "UBI",
                usdAmount: stipendPerCycleUSD,
                quantity: stipendPerCycleUSD,
                unitPriceUSD: 1.0,
                note: "Simulated UBI Cycle #\(cycleNumber) Stipend"
            ),
            at: 0
        )
        save()
    }

    func executeOrder(
        symbol: String,
        name: String,
        category: SaltAssetUtilityCategory,
        side: PaperOrderSide,
        usdAmount: Double,
        unitPrice: Double
    ) throws {
        guard usdAmount.isFinite, usdAmount > 0, unitPrice.isFinite, unitPrice > 0 else {
            throw UBIPaperTradingError.invalidAmount
        }

        let upperSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let orderQty = usdAmount / unitPrice

        switch side {
        case .buy:
            guard usdAmount <= availableCashUSD + 0.0001 else {
                throw UBIPaperTradingError.insufficientCash(available: availableCashUSD)
            }
            availableCashUSD = max(0, availableCashUSD - usdAmount)
            if let idx = positions.firstIndex(where: { $0.symbol == upperSymbol }) {
                let prevQty = positions[idx].quantity
                let prevCost = positions[idx].averageCostUSD
                let newQty = prevQty + orderQty
                let newAvg = newQty > 0 ? ((prevQty * prevCost) + usdAmount) / newQty : unitPrice
                positions[idx].quantity = newQty
                positions[idx].averageCostUSD = newAvg
            } else {
                positions.append(
                    PaperPosition(
                        symbol: upperSymbol,
                        name: name,
                        category: category,
                        quantity: orderQty,
                        averageCostUSD: unitPrice
                    )
                )
            }

            trades.insert(
                PaperTradeRecord(
                    id: UUID(),
                    timestamp: Date(),
                    kind: .buy,
                    symbol: upperSymbol,
                    usdAmount: usdAmount,
                    quantity: orderQty,
                    unitPriceUSD: unitPrice,
                    note: "Simulated Buy · \(category.rawValue)"
                ),
                at: 0
            )

        case .sell:
            guard let idx = positions.firstIndex(where: { $0.symbol == upperSymbol }) else {
                throw UBIPaperTradingError.insufficientHoldings(symbol: upperSymbol, availableUSD: 0)
            }
            let maxValue = positions[idx].quantity * unitPrice
            guard usdAmount <= maxValue + 0.01 else {
                throw UBIPaperTradingError.insufficientHoldings(symbol: upperSymbol, availableUSD: maxValue)
            }
            let soldQty = min(positions[idx].quantity, orderQty)
            positions[idx].quantity -= soldQty
            if positions[idx].quantity < 1e-9 {
                positions.remove(at: idx)
            }
            availableCashUSD += usdAmount

            trades.insert(
                PaperTradeRecord(
                    id: UUID(),
                    timestamp: Date(),
                    kind: .sell,
                    symbol: upperSymbol,
                    usdAmount: usdAmount,
                    quantity: soldQty,
                    unitPriceUSD: unitPrice,
                    note: "Simulated Sell · \(category.rawValue)"
                ),
                at: 0
            )
        }

        save()
    }

    func investedHoldingsValueUSD(pricesBySymbol: [String: Double]) -> Double {
        positions.reduce(0.0) { total, pos in
            let price = pricesBySymbol[pos.symbol] ?? pos.averageCostUSD
            return total + pos.currentValue(unitPrice: price)
        }
    }

    func totalPortfolioValueUSD(pricesBySymbol: [String: Double]) -> Double {
        availableCashUSD + investedHoldingsValueUSD(pricesBySymbol: pricesBySymbol)
    }

    func diversificationAssessment(pricesBySymbol: [String: Double]) -> UBIDiversificationReport {
        Self.computeDiversification(
            availableCashUSD: availableCashUSD,
            positions: positions,
            pricesBySymbol: pricesBySymbol
        )
    }

    static func computeDiversification(
        availableCashUSD: Double,
        positions: [PaperPosition],
        pricesBySymbol: [String: Double]
    ) -> UBIDiversificationReport {
        var totalsByCategory: [SaltAssetUtilityCategory: Double] = [
            .cashAndStablecoin: max(0, availableCashUSD),
            .bondAndTreasury: 0,
            .broadETF: 0,
            .individualStock: 0,
            .digitalAsset: 0
        ]

        for pos in positions {
            let price = pricesBySymbol[pos.symbol] ?? pos.averageCostUSD
            let value = pos.currentValue(unitPrice: price)
            totalsByCategory[pos.category, default: 0] += value
        }

        let total = totalsByCategory.values.reduce(0, +)
        guard total > 0 else {
            return UBIDiversificationReport(
                score: 0,
                weightsByCategory: [:],
                headline: "Ready for Cycle #1",
                coachingNote: "Allocate your simulated UBI across Bonds, Broad ETFs, and Digital Assets.",
                isWellDiversified: false
            )
        }

        var weights: [SaltAssetUtilityCategory: Double] = [:]
        for (cat, val) in totalsByCategory where val > 0 {
            weights[cat] = val / total
        }

        let activeCategories = weights.values.filter { $0 >= 0.05 }.count
        let maxSingleWeight = weights.values.max() ?? 1.0
        let hasDefensives = (weights[.cashAndStablecoin] ?? 0) + (weights[.bondAndTreasury] ?? 0) >= 0.15
        let hasGrowth = (weights[.broadETF] ?? 0) + (weights[.individualStock] ?? 0) >= 0.15

        // Utilitarian scoring: rewards multi-asset balance, penalizes 100% concentration.
        var score = 20
        score += min(45, activeCategories * 13)
        if hasDefensives { score += 15 }
        if hasGrowth { score += 15 }
        if maxSingleWeight <= 0.50 { score += 10 }
        if maxSingleWeight > 0.85 { score -= 25 }
        score = min(100, max(10, score))

        let headline: String
        let coachingNote: String
        if positions.isEmpty {
            headline = "100% Unallocated UBI Cash"
            coachingNote = "Your simulated UBI stipend is ready. Try blending Treasury Bonds (SGOV), Broad ETFs (VTI/SPY), and Bitcoin or Ethereum."
        } else if score >= 75 {
            headline = "Balanced Utilitarian Mix"
            coachingNote = "Strong resilience: your UBI is spread across stability, productive equities, and open settlement rails."
        } else if maxSingleWeight > 0.70 {
            let dominant = weights.max(by: { $0.value < $1.value })?.key.rawValue ?? "one category"
            headline = "Concentrated in \(dominant)"
            coachingNote = "Over 70% sits in \(dominant). Consider balancing with Treasury Bonds or Broad Index ETFs to dampen swings."
        } else {
            headline = "Building Diversification"
            coachingNote = "Adding another utility bucket (such as Bonds or Broad ETFs) will strengthen your long-term balance."
        }

        return UBIDiversificationReport(
            score: score,
            weightsByCategory: weights,
            headline: headline,
            coachingNote: coachingNote,
            isWellDiversified: score >= 70
        )
    }

    func resetSimulation() {
        cycleNumber = 1
        lifetimeUBIGrantedUSD = stipendPerCycleUSD
        availableCashUSD = stipendPerCycleUSD
        positions = []
        trades = [
            PaperTradeRecord(
                id: UUID(),
                timestamp: Date(),
                kind: .ubiGrant,
                symbol: "UBI",
                usdAmount: stipendPerCycleUSD,
                quantity: stipendPerCycleUSD,
                unitPriceUSD: 1.0,
                note: "Simulated UBI Cycle #1 Stipend"
            )
        ]
        save()
    }

    private func loadOrInitialize() {
        if let data = try? Data(contentsOf: storageURL),
           let state = try? JSONDecoder().decode(UBIPaperPersistedState.self, from: data) {
            cycleNumber = state.cycleNumber
            stipendPerCycleUSD = state.stipendPerCycleUSD
            lifetimeUBIGrantedUSD = state.lifetimeUBIGrantedUSD
            availableCashUSD = state.availableCashUSD
            positions = state.positions
            trades = state.trades
            return
        }
        resetSimulation()
    }

    private func save() {
        let state = UBIPaperPersistedState(
            cycleNumber: cycleNumber,
            stipendPerCycleUSD: stipendPerCycleUSD,
            lifetimeUBIGrantedUSD: lifetimeUBIGrantedUSD,
            availableCashUSD: availableCashUSD,
            positions: positions,
            trades: Array(trades.prefix(100))
        )
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: storageURL, options: [.atomic])
        }
    }
}
