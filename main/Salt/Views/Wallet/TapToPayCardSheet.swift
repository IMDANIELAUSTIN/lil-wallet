//
//  TapToPayCardSheet.swift
//  Salt
//
//  Automatically opened when an iPhone taps a configured Salt NTAG215 Multi-Address Card.
//  Prefills the recipient's addresses, filters selectable networks strictly to those on the card,
//  requires Face ID / Touch ID / Passcode (`LAContext`) before signing & broadcasting,
//  and presents a full-screen confirmation receipt with live webhook/DO/APNs updates.
//

import SwiftUI

struct CardPaymentReceipt: Identifiable, Equatable, Sendable {
    let id = UUID()
    let idempotencyKey: UUID
    let network: SaltCardSupportedNetwork
    let recipientLabel: String
    let recipientAddress: String
    let amountDisplay: String
    var statusText: String
    var chainTxHash: String?
    let timestamp: Date
}

struct TapToPayCardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var wallet: Wallet
    @EnvironmentObject private var appearance: Appearance

    let cardPayload: MultiAddressPayCardPayload

    @State private var contactsStore = ContactBookStore.shared
    @State private var btcService = BitcoinWalletService.shared
    @State private var ethService = EthereumWalletService.shared
    @State private var stablecoinService = UnifiedStablecoinService.shared
    @State private var cashuService = CashuWalletService.shared

    @State private var selectedNetwork: SaltCardSupportedNetwork
    @State private var amountText: String = ""
    @State private var selectedBitcoinFee: BitcoinFeeSelection = BitcoinFeeSelection.presets[1]
    @State private var gasSponsoredUSDC: Bool = true
    @State private var isAuthorizingOrSending: Bool = false
    @State private var errorMessage: String?
    @State private var confirmedReceipt: CardPaymentReceipt?

    init(cardPayload: MultiAddressPayCardPayload) {
        self.cardPayload = cardPayload
        let defaultNet = cardPayload.orderedNetworks.first(where: \.isBroadcastSupportedToday)
            ?? cardPayload.orderedNetworks.first
            ?? .baseUSDC
        _selectedNetwork = State(initialValue: defaultNet)
    }

    private var matchedTrustedContact: TrustedContact? {
        if let p2pk = cardPayload.cashuP2PKPubkeyHex,
           let byKey = contactsStore.contact(matchingPubkeyHex: p2pk) {
            return byKey
        }
        if let evm = cardPayload.evmAddress {
            return contactsStore.contacts.first {
                $0.evmAddress?.caseInsensitiveCompare(evm) == .orderedSame
            }
        }
        return nil
    }

    private var activeEVMAddress: String {
        let watched = wallet.currentWalletAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        return watched.isEmpty ? (ethService.sovereignAddress ?? "") : watched
    }

    private var amountUnitLabel: String {
        switch selectedNetwork {
        case .bitcoin, .cashuECash: return "sats"
        case .ethereum: return "ETH"
        case .baseUSDC: return "USDC"
        case .polygonMatic: return "MATIC"
        case .solana: return "SOL"
        case .xrp: return "XRP"
        }
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let accent = appearance.getAppColor()
        let recipientAddr = cardPayload.recipientAddress(for: selectedNetwork) ?? ""

        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "wave.3.right.circle.fill")
                                .font(.title2)
                                .foregroundStyle(SaltAccessiblePalette.accessibleAccentText(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(matchedTrustedContact?.displayName ?? (cardPayload.label.isEmpty ? "Salt Pay Card" : cardPayload.label))
                                    .font(.system(.headline, design: appFont).weight(.bold))

                                Text(matchedTrustedContact != nil ? "Verified Contact Book Recipient" : "Tap-to-Pay Physical NFC Card")
                                    .font(.system(.caption, design: appFont))
                                    .foregroundStyle(
                                        matchedTrustedContact != nil
                                            ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                                            : .secondary
                                    )
                            }
                            Spacer()
                        }

                        if !recipientAddr.isEmpty {
                            Text(recipientAddr)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Recipient Attached to Card")
                }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(cardPayload.orderedNetworks) { net in
                                let isSelected = selectedNetwork == net
                                Button {
                                    selectedNetwork = net
                                    errorMessage = nil
                                } label: {
                                    Label(net.shortBadge, systemImage: net.symbolImage)
                                        .font(.system(.caption, design: appFont).weight(.semibold))
                                }
                                .buttonStyle(SaltSelectableChipButtonStyle(isSelected: isSelected, appColor: appearance.currentAppColor))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("Supported Networks on This Card")
                }

                if selectedNetwork.isBroadcastSupportedToday {
                    amountAndRailOptionsSection(appFont: appFont, accent: accent)
                } else {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("\(selectedNetwork.displayName) Broadcast Coming Soon", systemImage: "clock.badge.checkmark")
                                .font(.system(.subheadline, design: appFont).weight(.semibold))
                                .foregroundStyle(SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast))
                            Text("This card already stores the recipient's \(selectedNetwork.shortBadge) address. Copy it below to pay from an external wallet until native \(selectedNetwork.shortBadge) signing launches in Salt.")
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(.secondary)
                            if !recipientAddr.isEmpty {
                                Button {
                                    UIPasteboard.general.string = recipientAddr
                                } label: {
                                    Label("Copy \(selectedNetwork.shortBadge) Address", systemImage: "doc.on.doc")
                                        .font(.system(.caption, design: appFont).weight(.semibold))
                                }
                                .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast))
                    }
                }

                if selectedNetwork.isBroadcastSupportedToday {
                    Section {
                        SlideToConfirmSlider(
                            title: "Slide & Authenticate to Pay",
                            confirmedTitle: isAuthorizingOrSending ? "Signing & Broadcasting…" : "Sent",
                            tint: accent,
                            appColor: appearance.currentAppColor,
                            isDisabled: isAuthorizingOrSending || amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                            isProcessing: isAuthorizingOrSending
                        ) {
                            authenticateAndSend()
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                        .listRowBackground(Color.clear)
                    } footer: {
                        Text("Requires Face ID / Touch ID / Device Passcode before signing on-device.")
                    }
                }
            }
            .navigationTitle("Pay Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fullScreenCover(item: $confirmedReceipt) { receipt in
                PaymentConfirmationFullScreenView(receipt: receipt) {
                    confirmedReceipt = nil
                    dismiss()
                }
                .environmentObject(appearance)
            }
        }
    }

    @ViewBuilder
    private func amountAndRailOptionsSection(appFont: Font.Design, accent: Color) -> some View {
        Section {
            HStack {
                TextField("0", text: $amountText)
                    .keyboardType(selectedNetwork == .bitcoin || selectedNetwork == .cashuECash ? .numberPad : .decimalPad)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                Spacer()
                Text(amountUnitLabel)
                    .font(.system(.headline, design: appFont))
                    .foregroundStyle(.secondary)
            }

            if selectedNetwork == .bitcoin {
                Picker("Miner Fee", selection: $selectedBitcoinFee) {
                    ForEach(BitcoinFeeSelection.presets) { preset in
                        Text("\(preset.label) · \(Int(preset.satPerVByte)) sat/vB").tag(preset)
                    }
                }
                .font(.system(.caption, design: appFont))
            } else if selectedNetwork == .baseUSDC {
                Toggle("Gas Sponsored via Circle Paymaster", isOn: $gasSponsoredUSDC)
                    .font(.system(.subheadline, design: appFont))
            }
        } header: {
            Text("Payment Amount (\(selectedNetwork.displayName))")
        }
    }

    private func authenticateAndSend() {
        let cleanAmount = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAmount.isEmpty else { return }
        errorMessage = nil
        isAuthorizingOrSending = true

        let recipientName = matchedTrustedContact?.displayName
            ?? (cardPayload.label.isEmpty ? "Card Recipient" : cardPayload.label)
        let recipientAddr = cardPayload.recipientAddress(for: selectedNetwork) ?? ""

        Task {
            do {
                try await BiometricSpendAuthorizer.authorizeIfRequired(
                    action: .payment,
                    reason: "Authorize sending \(cleanAmount) \(amountUnitLabel) on \(selectedNetwork.displayName) to \(recipientName)."
                )

                switch selectedNetwork {
                case .bitcoin:
                    guard let sats = UInt64(cleanAmount), sats > 0 else {
                        throw BitcoinWalletError.insufficientFunds
                    }
                    let intent = try await btcService.sendBitcoin(
                        to: recipientAddr,
                        amountSats: sats,
                        feeRate: selectedBitcoinFee.satPerVByte
                    )
                    confirmedReceipt = CardPaymentReceipt(
                        idempotencyKey: intent.idempotencyKey,
                        network: .bitcoin,
                        recipientLabel: recipientName,
                        recipientAddress: recipientAddr,
                        amountDisplay: "\(sats) sats",
                        statusText: "Broadcasted to \(btcService.selectedNetwork.displayName)",
                        chainTxHash: intent.chainTxHash,
                        timestamp: Date()
                    )

                case .ethereum:
                    let chain: EthereumChainNetwork = SaltBackendConfig.networkEnvironment == .mainnet ? .mainnet : .sepolia
                    let intent = try await ethService.signAndBroadcastNativeETH(
                        to: recipientAddr,
                        amountETHDecimal: cleanAmount,
                        chain: chain,
                        activeAddress: activeEVMAddress
                    )
                    confirmedReceipt = CardPaymentReceipt(
                        idempotencyKey: intent.idempotencyKey,
                        network: .ethereum,
                        recipientLabel: recipientName,
                        recipientAddress: recipientAddr,
                        amountDisplay: "\(cleanAmount) ETH",
                        statusText: "Submitted via Salt EVM Relay",
                        chainTxHash: intent.chainTxHash,
                        timestamp: Date()
                    )

                case .baseUSDC:
                    guard ethService.custodyKind(for: activeEVMAddress) == .sovereign else {
                        throw EthereumWalletError.watchOnlyCannotSign
                    }
                    let env = SaltBackendConfig.networkEnvironment
                    let intent = await stablecoinService.submitOperation(
                        action: .send,
                        asset: "USDC",
                        amount: cleanAmount,
                        sourceChain: env == .mainnet ? "Base" : "Base Sepolia",
                        destinationChain: env == .mainnet ? "Base" : "Base Sepolia",
                        sourceAddress: activeEVMAddress,
                        destinationAddress: recipientAddr,
                        gasSponsored: gasSponsoredUSDC,
                        environment: env
                    )
                    confirmedReceipt = CardPaymentReceipt(
                        idempotencyKey: intent.idempotencyKey,
                        network: .baseUSDC,
                        recipientLabel: recipientName,
                        recipientAddress: recipientAddr,
                        amountDisplay: "\(cleanAmount) USDC",
                        statusText: gasSponsoredUSDC ? "Gas-Sponsored Base USDC Initiated" : "Base USDC Initiated",
                        chainTxHash: intent.chainTxHash,
                        timestamp: Date()
                    )

                case .cashuECash:
                    guard let sats = UInt64(cleanAmount), sats > 0 else {
                        throw CashuWalletError.invalidTokenOrMint
                    }
                    let targetKey = cardPayload.cashuP2PKPubkeyHex ?? cashuService.ownReceivingPubkeyHex ?? ""
                    guard !targetKey.isEmpty else {
                        throw CashuWalletError.invalidTokenOrMint
                    }
                    let tempContact = TrustedContact(
                        id: UUID(),
                        displayName: recipientName,
                        pubkeyHex: targetKey,
                        evmAddress: cardPayload.evmAddress,
                        preferredMintURL: cardPayload.cashuMintURL,
                        note: "NFC Pay Card",
                        createdAt: Date()
                    )
                    let envelope = try await cashuService.prepareLockedECashCheck(
                        contact: tempContact,
                        amountSats: sats,
                        memo: "Salt Pay Card",
                        locktimeHours: 72,
                        allowTestnetHardwareDemo: SaltBackendConfig.networkEnvironment == .testnet,
                        requireDeviceAuth: false
                    )
                    confirmedReceipt = CardPaymentReceipt(
                        idempotencyKey: envelope.checkId,
                        network: .cashuECash,
                        recipientLabel: recipientName,
                        recipientAddress: cardPayload.cashuMintURL ?? cashuService.activeMintURL,
                        amountDisplay: "\(sats) sats",
                        statusText: "P2PK eCash Check Prepared",
                        chainTxHash: envelope.checkId.uuidString.lowercased(),
                        timestamp: Date()
                    )

                case .polygonMatic, .solana, .xrp:
                    break
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isAuthorizingOrSending = false
        }
    }
}

struct PaymentConfirmationFullScreenView: View {
    @EnvironmentObject private var appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var statusCoordinator = RealtimeStatusCoordinator.shared
    @State private var showPulse = false

    let receipt: CardPaymentReceipt
    let onDone: () -> Void

    private var liveIntent: PendingOperationIntent? {
        statusCoordinator.pendingIntents.first { $0.idempotencyKey == receipt.idempotencyKey }
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let appColor = appearance.currentAppColor
        let positiveColor = SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
        let accentText = SaltAccessiblePalette.accessibleAccentText(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)

        VStack(spacing: 24) {
            Spacer()

            ZStack {
                Circle()
                    .fill(positiveColor.opacity(0.14))
                    .frame(width: 112, height: 112)
                    .scaleEffect(showPulse && !reduceMotion ? 1.06 : 0.94)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 76))
                    .foregroundStyle(positiveColor)
            }
            .onAppear {
                OrchardMotion.HapticStyle.success.fire()
                if !reduceMotion {
                    withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                        showPulse = true
                    }
                }
            }

            VStack(spacing: 6) {
                Text("Payment Sent")
                    .font(.system(.title2, design: appFont).weight(.bold))
                Text(receipt.amountDisplay)
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                Text("to \(receipt.recipientLabel) · \(receipt.network.displayName)")
                    .font(.system(.subheadline, design: appFont))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Live Status")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(liveIntent?.state.rawValue.capitalized ?? receipt.statusText)
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .foregroundStyle(liveIntent?.state == .confirmed ? positiveColor : accentText)
                }

                if let hash = liveIntent?.chainTxHash ?? receipt.chainTxHash {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Transaction / Check ID")
                            .font(.system(.caption2, design: appFont))
                            .foregroundStyle(.secondary)
                        Text(hash)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }

                Divider()
                HStack {
                    Text("Idempotency UUID")
                        .font(.system(.caption2, design: appFont))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(receipt.idempotencyKey.uuidString.prefix(12)) + "…")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(18)
            .saltAdaptiveMaterial(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 24)

            Spacer()

            VStack(spacing: 12) {
                if let hash = liveIntent?.chainTxHash ?? receipt.chainTxHash {
                    ShareLink(item: "Paid \(receipt.amountDisplay) to \(receipt.recipientLabel) (\(receipt.network.displayName)) · Ref: \(hash)") {
                        Label("Share Receipt", systemImage: "square.and.arrow.up")
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, minHeight: 46, fullWidth: true))
                }

                Button {
                    onDone()
                } label: {
                    Text("Done")
                        .font(.system(.headline, design: appFont).weight(.semibold))
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appColor, minHeight: 50, fullWidth: true))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }
}
