//
//  HomeEcosystemOverviewSection.swift
//  Salt
//
//  Modular Home tab cards rendered beneath the primary WalletSegmentedControl on CoinsView:
//  1. Live/Pending Idempotent Transfer Banner (driven by Webhooks / DO WebSocket / APNs)
//  2. Chain-Abstracted Unified Stablecoin Balance Card (Receive / Send / Bridge / Swap / Earn / Borrow)
//  3. Unified Stock Exchange & Crypto Market Watchlist Chart
//  4. Cashu eCash & Bitcoin Vault Summary with NTAG215 "Write Check" & "Claim Money Order" triggers
//

import SwiftUI
import TipKit

struct HomeEcosystemOverviewSection: View {
    @EnvironmentObject private var wallet: Wallet
    @EnvironmentObject private var appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var bitcoinService = BitcoinWalletService.shared
    @State private var cashuService = CashuWalletService.shared
    @State private var statusCoordinator = RealtimeStatusCoordinator.shared

    @State private var showWriteCheckSheet = false
    @State private var showMoneyOrderSheet = false
    @State private var showConfigurePayCardSheet = false
    @State private var showBitcoinVaultSheet = false
    @State private var tipCoordinator = SaltTipCoordinator.shared
    private let watchlistMarketsTip = WatchlistMarketsTip()
    private let multiRailVaultTip = MultiRailVaultTip()

    var body: some View {
        let appFont = appearance.getAppFont()
        let appColor = appearance.currentAppColor
        let accentText = SaltAccessiblePalette.accessibleAccentText(
            for: appColor,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )

        VStack(spacing: 16) {
            if let banner = statusCoordinator.latestEventBanner {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.horizontal.circle.fill")
                        .foregroundStyle(accentText)
                    Text(banner)
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .foregroundStyle(Color.appPrimary)
                    Spacer()
                    Button("Dismiss") {
                        statusCoordinator.latestEventBanner = nil
                    }
                    .font(.system(.caption2, design: appFont).weight(.semibold))
                    .foregroundStyle(accentText)
                }
                .padding(12)
                .saltAdaptiveMaterial(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            UnifiedWatchlistCardView()
                .environmentObject(appearance)
                .popoverTip(watchlistMarketsTip, arrowEdge: .top) { action in
                    if action.id == "learn-more" {
                        tipCoordinator.openLesson(id: "asset-classes-utility", fromTourStep: 3)
                    } else {
                        watchlistMarketsTip.invalidate(reason: .actionPerformed)
                        tipCoordinator.advanceTour(from: 3)
                    }
                }

            multiRailQuickActionsCard(appFont: appFont, appColor: appColor, accentText: accentText)
                .popoverTip(multiRailVaultTip, arrowEdge: .top) { action in
                    if action.id == "learn-more" {
                        tipCoordinator.openLesson(id: "sovereign-security-ecash", fromTourStep: 4)
                    } else {
                        multiRailVaultTip.invalidate(reason: .actionPerformed)
                        tipCoordinator.advanceTour(from: 4)
                    }
                }
        }
        .task {
            await statusCoordinator.refreshOutbox()
        }
        .sheet(isPresented: $showWriteCheckSheet) {
            WriteECashCheckSheet()
                .environmentObject(appearance)
        }
        .sheet(isPresented: $showMoneyOrderSheet) {
            ReceiveECashMoneyOrderSheet()
                .environmentObject(appearance)
        }
        .sheet(isPresented: $showConfigurePayCardSheet) {
            ConfigurePayCardSheet()
                .environmentObject(wallet)
                .environmentObject(appearance)
        }
        .sheet(isPresented: $showBitcoinVaultSheet) {
            BitcoinVaultDetailSheet()
                .environmentObject(appearance)
        }
    }

    @ViewBuilder
    private func multiRailQuickActionsCard(appFont: Font.Design, appColor: AppColor, accentText: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bitcoin & Cashu NTAG215")
                .font(.system(.headline, design: appFont).weight(.bold))
                .foregroundStyle(Color.appPrimary)

            HStack(spacing: 12) {
                Button {
                    showBitcoinVaultSheet = true
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Label("Bitcoin", systemImage: "bitcoinsign.circle.fill")
                                .font(.system(.caption, design: appFont).weight(.semibold))
                                .foregroundStyle(SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast))
                            Spacer()
                            if bitcoinService.isSyncing {
                                ProgressView()
                                    .controlSize(.mini)
                            }
                        }
                        Text("\(bitcoinService.balance.totalSats) sats")
                            .font(.system(.subheadline, design: .rounded).weight(.bold))
                            .foregroundStyle(Color.appPrimary)
                        Text(bitcoinService.hasSovereignWallet ? bitcoinService.selectedScriptStandard.shortBadge : bitcoinService.selectedNetwork.displayName)
                            .font(.system(.caption2, design: appFont))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        if colorSchemeContrast == .increased {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast), lineWidth: 1)
                        }
                    }
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 4) {
                    Label("Cashu eCash", systemImage: "wave.3.right.circle.fill")
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .foregroundStyle(accentText)
                    Text("\(cashuService.totalBalanceSats) sats")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .foregroundStyle(Color.appPrimary)
                    Text("NTAG215 Money Orders")
                        .font(.system(.caption2, design: appFont))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    if colorSchemeContrast == .increased {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast), lineWidth: 1)
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    showWriteCheckSheet = true
                } label: {
                    Label("Write eCash Check", systemImage: "signature")
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appColor, horizontalPadding: 12, verticalPadding: 10, minHeight: 42, fullWidth: true))

                Button {
                    showMoneyOrderSheet = true
                } label: {
                    Label("Tap Money Order", systemImage: "sensor.tag.radiowaves.forward.fill")
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, horizontalPadding: 12, verticalPadding: 10, minHeight: 42, fullWidth: true))
            }

            Button {
                showConfigurePayCardSheet = true
            } label: {
                Label("Configure Multi-Address Pay Card (NTAG215)", systemImage: "creditcard.and.123")
                    .font(.system(.caption, design: appFont).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, horizontalPadding: 12, verticalPadding: 10, minHeight: 42, fullWidth: true))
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
    }
}
