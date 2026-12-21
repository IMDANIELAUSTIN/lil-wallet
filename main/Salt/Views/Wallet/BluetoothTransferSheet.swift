//
//  BluetoothTransferSheet.swift
//  Salt
//
//  Direct peer-to-peer Bluetooth LE & Local Wi-Fi P2P transfer interface built on
//  OrchardMesh. Enables offline-capable nearby transfers of Cashu eCash tokens
//  (P2PK-locked to peer or Unlocked Salt Cash Bearer, with optional Salt Exchange
//  Security Code), Bitcoin addresses, Ethereum addresses, and Cashu payment requests.
//

import SwiftUI
import OrchardMesh

enum BluetoothTransferTab: String, CaseIterable, Identifiable {
    case send = "Send Nearby"
    case receive = "Receive Nearby"

    var id: String { rawValue }
}

struct BluetoothTransferSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance

    @State private var selectedTab: BluetoothTransferTab
    @State private var selectedAsset: WalletAssetRail
    @State private var meshCoordinator = SaltMeshCoordinator.shared
    @State private var cashuService = CashuWalletService.shared
    @State private var btcService = BitcoinWalletService.shared
    @State private var ethService = EthereumWalletService.shared
    @State private var securityPrefs = SaltSecurityPreferences.shared
    @State private var autoRedeemMonitor = CashuAutoRedemptionMonitor.shared

    // Send tab state
    @State private var selectedPeerID: String?
    @State private var amountText: String = "256"
    @State private var memoText: String = ""
    @State private var preferP2PKLockToPeer: Bool = true
    @State private var enableSecurityCode: Bool = false
    @State private var securityCodeText: String = ""
    @State private var revealSecurityCode: Bool = false
    @State private var allowTestnetDemo: Bool = (SaltBackendConfig.networkEnvironment == .testnet)
    @State private var isSending: Bool = false
    @State private var activeTransferID: UUID?
    @State private var sliderResetToken = UUID()

    // Receive tab state
    @State private var securityCodeInputs: [UUID: String] = [:]
    @State private var acceptingTransferID: UUID?

    @State private var statusMessage: String?
    @State private var errorMessage: String?

    init(
        initialTab: BluetoothTransferTab = .send,
        prefilledAsset: WalletAssetRail = .ecash
    ) {
        _selectedTab = State(initialValue: initialTab)
        _selectedAsset = State(initialValue: prefilledAsset)
    }

    private var selectedPeer: MeshPeerDirectory.DiscoveredPeer? {
        if let selectedPeerID,
           let match = meshCoordinator.discoveredTransferPeers.first(where: { $0.peerID == selectedPeerID }) {
            return match
        }
        return meshCoordinator.discoveredTransferPeers.first
    }

    private var parsedSats: UInt64 {
        UInt64(amountText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    private var isSecurityCodeValidOrUnused: Bool {
        guard selectedAsset == .ecash, enableSecurityCode else { return true }
        let trimmed = securityCodeText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= SaltExchangeSecurityCodeCodec.minimumCodeLength
            && trimmed.count <= SaltExchangeSecurityCodeCodec.maximumCodeLength
    }

    private var activeEVMAddress: String {
        let watched = UserDefaults.standard.string(forKey: "currentWalletAddress")?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return watched.isEmpty ? (ethService.sovereignAddress ?? "") : watched
    }

    private var canSend: Bool {
        guard selectedPeer != nil, !isSending, isSecurityCodeValidOrUnused else { return false }
        switch selectedAsset {
        case .ecash:
            return parsedSats > 0
        case .bitcoin:
            return !btcService.currentReceiveAddress.isEmpty
        case .ethereum:
            return !activeEVMAddress.isEmpty
        }
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let accent = appearance.getAppColor()

        NavigationStack {
            VStack(spacing: 0) {
                Picker("Transfer Mode", selection: $selectedTab) {
                    ForEach(BluetoothTransferTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Form {
                    if selectedTab == .send {
                        sendNearbyContent(appFont: appFont, accent: accent)
                    } else {
                        receiveNearbyContent(appFont: appFont)
                    }

                    if let statusMessage {
                        Section {
                            Label(statusMessage, systemImage: "checkmark.circle.fill")
                                .font(.system(.caption, design: appFont).weight(.semibold))
                                .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                        }
                    }

                    if let errorMessage {
                        Section {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast))
                        }
                    }
                }
            }
            .navigationTitle("Bluetooth P2P Transfer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                await cashuService.loadVaultState()
                if cashuService.ownReceivingPubkeyHex == nil {
                    _ = try? await cashuService.ensureSovereignReceivingKeyIfPossible()
                }
                await meshCoordinator.beginDirectBluetoothTransferSession(
                    cashuP2PKPubkeyHex: cashuService.ownReceivingPubkeyHex
                )
            }
            .onDisappear {
                meshCoordinator.endDirectBluetoothTransferSession()
            }
        }
    }

    // MARK: - Send Nearby Tab

    @ViewBuilder
    private func sendNearbyContent(appFont: Font.Design, accent: Color) -> some View {
        Section {
            if meshCoordinator.discoveredTransferPeers.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scanning for Nearby Salt Devices…")
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                        Text("Ask the recipient to open Bluetooth P2P Transfer → Receive Nearby with Bluetooth enabled. Works 100% offline.")
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            } else {
                ForEach(meshCoordinator.discoveredTransferPeers) { peer in
                    let isSelected = selectedPeer?.peerID == peer.peerID
                    Button {
                        selectedPeerID = peer.peerID
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(
                                    isSelected
                                        ? SaltAccessiblePalette.accessibleAccentText(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast)
                                        : .secondary
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(peer.displayName ?? "Nearby Salt Device")
                                        .font(.system(.subheadline, design: appFont).weight(.semibold))
                                        .foregroundStyle(Color.appPrimary)
                                    if peer.cashuP2PKPubkeyHex != nil {
                                        Label("P2PK", systemImage: "lock.shield.fill")
                                            .font(.system(.caption2, design: appFont).weight(.bold))
                                            .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                                    }
                                }
                                Text(transportSubtitle(for: peer))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Nearby Discovered Devices")
        }

        Section {
            Picker("Asset", selection: $selectedAsset) {
                ForEach(WalletAssetRail.allCases) { rail in
                    Text(rail.rawValue).tag(rail)
                }
            }
            .pickerStyle(.segmented)

            switch selectedAsset {
            case .ecash:
                HStack {
                    TextField("0", text: $amountText)
                        .keyboardType(.numberPad)
                        .font(.system(size: 30, weight: .bold, design: appFont))
                    Spacer()
                    Text("sats")
                        .font(.system(.headline, design: appFont))
                        .foregroundStyle(.secondary)
                }

                TextField("Memo (optional)", text: $memoText)
                    .font(.system(.body, design: appFont))

                if selectedPeer?.cashuP2PKPubkeyHex != nil {
                    Toggle("Lock Proofs to Recipient's P2PK Key", isOn: $preferP2PKLockToPeer)
                        .font(.system(.subheadline, design: appFont))
                } else {
                    Label("Peer has not advertised a P2PK key yet — will send as Unlocked Salt Cash (Bearer).", systemImage: "banknote")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)
                }

                Toggle("Protect with Salt Exchange Security Code", isOn: $enableSecurityCode)
                    .font(.system(.subheadline, design: appFont))

                if enableSecurityCode {
                    HStack(spacing: 8) {
                        if revealSecurityCode {
                            TextField("Min 4 chars security code", text: $securityCodeText)
                                .font(.system(.body, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                        } else {
                            SecureField("Min 4 chars security code", text: $securityCodeText)
                                .font(.system(.body, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                        }
                        Button {
                            revealSecurityCode.toggle()
                        } label: {
                            Image(systemName: revealSecurityCode ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        securityCodeText = SaltExchangeSecurityCodeCodec.generateNumericCode(digits: 6)
                        revealSecurityCode = true
                    } label: {
                        Label("Generate 6-Digit Code", systemImage: "dice")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 10, verticalPadding: 6, minHeight: 32, useAccentText: true))
                }

                if SaltBackendConfig.networkEnvironment == .testnet {
                    Toggle("Allow Testnet Demo Proofs", isOn: $allowTestnetDemo)
                        .font(.system(.caption, design: appFont))
                }

            case .bitcoin:
                if btcService.currentReceiveAddress.isEmpty {
                    Text("Provision your Bitcoin Vault in Receive → Bitcoin first to share your Taproot/SegWit address over Bluetooth.")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Bitcoin Receive Address (\(btcService.selectedNetwork.displayName))")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                        Text(btcService.currentReceiveAddress)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

            case .ethereum:
                if activeEVMAddress.isEmpty {
                    Text("Add or create an Ethereum wallet first to share your 0x address over Bluetooth.")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Ethereum / Base USDC Address")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                        Text(activeEVMAddress)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Payload to Send")
        }

        if let activeTransferID, let state = meshCoordinator.outboundTransferStates[activeTransferID] {
            Section {
                Label(state.displayLabel, systemImage: "antenna.radiowaves.left.and.right")
                    .font(.system(.caption, design: appFont).weight(.semibold))
            } header: {
                Text("Live Bluetooth Delivery Status")
            }
        }

        Section {
            SlideToConfirmSlider(
                title: selectedAsset == .ecash
                    ? "Slide to Authenticate & Send over Bluetooth"
                    : "Slide to Authenticate & Share Address",
                confirmedTitle: isSending ? "Sending over Bluetooth…" : "Transmitted",
                tint: accent,
                appColor: appearance.currentAppColor,
                isDisabled: !canSend,
                isProcessing: isSending,
                resetToken: sliderResetToken
            ) {
                executeBluetoothSend()
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        } footer: {
            Text("Transmits directly peer-to-peer over Bluetooth LE / local Wi-Fi without needing internet. Delivery is confirmed via signed peer ACK.")
        }
    }

    // MARK: - Receive Nearby Tab

    @ViewBuilder
    private func receiveNearbyContent(appFont: Font.Design) -> some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.title2)
                    .foregroundStyle(SaltAccessiblePalette.accessibleAccentText(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Discoverable as \(meshCoordinator.localBluetoothDisplayAlias)")
                        .font(.system(.subheadline, design: appFont).weight(.bold))
                    Text("Connected nearby peers: \(meshCoordinator.connectedPeerCount) · \(autoRedeemMonitor.isNetworkOnline ? "Online" : "Offline (Holds Safely On-Device)")")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)
                    if let ownKey = cashuService.ownReceivingPubkeyHex {
                        Text("P2PK Key: \(String(ownKey.prefix(14)))…")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)

            TextField("Device Display Alias", text: Binding(
                get: { meshCoordinator.localBluetoothDisplayAlias },
                set: { meshCoordinator.localBluetoothDisplayAlias = $0 }
            ))
            .font(.system(.subheadline, design: appFont))
        } header: {
            Text("Your Nearby Bluetooth Presence")
        }

        Section {
            if meshCoordinator.pendingInboundBluetoothTransfers.isEmpty {
                ContentUnavailableView(
                    "Waiting for Nearby Transfers",
                    systemImage: "wave.3.left.circle",
                    description: Text("Keep this screen open while the sender selects your device to transmit eCash tokens or payment addresses over Bluetooth.")
                )
            } else {
                ForEach(meshCoordinator.pendingInboundBluetoothTransfers) { transfer in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(transfer.headlineSummary)
                                    .font(.system(.subheadline, design: appFont).weight(.bold))
                                Text("From \(transfer.senderDisplayName) via \(transfer.transport.displayName)")
                                    .font(.system(.caption, design: appFont))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if transfer.isAccepted {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                            }
                        }

                        if let summary = transfer.acceptanceSummary {
                            Text(summary)
                                .font(.system(.caption, design: appFont).weight(.medium))
                                .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                        } else {
                            if transfer.requiresSecurityCode {
                                SecureField("Enter sender's Salt Exchange Security Code", text: Binding(
                                    get: { securityCodeInputs[transfer.id] ?? "" },
                                    set: { securityCodeInputs[transfer.id] = $0 }
                                ))
                                .font(.system(.caption, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled(true)
                                .padding(10)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            Button {
                                acceptTransfer(transfer)
                            } label: {
                                HStack(spacing: 8) {
                                    if acceptingTransferID == transfer.id {
                                        ProgressView().controlSize(.small)
                                    }
                                    Label(
                                        transfer.requiresSecurityCode
                                            ? "Unlock, Authenticate & Accept"
                                            : "Authenticate & Accept to Wallet",
                                        systemImage: "checkmark.shield.fill"
                                    )
                                    .font(.system(.subheadline, design: appFont).weight(.semibold))
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, minHeight: 44, fullWidth: true))
                            .disabled(acceptingTransferID != nil)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        } header: {
            Text("Incoming Bluetooth Transfers")
        } footer: {
            Text(
                securityPrefs.autoRedeemECashWhenOnline
                ? "Automatic eCash Redemption is ON: accepted tokens redeem into fresh settled satoshis when online, or stay encrypted on-device while offline."
                : "Automatic eCash Redemption is OFF: accepted tokens stay on-device until you redeem them manually."
            )
        }
    }

    // MARK: - Actions

    private func transportSubtitle(for peer: MeshPeerDirectory.DiscoveredPeer) -> String {
        let names = peer.activeTransports.map(\.displayName).sorted().joined(separator: " · ")
        if let rssi = peer.rssi {
            return "\(names) · \(rssi) dBm"
        }
        return names
    }

    private func executeBluetoothSend() {
        guard let peer = selectedPeer else { return }
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
        errorMessage = nil
        statusMessage = nil
        isSending = true

        Task {
            defer { isSending = false }
            do {
                let payload: MeshFinancialPayload
                switch selectedAsset {
                case .ecash:
                    let recipientMode: CashuNFCRecipientMode
                    if preferP2PKLockToPeer, let peerKey = peer.cashuP2PKPubkeyHex {
                        let peerContact = TrustedContact(
                            id: UUID(),
                            displayName: peer.displayName ?? "Nearby Salt Device",
                            pubkeyHex: peerKey,
                            evmAddress: nil,
                            preferredMintURL: cashuService.activeMintURL,
                            note: "Bluetooth P2P",
                            createdAt: Date()
                        )
                        recipientMode = .trustedContact(peerContact)
                    } else {
                        recipientMode = .unlockedBearer
                    }

                    let trimmedCode = enableSecurityCode
                        ? securityCodeText.trimmingCharacters(in: .whitespacesAndNewlines)
                        : nil
                    let envelope = try await cashuService.prepareECashInstrument(
                        recipientMode: recipientMode,
                        amountSats: parsedSats,
                        memo: memoText,
                        locktimeHours: recipientMode.isBearer ? nil : 72,
                        securityCode: trimmedCode,
                        allowTestnetHardwareDemo: allowTestnetDemo,
                        authAction: .bluetoothTransfer,
                        requireDeviceAuth: true
                    )

                    if let trimmedCode, !trimmedCode.isEmpty {
                        let sealedData: Data
                        if envelope.isSecurityCodeProtected && envelope.strategy.fitsDirectlyOnNTAG215 {
                            sealedData = envelope.record2Data
                        } else {
                            let tokenData = Data((envelope.encodedTokenString ?? "").utf8)
                            sealedData = try SaltExchangeSecurityCodeCodec.encrypt(tokenData, code: trimmedCode)
                        }
                        payload = MeshFinancialPayload(
                            kind: .encryptedCashuEnvelope(
                                sealedBase64: sealedData.base64EncodedString(),
                                isRecipientLocked: !recipientMode.isBearer,
                                mintURL: cashuService.activeMintURL,
                                amountSatsHint: parsedSats
                            ),
                            status: .transmitted
                        )
                    } else {
                        payload = MeshFinancialPayload(
                            kind: .cashuToken(
                                encodedV4Token: envelope.encodedTokenString ?? "",
                                isRecipientLocked: !recipientMode.isBearer,
                                mintURL: cashuService.activeMintURL,
                                amountSats: parsedSats
                            ),
                            status: .transmitted
                        )
                    }

                case .bitcoin:
                    try await BiometricSpendAuthorizer.authorizeIfRequired(
                        action: .bluetoothTransfer,
                        reason: "Authenticate to share your Bitcoin address via Bluetooth."
                    )
                    payload = MeshFinancialPayload(
                        kind: .bitcoinAddress(
                            address: btcService.currentReceiveAddress,
                            network: btcService.selectedNetwork.displayName
                        ),
                        status: .transmitted
                    )

                case .ethereum:
                    try await BiometricSpendAuthorizer.authorizeIfRequired(
                        action: .bluetoothTransfer,
                        reason: "Authenticate to share your Ethereum address via Bluetooth."
                    )
                    payload = MeshFinancialPayload(
                        kind: .ethereumAddress(
                            address: activeEVMAddress,
                            chainName: ethService.selectedChain.displayName
                        ),
                        status: .transmitted
                    )
                }

                // Device auth already completed above; send directly over BLE/Multipeer without double prompt.
                let transferID = try await meshCoordinator.sendDirectBluetoothTransfer(
                    payload: payload,
                    toPeer: peer,
                    requireDeviceAuth: false
                )
                activeTransferID = transferID
                statusMessage = "Transmitted to \(peer.displayName ?? "nearby device") via Bluetooth."
            } catch {
                errorMessage = error.localizedDescription
                sliderResetToken = UUID()
            }
        }
    }

    private func acceptTransfer(_ transfer: InboundBluetoothTransfer) {
        errorMessage = nil
        statusMessage = nil
        acceptingTransferID = transfer.id
        let code = securityCodeInputs[transfer.id]

        Task {
            defer { acceptingTransferID = nil }
            do {
                let summary = try await meshCoordinator.acceptInboundBluetoothTransfer(
                    id: transfer.id,
                    securityCode: code,
                    cashuService: cashuService,
                    preferences: securityPrefs,
                    monitor: autoRedeemMonitor,
                    requireDeviceAuth: true
                )
                securityCodeInputs.removeValue(forKey: transfer.id)
                statusMessage = summary
                OrchardMotion.HapticStyle.success.fire()
            } catch {
                OrchardMotion.HapticStyle.warning.fire()
                errorMessage = error.localizedDescription
            }
        }
    }
}
