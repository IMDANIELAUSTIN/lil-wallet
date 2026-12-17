//
//  WatchlistChartView.swift
//  Salt
//
//  Unified Stock Exchange + Crypto Market Watchlist chart rendered natively with
//  Apple Swift Charts using normalized % return on the Y axis and an interactive crosshair.
//

import SwiftUI
import Charts

struct UnifiedWatchlistCardView: View {
    @EnvironmentObject private var appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @State private var marketService = MarketDataService.shared
    @State private var scrubbedDate: Date?
    @State private var showMarketsDetailSheet = false
    @State private var showAddTickerAlert = false
    @State private var customTickerInput = ""

    private var scrubbedPoints: [NormalizedWatchlistPoint] {
        guard let scrubbedDate else { return [] }
        let grouped = Dictionary(grouping: marketService.normalizedWatchlistPoints, by: \.symbol)
        return marketService.watchlistSymbols.compactMap { sym in
            guard let seriesPoints = grouped[sym] else { return nil }
            return seriesPoints.min {
                abs($0.timestamp.timeIntervalSince(scrubbedDate)) < abs($1.timestamp.timeIntervalSince(scrubbedDate))
            }
        }
    }

    private static let seriesDashPatterns: [[CGFloat]] = [
        [],
        [6, 3],
        [2, 2],
        [8, 3, 2, 3],
        [4, 4]
    ]

    private func strokeStyle(for symbol: String) -> StrokeStyle {
        let width: CGFloat = colorSchemeContrast == .increased ? 2.5 : 2.0
        guard differentiateWithoutColor,
              let index = marketService.watchlistSymbols.firstIndex(of: symbol) else {
            return StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        }
        let pattern = Self.seriesDashPatterns[index % Self.seriesDashPatterns.count]
        return StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: pattern)
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let appColor = appearance.currentAppColor
        let points = marketService.normalizedWatchlistPoints
        let positiveColor = SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
        let negativeColor = SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Unified Watchlist")
                        .font(.system(.headline, design: appFont).weight(.bold))
                    Text(marketService.usingPreviewFallback
                         ? "Stocks & Crypto (% Normalized · Preview Quotes)"
                         : "Stocks & Crypto (% Normalized · Live)")
                        .font(.system(.caption2, design: appFont))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    showMarketsDetailSheet = true
                } label: {
                    Label("Markets", systemImage: "chart.xyaxis.line")
                        .font(.system(.caption, design: appFont).weight(.semibold))
                }
                .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, horizontalPadding: 10, verticalPadding: 6, minHeight: 32))
            }

            if !scrubbedPoints.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(scrubbedPoints) { pt in
                            HStack(spacing: 4) {
                                Text(pt.symbol)
                                    .font(.system(.caption2, design: appFont).weight(.bold))
                                    .foregroundStyle(Color.appPrimary)
                                Text(formattedPercent(pt.percentReturn))
                                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(pt.percentReturn >= 0 ? positiveColor : negativeColor)
                                if pt.isMarketClosedCarryForward {
                                    Text("Closed")
                                        .font(.system(size: 9, weight: .semibold, design: appFont))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .saltAdaptiveMaterial(.thinMaterial, in: Capsule())
                        }
                    }
                }
            }

            if points.isEmpty {
                ContentUnavailableView(
                    "Empty Watchlist",
                    systemImage: "chart.line.uptrend.xyaxis",
                    description: Text("Add stock tickers (AAPL, NVDA, SPY) and crypto assets (BTC, ETH) to compare normalized returns.")
                )
                .frame(height: 170)
            } else {
                Chart {
                    RuleMark(y: .value("Baseline", 0))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(Color.secondary.opacity(0.45))

                    ForEach(points) { point in
                        LineMark(
                            x: .value("Date", point.timestamp),
                            y: .value("Return %", point.percentReturn)
                        )
                        .foregroundStyle(by: .value("Asset", point.symbol))
                        .lineStyle(strokeStyle(for: point.symbol))
                        .interpolationMethod(.monotone)
                    }

                    if let scrubbedDate {
                        RuleMark(x: .value("Selected", scrubbedDate))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .foregroundStyle(Color.primary.opacity(0.45))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                        AxisValueLabel {
                            if let val = value.as(Double.self) {
                                Text("\(val >= 0 ? "+" : "")\(Int(val.rounded()))%")
                                    .font(.system(size: 10, design: .monospaced))
                            }
                        }
                    }
                }
                .chartXAxis(.automatic)
                .chartXSelection(value: $scrubbedDate)
                .frame(height: 185)
            }

            HStack(spacing: 6) {
                ForEach(MarketTimeRange.allCases) { range in
                    let isSelected = marketService.selectedRange == range
                    Button {
                        Task { await marketService.refreshWatchlist(range: range) }
                    } label: {
                        Text(range.rawValue)
                            .font(.system(.caption2, design: appFont).weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SaltSelectableChipButtonStyle(isSelected: isSelected, appColor: appColor, compact: true))
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(marketService.orderedWatchlistSeries) { asset in
                        HStack(spacing: 6) {
                            Image(systemName: asset.assetClass == .crypto ? "bitcoinsign.circle" : "building.columns")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(asset.symbol)
                                .font(.system(.caption, design: appFont).weight(.bold))
                                .foregroundStyle(Color.appPrimary)
                            Text(formattedPercent(asset.changePercent))
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                .foregroundStyle(asset.changePercent >= 0 ? positiveColor : negativeColor)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                        .overlay {
                            if colorSchemeContrast == .increased {
                                Capsule().strokeBorder(SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast), lineWidth: 1)
                            }
                        }
                    }

                    Button {
                        showAddTickerAlert = true
                    } label: {
                        Label("Add", systemImage: "plus")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, horizontalPadding: 10, verticalPadding: 6, minHeight: 30, useAccentText: true))
                }
            }
        }
        .padding(16)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            if colorSchemeContrast == .increased {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast), lineWidth: 1.25)
            }
        }
        .task {
            if marketService.seriesBySymbol.isEmpty {
                await marketService.refreshWatchlist()
            }
        }
        .sheet(isPresented: $showMarketsDetailSheet) {
            MarketsWatchlistDetailSheet()
                .environmentObject(appearance)
        }
        .alert("Add Ticker to Watchlist", isPresented: $showAddTickerAlert) {
            TextField("Symbol (e.g. AAPL, NVDA, BTC, SOL)", text: $customTickerInput)
                .textInputAutocapitalization(.characters)
            Button("Add") {
                marketService.addSymbol(customTickerInput)
                customTickerInput = ""
            }
            Button("Cancel", role: .cancel) {
                customTickerInput = ""
            }
        } message: {
            Text("Track Stock Exchange (NASDAQ/NYSE) equities alongside Crypto spot markets in one unified view.")
        }
    }

    private func formattedPercent(_ value: Double) -> String {
        let sign = value >= 0 ? "+" : ""
        let prefix = differentiateWithoutColor ? (value >= 0 ? "▲ " : "▼ ") : ""
        return String(format: "%@%@%.2f%%", prefix, sign, value)
    }
}

struct MarketsWatchlistDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance
    @State private var marketService = MarketDataService.shared
    @State private var searchText = ""

    private var filteredCatalog: [MarketCatalogItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return MarketDataService.catalog }
        return MarketDataService.catalog.filter {
            $0.symbol.lowercased().contains(query) || $0.name.lowercased().contains(query)
        }
    }

    var body: some View {
        let appFont = appearance.getAppFont()

        NavigationStack {
            List {
                Section("Watchlist Comparison") {
                    UnifiedWatchlistCardView()
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                }

                let stockSeries = marketService.orderedWatchlistSeries.filter { $0.assetClass == .stock }
                if !stockSeries.isEmpty {
                    Section("Stock Exchanges (NASDAQ / NYSE)") {
                        ForEach(stockSeries) { item in
                            MarketAssetRow(series: item, appFont: appFont)
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                marketService.removeSymbol(stockSeries[index].symbol)
                            }
                        }
                    }
                }

                let cryptoSeries = marketService.orderedWatchlistSeries.filter { $0.assetClass == .crypto }
                if !cryptoSeries.isEmpty {
                    Section("Crypto Spot Markets") {
                        ForEach(cryptoSeries) { item in
                            MarketAssetRow(series: item, appFont: appFont)
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                marketService.removeSymbol(cryptoSeries[index].symbol)
                            }
                        }
                    }
                }

                Section("Quick Add Tickers") {
                    ForEach(filteredCatalog) { entry in
                        let inWatchlist = marketService.watchlistSymbols.contains(entry.symbol)
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(entry.symbol) · \(entry.name)")
                                    .font(.system(.subheadline, design: appFont).weight(.semibold))
                                Text(entry.exchange)
                                    .font(.system(.caption2, design: appFont))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                if inWatchlist {
                                    marketService.removeSymbol(entry.symbol)
                                } else {
                                    marketService.addSymbol(entry.symbol)
                                }
                            } label: {
                                Image(systemName: inWatchlist ? "checkmark.circle.fill" : "plus.circle")
                                    .foregroundStyle(
                                        inWatchlist
                                            ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                                            : SaltAccessiblePalette.accessibleAccentText(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Filter stocks & crypto")
            .navigationTitle("Stock & Crypto Markets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct MarketAssetRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    let series: MarketAssetSeries
    let appFont: Font.Design

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(series.symbol)
                        .font(.system(.body, design: appFont).weight(.bold))
                    Text(series.exchange)
                        .font(.system(size: 10, weight: .semibold, design: appFont))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .saltAdaptiveMaterial(.thinMaterial, in: Capsule())
                }
                Text(series.name)
                    .font(.system(.caption, design: appFont))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(series.currentPrice, format: .currency(code: "USD"))
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                let sign = series.changePercent >= 0 ? "+" : ""
                let arrow = differentiateWithoutColor ? (series.changePercent >= 0 ? "▲ " : "▼ ") : ""
                Text(String(format: "%@%@%.2f%%", arrow, sign, series.changePercent))
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(
                        series.changePercent >= 0
                            ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                            : SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast)
                    )
            }
        }
    }
}
