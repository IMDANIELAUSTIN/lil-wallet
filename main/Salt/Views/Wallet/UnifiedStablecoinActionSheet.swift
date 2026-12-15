//
//  UnifiedStablecoinActionSheet.swift
//  Salt
//
//  Unified chain-abstracted Stablecoin sheet supporting Receive, Send, Bridge, Swap,
//  Earn, and Borrow with integrated Paymaster gas sponsorship and UUID idempotent retries.
//

import SwiftUI

struct UnifiedStablecoinActionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var wallet: Wallet
    @EnvironmentObject private var appearance: Appearance

    @State private var stablecoinService = UnifiedStablecoinService.shared
    @State private var ethereumService = EthereumWalletService.shared
    @State private var statusCoordinator = RealtimeStatusCoordinator.shared

    @State private var selectedAction: StablecoinRailAction
    @State private var assetSymbol: String = "USDC"
    @State private var amountText: String = "10.00"
    @State private var sourceChain: String = "Arc Testnet"
    @State private var destinationChain: String = "Base Sepolia"
    @State private var destinationAddress: String = ""
    @State private var gasSponsored: Bool = true
    @State private var isSubmitting: Bool = false

    private var networkEnv: SaltNetworkEnvironment {
        SaltBackendConfig.networkEnvironment
    }

    private var availableChains: [String] {
        switch networkEnv {
        case .testnet:
            return ["Arc Testnet", "Ethereum Sepolia", "Base Sepolia", "Arbitrum Sepolia"]
        case .mainnet:
            return ["Arc Mainnet", "Ethereum", "Base", "Arbitrum"]
        }
    }

    private var activeAddress: String {
        let watched = wallet.currentWalletAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if !watched.isEmpty { return watched }
        return ethereumService.sovereignAddress ?? ""
    }

    private var isWatchOnlyActive: Bool {
        guard !activeAddress.isEmpty else { return true }
        return ethereumService.custodyKind(for: activeAddress) == .watchOnly
    }

    private var portfolioSummary: UnifiedPortfolioSummary {
        PortfolioBalanceAggregator.summarize(
            tokens: wallet.tokens,
            unifiedBalance: stablecoinService.unifiedBalance,
            bitcoinSats: BitcoinWalletService.shared.balance.totalSats,
            cashuSats: CashuWalletService.shared.totalBalanceSats,
            btcPriceUSD: MarketDataService.shared.seriesBySymbol["BTC"]?.currentPrice,
            environment: networkEnv
        )
    }

    init(initialAction: StablecoinRailAction = .send) {
        _selectedAction = State(initialValue: initialAction)
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let accent = appearance.getAppColor()

        NavigationStack {
            Form {
                unifiedBalanceHeaderSection(appFont: appFont, accent: accent)
                actionPickerSection(appFont: appFont, accent: accent)

                if selectedAction == .receive {
                    receiveSection(appFont: appFont)
                } else {
                    operationFormSection(appFont: appFont, accent: accent)
                }

                if !statusCoordinator.pendingIntents.isEmpty {
                    outboxRetrySection(appFont: appFont, accent: accent)
                }
            }
            .navigationTitle("Unified Stablecoins")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                if !availableChains.contains(sourceChain) {
                    sourceChain = availableChains.first ?? "Arc Testnet"
                }
                if !availableChains.contains(destinationChain) {
                    destinationChain = availableChains.dropFirst().first ?? sourceChain
                }
                await stablecoinService.refreshUnifiedBalance(
                    address: activeAddress,
                    environment: networkEnv
                )
                await statusCoordinator.refreshOutbox()
            }
        }
    }

    @ViewBuilder
    private func unifiedBalanceHeaderSection(appFont: Font.Design, accent: Color) -> some View {
        let summary = portfolioSummary
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Unified \(summary.unifiedAssetSymbol) Balance")
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if summary.gasSponsorshipAvailable {
                        Label("Gas Sponsored", systemImage: "fuelpump.slash.fill")
                            .font(.system(size: 11, weight: .semibold, design: appFont))
                            .foregroundStyle(.green)
                    }
                }

                Text(wallet.formatCurrency(value: summary.unifiedStablecoinUSD))
                    .font(.system(size: 32, weight: .bold, design: .rounded))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(summary.effectiveChainBreakdowns) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.chain)
                                    .font(.system(size: 10, weight: .semibold, design: appFont))
                                    .foregroundStyle(.secondary)
                                Text("$\(row.amount)")
                                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(networkEnv.displayName)
        }
    }

    @ViewBuilder
    private func actionPickerSection(appFont: Font.Design, accent: Color) -> some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(StablecoinRailAction.allCases) { action in
                        let isSelected = selectedAction == action
                        Button {
                            selectedAction = action
                        } label: {
                            Label(action.rawValue, systemImage: action.symbolName)
                                .font(.system(.caption, design: appFont).weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    isSelected ? accent : Color.primary.opacity(0.06),
                                    in: Capsule()
                                )
                                .foregroundStyle(isSelected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder
    private func receiveSection(appFont: Font.Design) -> some View {
        Section {
            if activeAddress.isEmpty {
                Text("Add a wallet or create a sovereign EVM account to display your unified USDC/EURC deposit QR.")
                    .font(.system(.caption, design: appFont))
                    .foregroundStyle(.secondary)
            } else {
                if let qr = QRCodeImageGenerator.generate(from: activeAddress, scale: 8) {
                    Image(uiImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 180)
                        .padding(.vertical, 6)
                }
                Text(activeAddress)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = activeAddress
                } label: {
                    Label("Copy Deposit Address", systemImage: "doc.on.doc")
                }
            }
        } header: {
            Text("Chain-Abstracted Deposit Address")
        } footer: {
            Text("Deposits on any supported chain aggregate into your Unified Balance automatically via Circle Gateway.")
        }
    }

    @ViewBuilder
    private func operationFormSection(appFont: Font.Design, accent: Color) -> some View {
        if isWatchOnlyActive {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Watch-Only Mode Active", systemImage: "eye.trianglebadge.exclamationmark")
                        .font(.system(.subheadline, design: appFont).weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("You are inspecting a watched Ethereum address. Create or switch to an on-device sovereign signing key to authorize \(selectedAction.rawValue.lowercased()) intents.")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)
                    Button {
                        Task {
                            _ = try? await ethereumService.createOrLoadSovereignAccount()
                        }
                    } label: {
                        Text(ethereumService.isWeb3SwiftLinked ? "Create Sovereign Signing Key" : "Requires `web3swift` Package")
                            .font(.system(.footnote, design: appFont).weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
            }
        }

        Section {
            Picker("Asset", selection: $assetSymbol) {
                Text("USDC").tag("USDC")
                Text("EURC").tag("EURC")
            }
            .pickerStyle(.segmented)

            HStack {
                TextField("0.00", text: $amountText)
                    .keyboardType(.decimalPad)
                    .font(.system(.title2, design: .rounded).weight(.bold))
                Text(assetSymbol)
                    .font(.system(.headline, design: appFont))
                    .foregroundStyle(.secondary)
            }

            Picker("Source Chain", selection: $sourceChain) {
                ForEach(availableChains, id: \.self) { Text($0).tag($0) }
            }

            if selectedAction == .bridge || selectedAction == .swap {
                Picker("Destination Chain", selection: $destinationChain) {
                    ForEach(availableChains, id: \.self) { Text($0).tag($0) }
                }
            }

            if selectedAction == .send || selectedAction == .bridge {
                TextField("Destination 0x Address (optional for self-bridge)", text: $destinationAddress)
                    .font(.system(.caption, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
            }

            Toggle("Sponsor Gas via Paymaster (USDC)", isOn: $gasSponsored)
                .font(.system(.subheadline, design: appFont))
        } header: {
            Text("\(selectedAction.rawValue) Parameters")
        }

        Section {
            Button {
                submitStablecoinOperation()
            } label: {
                HStack {
                    Spacer()
                    if isSubmitting {
                        ProgressView()
                    } else {
                        Text("\(selectedAction.rawValue) \(amountText) \(assetSymbol)")
                            .font(.system(.body, design: appFont).weight(.semibold))
                    }
                    Spacer()
                }
            }
            .disabled(isWatchOnlyActive || isSubmitting || activeAddress.isEmpty || amountText.isEmpty)
        } footer: {
            if let status = stablecoinService.lastStatusMessage {
                Text(status)
            } else {
                Text("Each tap generates one unique UUID idempotencyKey so flaky cellular drops never double-charge or double-sponsor gas.")
            }
        }
    }

    @ViewBuilder
    private func outboxRetrySection(appFont: Font.Design, accent: Color) -> some View {
        Section {
            ForEach(statusCoordinator.pendingIntents) { intent in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(intent.summaryTitle)
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                        Text("Key: \(intent.idempotencyKey.uuidString.prefix(8))… · \(intent.state.rawValue.capitalized)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !intent.isTerminal {
                        Button("Retry") {
                            Task {
                                await stablecoinService.dispatchExistingIntent(intent)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(accent)
                    } else if intent.state == .confirmed {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            }
        } header: {
            Text("Idempotent Outbox (Safe Retries)")
        }
    }

    private func submitStablecoinOperation() {
        isSubmitting = true
        let dest = destinationAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            _ = await stablecoinService.submitOperation(
                action: selectedAction,
                asset: assetSymbol,
                amount: amountText,
                sourceChain: sourceChain,
                destinationChain: (selectedAction == .bridge || selectedAction == .swap) ? destinationChain : nil,
                sourceAddress: activeAddress,
                destinationAddress: dest.isEmpty ? nil : dest,
                gasSponsored: gasSponsored,
                environment: networkEnv
            )
            isSubmitting = false
        }
    }
}
