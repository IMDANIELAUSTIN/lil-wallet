//
//  UBIPaperTradingSheet.swift
//  Salt
//
//  Simple Mode simulated Universal Basic Income (UBI) paper-trading workbench
//  for practicing calm, diversified allocation across Bonds, ETFs, Stocks, Crypto, and Stablecoins.
//

import SwiftUI

struct UBIPaperTradingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance

    @State private var paperService = UBIPaperTradingService.shared
    @State private var marketService = MarketDataService.shared
    @State private var selectedCategory: SaltAssetUtilityCategory = .broadETF
    @State private var selectedSymbol: String = "VTI"
    @State private var orderSide: PaperOrderSide = .buy
    @State private var usdAmountText: String = "250"
    @State private var feedbackMessage: String?
    @State private var feedbackIsError: Bool = false
    @State private var showResetAlert: Bool = false

    private static let presets = ["50", "100", "250", "500"]

    private var pricesBySymbol: [String: Double] {
        var map: [String: Double] = [:]
        for item in MarketDataService.catalog {
            map[item.symbol] = marketService.seriesBySymbol[item.symbol]?.currentPrice ?? item.seedPrice
        }
        return map
    }

    private var filteredCatalog: [MarketCatalogItem] {
        MarketDataService.catalog.filter { $0.utilityCategory == selectedCategory }
    }

    private var activeItem: MarketCatalogItem {
        filteredCatalog.first(where: { $0.symbol == selectedSymbol })
            ?? filteredCatalog.first
            ?? MarketDataService.catalog[0]
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let appColor = appearance.currentAppColor
        let prices = pricesBySymbol
        let totalValue = paperService.totalPortfolioValueUSD(pricesBySymbol: prices)
        let report = paperService.diversificationAssessment(pricesBySymbol: prices)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ubiTreasuryCard(totalValue: totalValue, appFont: appFont, appColor: appColor)

                    diversificationCard(report: report, appFont: appFont, appColor: appColor)

                    orderTicketCard(prices: prices, appFont: appFont, appColor: appColor)

                    if !paperService.positions.isEmpty {
                        positionsSection(prices: prices, appFont: appFont)
                    }

                    if !paperService.trades.isEmpty {
                        recentLedgerSection(appFont: appFont)
                    }

                    Button(role: .destructive) {
                        showResetAlert = true
                    } label: {
                        Text("Reset UBI Simulation")
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: .red, fullWidth: true))
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Simple Mode · UBI Practice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(.body, design: appFont).weight(.semibold))
                }
            }
            .alert("Reset Simulation?", isPresented: $showResetAlert) {
                Button("Reset to Cycle #1 ($1,000)", role: .destructive) {
                    paperService.resetSimulation()
                    feedbackMessage = "Simulation reset to UBI Cycle #1 ($1,000.00 paper USD)."
                    feedbackIsError = false
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Clears your simulated paper positions and restarts at $1,000.00 in UBI Cycle #1.")
            }
            .task {
                if marketService.seriesBySymbol.isEmpty {
                    await marketService.refreshWatchlist()
                }
            }
        }
        .fontDesign(appFont)
    }

    @ViewBuilder
    private func ubiTreasuryCard(totalValue: Double, appFont: Font.Design, appColor: AppColor) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SIMULATED UBI CYCLE #\(paperService.cycleNumber)")
                        .font(.system(.caption2, design: appFont).weight(.bold))
                        .foregroundStyle(SaltAccessiblePalette.accessibleAccentText(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast))
                    Text(String(format: "$%.2f", totalValue))
                        .font(.system(.title, design: .rounded).weight(.bold))
                        .foregroundStyle(Color.appPrimary)
                        .monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Available Cash")
                        .font(.system(.caption2, design: appFont))
                        .foregroundStyle(.secondary)
                    Text(String(format: "$%.2f", paperService.availableCashUSD))
                        .font(.system(.headline, design: .rounded).weight(.bold))
                        .foregroundStyle(Color.appPrimary)
                        .monospacedDigit()
                }
            }

            Button {
                OrchardMotion.HapticStyle.success.fire()
                paperService.claimNextUBICycle()
                feedbackMessage = "Claimed UBI Cycle #\(paperService.cycleNumber) (+$1,000.00 simulated USD)."
                feedbackIsError = false
            } label: {
                Label("Claim Next $1,000 UBI Cycle", systemImage: "calendar.badge.plus")
                    .font(.system(.subheadline, design: appFont).weight(.semibold))
            }
            .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, fullWidth: true))
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func diversificationCard(report: UBIDiversificationReport, appFont: Font.Design, appColor: AppColor) -> some View {
        let positive = SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
        let warning = SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Utilitarian Balance Score")
                    .font(.system(.subheadline, design: appFont).weight(.bold))
                Spacer()
                Text("\(report.score)/100")
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .foregroundStyle(report.isWellDiversified ? positive : warning)
            }

            Text(report.headline)
                .font(.system(.caption, design: appFont).weight(.semibold))
                .foregroundStyle(Color.appPrimary)

            Text(report.coachingNote)
                .font(.system(.caption, design: appFont))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private func orderTicketCard(prices: [String: Double], appFont: Font.Design, appColor: AppColor) -> some View {
        let unitPrice = prices[activeItem.symbol] ?? activeItem.seedPrice

        VStack(alignment: .leading, spacing: 14) {
            Picker("Order Side", selection: $orderSide) {
                ForEach(PaperOrderSide.allCases) { side in
                    Text(side.rawValue).tag(side)
                }
            }
            .pickerStyle(.segmented)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(SaltAssetUtilityCategory.allCases) { category in
                        let isSelected = selectedCategory == category
                        Button {
                            selectedCategory = category
                            if let first = MarketDataService.catalog.first(where: { $0.utilityCategory == category }) {
                                selectedSymbol = first.symbol
                            }
                        } label: {
                            Text(category.rawValue)
                                .font(.system(.caption2, design: appFont).weight(.semibold))
                        }
                        .buttonStyle(SaltSelectableChipButtonStyle(isSelected: isSelected, appColor: appColor, compact: true))
                    }
                }
            }

            Text(selectedCategory.utilityNote)
                .font(.system(.caption2, design: appFont))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(filteredCatalog) { item in
                        let isSelected = activeItem.symbol == item.symbol
                        Button {
                            selectedSymbol = item.symbol
                        } label: {
                            HStack(spacing: 4) {
                                Text(item.symbol)
                                    .font(.system(.caption, design: appFont).weight(.bold))
                                Text(String(format: "$%.2f", prices[item.symbol] ?? item.seedPrice))
                                    .font(.system(.caption2, design: .monospaced))
                            }
                        }
                        .buttonStyle(SaltSelectableChipButtonStyle(isSelected: isSelected, appColor: appColor, compact: true))
                    }
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("$")
                    .font(.title2.bold())
                    .foregroundStyle(.secondary)
                TextField("250", text: $usdAmountText)
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .keyboardType(.decimalPad)
                Spacer()
                let parsed = Double(usdAmountText) ?? 0
                if unitPrice > 0, parsed > 0 {
                    Text(String(format: "≈ %.4f %@", parsed / unitPrice, activeItem.symbol))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                ForEach(Self.presets, id: \.self) { preset in
                    Button("$\(preset)") {
                        usdAmountText = preset
                    }
                    .font(.system(.caption2, design: appFont).weight(.semibold))
                    .buttonStyle(SaltSelectableChipButtonStyle(isSelected: usdAmountText == preset, appColor: appColor, compact: true))
                }
            }

            if let feedbackMessage {
                Text(feedbackMessage)
                    .font(.system(.caption, design: appFont).weight(.medium))
                    .foregroundStyle(
                        feedbackIsError
                            ? SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast)
                            : SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                    )
            }

            Button {
                placeOrder(unitPrice: unitPrice, prices: prices)
            } label: {
                Text("Place Simulated \(orderSide.rawValue) (\(activeItem.symbol))")
            }
            .buttonStyle(SaltProminentButtonStyle(appColor: appColor, fullWidth: true))
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func positionsSection(prices: [String: Double], appFont: Font.Design) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Simulated Positions")
                .font(.system(.subheadline, design: appFont).weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            ForEach(paperService.positions) { pos in
                let price = prices[pos.symbol] ?? pos.averageCostUSD
                let value = pos.currentValue(unitPrice: price)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pos.symbol)
                            .font(.system(.subheadline, design: appFont).weight(.bold))
                            .foregroundStyle(Color.appPrimary)
                        Text("\(pos.category.rawValue) · \(String(format: "%.4f", pos.quantity)) units")
                            .font(.system(.caption2, design: appFont))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(String(format: "$%.2f", value))
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .foregroundStyle(Color.appPrimary)
                        .monospacedDigit()
                }
                .padding(12)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private func recentLedgerSection(appFont: Font.Design) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent UBI & Order Ledger")
                .font(.system(.subheadline, design: appFont).weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            ForEach(paperService.trades.prefix(6)) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(entry.symbol) · \(entry.note)")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                            .foregroundStyle(Color.appPrimary)
                        Text(entry.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(.caption2, design: appFont))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(String(format: "%@$%.2f", entry.kind == .sell || entry.kind == .ubiGrant ? "+" : "-", entry.usdAmount))
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(Color.appPrimary)
                }
                .padding(10)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private func placeOrder(unitPrice: Double, prices: [String: Double]) {
        let amount = Double(usdAmountText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        do {
            try paperService.executeOrder(
                symbol: activeItem.symbol,
                name: activeItem.name,
                category: activeItem.utilityCategory,
                side: orderSide,
                usdAmount: amount,
                unitPrice: unitPrice
            )
            OrchardMotion.HapticStyle.success.fire()

            let updatedReport = paperService.diversificationAssessment(pricesBySymbol: pricesBySymbol)
            if updatedReport.isWellDiversified,
               SaltAcademyStore.shared.awardMilestone(key: "ubi.balanced.portfolio", points: 75) {
                feedbackMessage = "Order filled! +75 Salt Points earned for building a balanced utilitarian portfolio."
            } else {
                feedbackMessage = "Simulated \(orderSide.rawValue.lowercased()) of \(activeItem.symbol) filled."
            }
            feedbackIsError = false
        } catch {
            OrchardMotion.HapticStyle.warning.fire()
            feedbackMessage = error.localizedDescription
            feedbackIsError = true
        }
    }
}
