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

struct HomeEcosystemOverviewSection: View {
    @EnvironmentObject private var wallet: Wallet
    @EnvironmentObject private var appearance: Appearance

    @State private var bitcoinService = BitcoinWalletService.shared
    @State private var cashuService = CashuWalletService.shared
    @State private var statusCoordinator = RealtimeStatusCoordinator.shared

    @State private var showWriteCheckSheet = false
    @State private var showMoneyOrderSheet = false
    @State private var showConfigurePayCardSheet = false

    var body: some View {
        let appFont = appearance.getAppFont()
        let accent = appearance.getAppColor()

        VStack(spacing: 16) {
            if let banner = statusCoordinator.latestEventBanner {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.horizontal.circle.fill")
                        .foregroundStyle(accent)
                    Text(banner)
                        .font(.system(.caption, design: appFont).weight(.semibold))
                    Spacer()
                    Button("Dismiss") {
                        statusCoordinator.latestEventBanner = nil
                    }
                    .font(.system(.caption2, design: appFont))
                }
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            UnifiedWatchlistCardView()
                .environmentObject(appearance)

            multiRailQuickActionsCard(appFont: appFont, accent: accent)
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
    }

    @ViewBuilder
    private func multiRailQuickActionsCard(appFont: Font.Design, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bitcoin & Cashu NTAG215")
                .font(.system(.headline, design: appFont).weight(.bold))

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Bitcoin", systemImage: "bitcoinsign.circle.fill")
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("\(bitcoinService.balance.totalSats) sats")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                    Text(bitcoinService.selectedNetwork.displayName)
                        .font(.system(.caption2, design: appFont))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Label("Cashu eCash", systemImage: "wave.3.right.circle.fill")
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .foregroundStyle(accent)
                    Text("\(cashuService.totalBalanceSats) sats")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                    Text("NTAG215 Money Orders")
                        .font(.system(.caption2, design: appFont))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            HStack(spacing: 10) {
                Button {
                    showWriteCheckSheet = true
                } label: {
                    Label("Write eCash Check", systemImage: "signature")
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .clipShape(Capsule())

                Button {
                    showMoneyOrderSheet = true
                } label: {
                    Label("Tap Money Order", systemImage: "sensor.tag.radiowaves.forward.fill")
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.bordered)
                .clipShape(Capsule())
            }

            Button {
                showConfigurePayCardSheet = true
            } label: {
                Label("Configure Multi-Address Pay Card (NTAG215)", systemImage: "creditcard.and.123")
                    .font(.system(.caption, design: appFont).weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
            }
            .buttonStyle(.bordered)
            .clipShape(Capsule())
        }
        .padding(16)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }
}
