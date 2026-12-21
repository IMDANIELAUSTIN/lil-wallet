//
//  PortfolioBalanceAggregator.swift
//  Salt
//
//  Pure balance aggregation engine consolidating non-stablecoin portfolio assets,
//  Unified Stablecoins (Circle Gateway / Arc), Bitcoin, and Cashu eCash into a single
//  net worth total without double-counting single-chain USDC.
//

import Foundation

struct UnifiedPortfolioSummary: Equatable, Sendable {
    let overallNetWorthUSD: Double
    let unifiedStablecoinUSD: Double
    let volatileAssetsUSD: Double
    let nonStablecoinPortfolioUSD: Double
    let bitcoinUSD: Double
    let cashuUSD: Double
    let plaidCashUSD: Double
    let plaidInvestmentsUSD: Double
    let unifiedAssetSymbol: String
    let isUnifiedGatewayLive: Bool
    let gasSponsorshipAvailable: Bool
    let effectiveChainBreakdowns: [StablecoinChainBreakdownDTO]

    var tradFiTotalUSD: Double {
        plaidCashUSD + plaidInvestmentsUSD
    }

    var liquidCashAndStablecoinsUSD: Double {
        unifiedStablecoinUSD + plaidCashUSD
    }
}

enum PortfolioBalanceAggregator {
    static let fallbackBTCSpotPriceUSD: Double = 96_400.0

    /// Parses USD strings safely across locale-formatted separators (e.g. "1,250.50", "$42.00").
    static func parseUSDString(_ raw: String) -> Double {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty,
              let decimal = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) else {
            return 0
        }
        let val = NSDecimalNumber(decimal: decimal).doubleValue
        guard val.isFinite, val >= 0 else { return 0 }
        return val
    }

    static func satsToUSD(sats: UInt64, btcPriceUSD: Double) -> Double {
        guard sats > 0, btcPriceUSD.isFinite, btcPriceUSD > 0 else { return 0 }
        return (Double(sats) / 100_000_000.0) * btcPriceUSD
    }

    @MainActor
    static func summarize(
        tokens: [Token],
        unifiedBalance: UnifiedStablecoinBalanceDTO,
        bitcoinSats: UInt64,
        cashuSats: UInt64,
        btcPriceUSD: Double?,
        environment: SaltNetworkEnvironment,
        plaidCashUSD: Double = 0,
        plaidInvestmentsUSD: Double = 0
    ) -> UnifiedPortfolioSummary {
        let rawAsset = unifiedBalance.asset.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let assetSymbol = rawAsset.isEmpty ? "USDC" : rawAsset

        let nonStablecoinPortfolioUSD = tokens
            .filter { $0.symbol.uppercased() != assetSymbol }
            .reduce(0.0) { $0 + max(0, $1.value()) }

        let localStablecoinUSD = tokens
            .filter { $0.symbol.uppercased() == assetSymbol }
            .reduce(0.0) { $0 + max(0, $1.value()) }

        let parsedGatewayUSD = parseUSDString(unifiedBalance.unifiedTotal)
        let isLive = (unifiedBalance.provider != "circle-gateway-relay-standby") || parsedGatewayUSD > 0
        let effectiveStablecoinUSD = isLive ? parsedGatewayUSD : localStablecoinUSD

        let effectiveBTCPrice = (btcPriceUSD ?? 0) > 0 ? (btcPriceUSD ?? fallbackBTCSpotPriceUSD) : fallbackBTCSpotPriceUSD
        let bitcoinUSD = satsToUSD(sats: bitcoinSats, btcPriceUSD: effectiveBTCPrice)
        let cashuUSD = satsToUSD(sats: cashuSats, btcPriceUSD: effectiveBTCPrice)

        let volatileAssetsUSD = nonStablecoinPortfolioUSD + bitcoinUSD + cashuUSD
        let safePlaidCash = (plaidCashUSD.isFinite && plaidCashUSD > 0) ? plaidCashUSD : 0
        let safePlaidInvestments = (plaidInvestmentsUSD.isFinite && plaidInvestmentsUSD > 0) ? plaidInvestmentsUSD : 0
        let overallNetWorthUSD = effectiveStablecoinUSD + volatileAssetsUSD + safePlaidCash + safePlaidInvestments

        let effectiveBreakdowns: [StablecoinChainBreakdownDTO]
        if isLive {
            effectiveBreakdowns = unifiedBalance.breakdowns
        } else if localStablecoinUSD > 0 {
            let targetEthChain = (environment == .mainnet) ? "Ethereum" : "Ethereum Sepolia"
            let formattedLocal = String(format: "%.2f", localStablecoinUSD)
            var foundEth = false
            var updated = unifiedBalance.breakdowns.map { row -> StablecoinChainBreakdownDTO in
                if row.chain == targetEthChain || row.chain.lowercased().contains("ethereum") {
                    foundEth = true
                    return StablecoinChainBreakdownDTO(
                        chain: row.chain,
                        amount: formattedLocal,
                        isTestnet: row.isTestnet
                    )
                }
                return row
            }
            if !foundEth {
                updated.append(
                    StablecoinChainBreakdownDTO(
                        chain: targetEthChain,
                        amount: formattedLocal,
                        isTestnet: environment == .testnet
                    )
                )
            }
            effectiveBreakdowns = updated
        } else {
            effectiveBreakdowns = unifiedBalance.breakdowns
        }

        return UnifiedPortfolioSummary(
            overallNetWorthUSD: overallNetWorthUSD,
            unifiedStablecoinUSD: effectiveStablecoinUSD,
            volatileAssetsUSD: volatileAssetsUSD,
            nonStablecoinPortfolioUSD: nonStablecoinPortfolioUSD,
            bitcoinUSD: bitcoinUSD,
            cashuUSD: cashuUSD,
            plaidCashUSD: safePlaidCash,
            plaidInvestmentsUSD: safePlaidInvestments,
            unifiedAssetSymbol: assetSymbol,
            isUnifiedGatewayLive: isLive,
            gasSponsorshipAvailable: unifiedBalance.gasSponsorshipAvailable,
            effectiveChainBreakdowns: effectiveBreakdowns
        )
    }
}
