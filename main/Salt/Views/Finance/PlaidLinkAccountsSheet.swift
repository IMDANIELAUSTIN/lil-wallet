//
//  PlaidLinkAccountsSheet.swift
//  Salt
//
//  Security-first Traditional Finance (Plaid) account linking sheet supporting
//  Hosted Plaid Link via Salt's zero-secret Worker and instant Plaid Sandbox previews.
//

import SwiftUI

struct PlaidLinkAccountsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance

    @State private var plaidService = PlaidPortfolioService.shared

    var body: some View {
        let appFont = appearance.getAppFont()
        let appColor = appearance.currentAppColor

        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Read-Only Plaid Aggregation", systemImage: "lock.shield.fill")
                            .font(.system(.headline, design: appFont).weight(.bold))
                            .foregroundStyle(Color.appPrimary)

                        Text("Connect checking, savings, and brokerage accounts securely through Plaid. Access tokens stay encrypted on Salt's Cloudflare Worker—never on your device.")
                            .font(.system(.footnote, design: appFont))
                            .foregroundStyle(.secondary)

                        Button {
                            Task {
                                await plaidService.launchHostedPlaidLink()
                            }
                        } label: {
                            if plaidService.isSyncing {
                                ProgressView()
                            } else {
                                Label("Connect Bank or Brokerage via Plaid", systemImage: "building.columns.fill")
                                    .font(.system(.subheadline, design: appFont).weight(.semibold))
                            }
                        }
                        .buttonStyle(SaltProminentButtonStyle(appColor: appColor, fullWidth: true))
                        .disabled(plaidService.isSyncing)
                    }
                    .padding(.vertical, 6)
                }

                if let msg = plaidService.statusMessage {
                    Section {
                        Text(msg)
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(SaltAccessiblePalette.infoText(scheme: colorScheme, contrast: colorSchemeContrast))
                    }
                }

                Section("Plaid Sandbox Preview") {
                    ForEach(PlaidSandboxPreset.allCases) { preset in
                        let isLinked = plaidService.institutions.contains { $0.name == preset.rawValue }
                        Button {
                            OrchardMotion.HapticStyle.selection.fire()
                            plaidService.connectSandboxPreview(preset)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.rawValue)
                                        .font(.system(.subheadline, design: appFont).weight(.semibold))
                                        .foregroundStyle(Color.appPrimary)
                                    Text("Plaid Sandbox · Instant Abstracted Net Worth preview")
                                        .font(.system(.caption2, design: appFont))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: isLinked ? "checkmark.circle.fill" : "plus.circle")
                                    .foregroundStyle(isLinked ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast) : appearance.getAppColor())
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !plaidService.institutions.isEmpty {
                    Section("Linked Institutions") {
                        ForEach(plaidService.institutions) { inst in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(inst.name)
                                        .font(.system(.subheadline, design: appFont).weight(.semibold))
                                    Text(inst.isSandbox ? "Plaid Sandbox" : "Live Plaid")
                                        .font(.system(.caption2, design: appFont))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Remove", role: .destructive) {
                                    Task {
                                        await plaidService.disconnectInstitution(id: inst.id)
                                    }
                                }
                                .font(.system(.caption, design: appFont).weight(.semibold))
                            }
                        }
                    }

                    Section("Synced Accounts (\(String(format: "$%.2f", plaidService.totalTradFiUSD)))") {
                        ForEach(plaidService.accounts) { acc in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(acc.name)\(acc.mask.map { " ••\($0)" } ?? "")")
                                        .font(.system(.subheadline, design: appFont).weight(.medium))
                                    Text("\(acc.institutionName) · \(acc.type.displayName)")
                                        .font(.system(.caption2, design: appFont))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(String(format: "$%.2f", acc.balanceUSD))
                                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Traditional Finance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(.body, design: appFont).weight(.semibold))
                }
            }
        }
        .fontDesign(appFont)
    }
}
