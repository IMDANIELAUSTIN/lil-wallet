//
//  ECashMoneyOrderViews.swift
//  Salt
//
//  Slide-to-Confirm interactive slider, "Write eCash Check" sheet (Contact Book P2PK +
//  NTAG215 504B byte budget + power-of-2 proof hints + reversible write password),
//  and "Receive eCash Money Order" sheet (Universal Link deep-link + Re-Tap Card arming).
//

import SwiftUI

// MARK: - Custom Tactile Slide-to-Confirm Control

struct SlideToConfirmSlider: View {
    let title: String
    let confirmedTitle: String
    let tint: Color
    var appColor: AppColor = .monochrome
    let isDisabled: Bool
    let isProcessing: Bool
    var resetToken: UUID = UUID()
    let onConfirm: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var dragOffset: CGFloat = 0
    @State private var didConfirm = false

    private let trackHeight: CGFloat = 58
    private let thumbSize: CGFloat = 50
    private let horizontalInset: CGFloat = 4

    var body: some View {
        let thumbFill = SaltAccessiblePalette.prominentFill(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)
        let thumbInk = SaltAccessiblePalette.onProminentFill(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)
        let trackLabelColor = SaltAccessiblePalette.accessibleAccentText(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)
        let trackSurface: Color = {
            if isDisabled {
                return reduceTransparency
                    ? Color(uiColor: .systemGray5)
                    : Color.secondary.opacity(0.18)
            }
            if reduceTransparency || colorSchemeContrast == .increased {
                return colorScheme == .dark
                    ? Color(uiColor: .secondarySystemGroupedBackground)
                    : Color(uiColor: .secondarySystemGroupedBackground)
            }
            return tint.opacity(0.14)
        }()

        GeometryReader { geo in
            let maxTravel = max(1, geo.size.width - thumbSize - (horizontalInset * 2))
            let progress = min(1, max(0, dragOffset / maxTravel))

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackSurface)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isDisabled
                                    ? SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast)
                                    : trackLabelColor.opacity(colorSchemeContrast == .increased ? 0.85 : 0.35),
                                lineWidth: colorSchemeContrast == .increased ? 1.5 : 1
                            )
                    )

                Capsule(style: .continuous)
                    .fill(thumbFill.opacity(0.20 * progress))
                    .frame(width: min(geo.size.width, dragOffset + thumbSize + horizontalInset * 2))

                HStack {
                    Spacer()
                    if isProcessing {
                        ProgressView()
                            .tint(trackLabelColor)
                    } else {
                        Text(didConfirm ? confirmedTitle : title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isDisabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(trackLabelColor))
                            .opacity(Double(1.0 - progress * 0.65))
                    }
                    Spacer()
                }

                if !isProcessing {
                    Circle()
                        .fill(isDisabled ? Color(uiColor: .systemGray3) : thumbFill)
                        .frame(width: thumbSize, height: thumbSize)
                        .overlay {
                            Image(systemName: didConfirm ? "checkmark" : "chevron.right.2")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(isDisabled ? Color(uiColor: .secondaryLabel) : thumbInk)
                        }
                        .padding(.leading, horizontalInset)
                        .offset(x: didConfirm ? maxTravel : dragOffset)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    guard !isDisabled, !didConfirm else { return }
                                    dragOffset = min(maxTravel, max(0, value.translation.width))
                                }
                                .onEnded { _ in
                                    guard !isDisabled, !didConfirm else { return }
                                    if dragOffset >= maxTravel * 0.85 {
                                        didConfirm = true
                                        dragOffset = maxTravel
                                        OrchardMotion.HapticStyle.success.fire()
                                        onConfirm()
                                    } else {
                                        withAnimation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.15)) {
                                            dragOffset = 0
                                        }
                                    }
                                }
                        )
                }
            }
            .frame(height: trackHeight)
            .opacity(isDisabled ? 0.72 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(didConfirm ? confirmedTitle : title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                guard !isDisabled, !didConfirm, !isProcessing else { return }
                didConfirm = true
                dragOffset = maxTravel
                OrchardMotion.HapticStyle.success.fire()
                onConfirm()
            }
        }
        .frame(height: trackHeight)
        .onChange(of: resetToken) { _, _ in
            didConfirm = false
            dragOffset = 0
        }
    }
}

// MARK: - Write eCash Check / Salt Cash Card Sheet (Self · Unlocked Bearer · Contact P2PK)

private enum WriteCardRecipientTab: String, CaseIterable, Identifiable {
    case selfDevice = "Self"
    case unlockedBearer = "Salt Cash"
    case trustedContact = "Contact"

    var id: String { rawValue }
}

struct WriteECashCheckSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance

    @State private var contactsStore = ContactBookStore.shared
    @State private var cashuService = CashuWalletService.shared
    @State private var nfcController = NFCNDEFScannerController.shared

    @State private var recipientTab: WriteCardRecipientTab = .selfDevice
    @State private var selectedContactID: UUID?
    @State private var acknowledgedBearerRisk: Bool = false
    @State private var amountText: String = "512"
    @State private var memoText: String = ""
    @State private var enableSecurityCode: Bool = false
    @State private var securityCodeText: String = ""
    @State private var revealSecurityCode: Bool = false
    @State private var enableRefundLocktime: Bool = true
    @State private var locktimeHours: Int = 72
    @State private var hardwareLockSelection: Int = 1 // 0=none, 1=reversible PWD, 2=permanent gift lock
    @State private var tagPassword: String = "4242"
    @State private var allowTestnetDemo: Bool = (SaltBackendConfig.networkEnvironment == .testnet)

    @State private var preparedEnvelope: CashuMoneyOrderEnvelope?
    @State private var isWritingTag = false
    @State private var sliderResetToken = UUID()
    @State private var isMintingTestSats = false
    @State private var isCheckingMintCaps = false
    @State private var interruptedEntries: [NFCWriteJournalEntry] = []
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var showAddContactSheet = false
    @State private var showBluetoothTransferSheet = false

    private var selectedContact: TrustedContact? {
        contactsStore.contacts.first { $0.id == selectedContactID } ?? contactsStore.contacts.first
    }

    private var resolvedRecipientMode: CashuNFCRecipientMode? {
        switch recipientTab {
        case .selfDevice:
            return .selfDevice
        case .unlockedBearer:
            return .unlockedBearer
        case .trustedContact:
            return selectedContact.map { .trustedContact($0) }
        }
    }

    private var parsedSats: UInt64 {
        UInt64(amountText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    private var powerOf2ProofCount: Int {
        NTAG215BudgetCalculator.minimumPowerOf2ProofCount(for: parsedSats)
    }

    private var cleanSecurityCode: String? {
        guard enableSecurityCode else { return nil }
        let trimmed = securityCodeText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var isSecurityCodeValidOrUnused: Bool {
        guard enableSecurityCode else { return true }
        let trimmed = securityCodeText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= SaltExchangeSecurityCodeCodec.minimumCodeLength
            && trimmed.count <= SaltExchangeSecurityCodeCodec.maximumCodeLength
    }

    private var estimatedInlineBytes: Int {
        guard parsedSats > 0 else { return 0 }
        let perProofBytes = recipientTab == .unlockedBearer ? 145 : 205
        let encOverhead = enableSecurityCode ? (SaltExchangeSecurityCodeCodec.envelopeOverheadBytes + 8) : 0
        return 52 + (max(1, powerOf2ProofCount) * perProofBytes) + encOverhead
    }

    private var canConfirmWrite: Bool {
        guard parsedSats > 0, !isWritingTag, isSecurityCodeValidOrUnused else { return false }
        switch recipientTab {
        case .selfDevice:
            return true
        case .unlockedBearer:
            return acknowledgedBearerRisk
        case .trustedContact:
            return selectedContact != nil
        }
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let accent = appearance.getAppColor()

        NavigationStack {
            Form {
                if !interruptedEntries.isEmpty {
                    interruptedNFCWriteRecoverySection(appFont: appFont)
                }
                amountAndNTAG215BudgetSection(appFont: appFont, accent: accent)
                recipientSection(appFont: appFont)
                p2pkRefundAndCardLockSection(appFont: appFont)
                mintEnvironmentAndExposureSection(appFont: appFont, accent: accent)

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

                Section {
                    SlideToConfirmSlider(
                        title: nfcController.isReadingAvailable
                            ? "Slide to Authenticate & Write Card"
                            : "Slide to Authenticate & Prepare",
                        confirmedTitle: isWritingTag ? "Hold NTAG215 Card Near Top…" : "Card Prepared",
                        tint: accent,
                        appColor: appearance.currentAppColor,
                        isDisabled: !canConfirmWrite,
                        isProcessing: false,
                        resetToken: sliderResetToken
                    ) {
                        executePrepareAndWriteCheck()
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)

                    Button {
                        showBluetoothTransferSheet = true
                    } label: {
                        Label("Send Over Nearby Bluetooth Instead", systemImage: "dot.radiowaves.left.and.right")
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, minHeight: 42, fullWidth: true))
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                } footer: {
                    if let preparedEnvelope {
                        Text(
                            preparedEnvelope.strategy.fitsDirectlyOnNTAG215
                            ? "Prepared inline 2-record NDEF payload (\(preparedEnvelope.record2Data.count)B\(preparedEnvelope.isSecurityCodeProtected ? " SENC-encrypted CBOR" : " raw CBOR")). Record 1 opens Salt automatically when tapped."
                            : "Payload exceeded 492B limit. Sealed to encrypted check relay (\(preparedEnvelope.checkId.uuidString.prefix(8))) with compact NTAG215 pointer."
                        )
                    } else {
                        Text("Requires on-device Face ID / Touch ID / Passcode (when enabled in Settings) before tokens leave your wallet.")
                    }
                }
            }
            .navigationTitle("Write eCash Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                await contactsStore.loadIfNeeded()
                await cashuService.loadVaultState()
                if cashuService.ownReceivingPubkeyHex == nil {
                    _ = try? await cashuService.ensureSovereignReceivingKeyIfPossible()
                }
                interruptedEntries = await NFCTransactionJournal.shared.entriesNeedingRecovery()
                if selectedContactID == nil {
                    selectedContactID = contactsStore.contacts.first?.id
                }
            }
            .sheet(isPresented: $showAddContactSheet) {
                AddTrustedContactSheet()
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showBluetoothTransferSheet) {
                BluetoothTransferSheet(initialTab: .send, prefilledAsset: .ecash)
                    .environmentObject(appearance)
            }
        }
    }

    @ViewBuilder
    private func interruptedNFCWriteRecoverySection(appFont: Font.Design) -> some View {
        Section {
            ForEach(interruptedEntries) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    Label(
                        "Interrupted NFC Write • \(entry.amountSats) sats for \(entry.recipientLabel)",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.system(.caption, design: appFont).weight(.semibold))
                    .foregroundStyle(SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast))

                    if let err = entry.lastError {
                        Text(err)
                            .font(.system(.caption2, design: appFont))
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        Task {
                            do {
                                let reclaimed = try await cashuService.recoverInterruptedNFCWrite(entry: entry)
                                interruptedEntries = await NFCTransactionJournal.shared.entriesNeedingRecovery()
                                statusMessage = "Recovered +\(reclaimed) sats back into your Salt Cashu vault."
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        Label("Reclaim Proofs to Wallet", systemImage: "arrow.uturn.backward.circle.fill")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 12, verticalPadding: 6, minHeight: 34, useAccentText: true))
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("NFC Recovery Journal")
        }
    }

    @ViewBuilder
    private func mintEnvironmentAndExposureSection(appFont: Font.Design, accent: Color) -> some View {
        let policy = cashuService.activeMintPolicy
        let ratio = min(1.0, Double(cashuService.totalBalanceSats) / Double(max(1, policy.maxExposureSats)))
        let caps = policy.capabilities

        Section {
            Picker("Cashu Environment", selection: Binding(
                get: { cashuService.activeEnvironment },
                set: { newEnv in
                    Task {
                        await cashuService.switchEnvironment(to: newEnv)
                        allowTestnetDemo = newEnv.isZeroValueTestEnvironment
                    }
                }
            )) {
                ForEach(CashuMintEnvironment.allCases) { env in
                    Text(env.displayName).tag(env)
                }
            }
            .font(.system(.body, design: appFont))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Settled: \(cashuService.totalBalanceSats) sats")
                        .font(.system(.caption, design: appFont).weight(.semibold))
                    Spacer()
                    Text("Cap: \(policy.maxExposureSats) sats")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: ratio)
                    .tint(ratio > 0.85 ? .orange : accent)

                HStack {
                    if let caps {
                        Label(
                            caps.supportsRecipientLockedChecks ? "NUT-10/11 P2PK Verified" : "NUT-10/11 Unsupported",
                            systemImage: caps.supportsRecipientLockedChecks ? "checkmark.shield.fill" : "xmark.shield.fill"
                        )
                        .font(.system(.caption2, design: appFont).weight(.semibold))
                        .foregroundStyle(
                            caps.supportsRecipientLockedChecks
                                ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                                : SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast)
                        )
                    } else {
                        Label("NUT-10/11 Unchecked", systemImage: "questionmark.shield")
                            .font(.system(.caption2, design: appFont))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button(isCheckingMintCaps ? "Checking…" : "Verify Mint") {
                        isCheckingMintCaps = true
                        Task {
                            do {
                                _ = try await cashuService.verifyMintCapabilities()
                                statusMessage = "Verified mint capabilities for \(cashuService.activeMintURL)."
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                            isCheckingMintCaps = false
                        }
                    }
                    .font(.system(.caption2, design: appFont).weight(.semibold))
                    .disabled(isCheckingMintCaps)
                }
            }
            .padding(.vertical, 2)

            if cashuService.activeEnvironment.isZeroValueTestEnvironment {
                Button {
                    isMintingTestSats = true
                    errorMessage = nil
                    Task {
                        do {
                            let minted = try await cashuService.mintZeroValueTestSats(amountSats: 2_048)
                            statusMessage = "Minted +\(minted) zero-value test sats (\(cashuService.activeEnvironment.shortBadge))."
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                        isMintingTestSats = false
                    }
                } label: {
                    Label(
                        isMintingTestSats ? "Minting $0 Simulated Sats…" : "Mint 2,048 $0 Test Sats",
                        systemImage: "sparkles"
                    )
                    .font(.system(.subheadline, design: appFont).weight(.semibold))
                }
                .disabled(isMintingTestSats)
            }
        } header: {
            Text("Mint Environment & Exposure Cap")
        } footer: {
            Text("\(cashuService.activeEnvironment.environmentSummary) \(policy.custodyModel.label).")
        }
    }

    @ViewBuilder
    private func recipientSection(appFont: Font.Design) -> some View {
        Section {
            Picker("Card Mode", selection: $recipientTab) {
                ForEach(WriteCardRecipientTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)

            switch recipientTab {
            case .selfDevice:
                VStack(alignment: .leading, spacing: 6) {
                    Label("Payable Only to This Device (Self)", systemImage: "person.crop.circle.badge.checkmark")
                        .font(.system(.subheadline, design: appFont).weight(.semibold))
                    Text("Locks tokens via NUT-10/11 P2PK to your own Salt receiving key so you can test physical NFC redemptions locally on one iPhone or carry a personal physical backup card.")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)
                    if let ownKey = cashuService.ownReceivingPubkeyHex {
                        Text("My P2PK Key: \(String(ownKey.prefix(16)))… (\(ContactKeyParser.sha256VerificationCode(for: ownKey)))")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

            case .unlockedBearer:
                VStack(alignment: .leading, spacing: 8) {
                    Label("Salt Cash — Unlocked Physical Bearer Card", systemImage: "banknote.fill")
                        .font(.system(.subheadline, design: appFont).weight(.semibold))
                        .foregroundStyle(SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast))

                    Text("Just like paper cash, unlocked bearer tokens carry no recipient key lock. Anyone who scans this card can redeem its sats before you—unless you set a Salt Exchange Security Code below.")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)

                    if !enableSecurityCode {
                        Label("Tip: Enable a Salt Exchange Security Code below to encrypt this bearer card against loss or theft.", systemImage: "lock.shield")
                            .font(.system(.caption2, design: appFont).weight(.medium))
                            .foregroundStyle(SaltAccessiblePalette.accessibleAccentText(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast))
                    }

                    Toggle("I understand unlocked bearer cash risk", isOn: $acknowledgedBearerRisk)
                        .font(.system(.caption, design: appFont).weight(.semibold))
                }
                .padding(.vertical, 4)

            case .trustedContact:
                if contactsStore.contacts.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No Trusted Contacts Found")
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                        Text("Add a recipient's P2PK public key to your Contact Book so lost NTAG215 checks cannot be spent by third parties.")
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(.secondary)
                        Button {
                            showAddContactSheet = true
                        } label: {
                            Label("Add Contact Now", systemImage: "person.badge.plus")
                                .font(.system(.footnote, design: appFont).weight(.semibold))
                        }
                        .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 14, verticalPadding: 8, minHeight: 38))
                    }
                    .padding(.vertical, 4)
                } else {
                    Picker("Payable Only To", selection: $selectedContactID) {
                        ForEach(contactsStore.contacts) { contact in
                            Text("\(contact.displayName) (\(ContactKeyParser.sha256VerificationCode(for: contact.pubkeyHex)))")
                                .tag(Optional(contact.id))
                        }
                    }
                    .font(.system(.body, design: appFont))

                    if let contact = selectedContact {
                        Text("P2PK Lock: \(contact.shortPubkeyFingerprint)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Card Recipient & Lock Mode")
        }
    }

    @ViewBuilder
    private func amountAndNTAG215BudgetSection(appFont: Font.Design, accent: Color) -> some View {
        Section {
            HStack {
                TextField("0", text: $amountText)
                    .keyboardType(.numberPad)
                    .font(.system(size: 30, weight: .bold, design: appFont))
                Spacer()
                Text("sats")
                    .font(.system(.headline, design: appFont))
                    .foregroundStyle(.secondary)
            }

            if parsedSats > 0 {
                let suggestions = NTAG215BudgetCalculator.suggestedCompactAmounts(near: parsedSats)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.self) { val in
                            Button("\(val) sats") {
                                amountText = String(val)
                            }
                            .font(.system(.caption, design: appFont).weight(.semibold))
                            .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 10, verticalPadding: 6, minHeight: 34, useAccentText: true))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    let fitsInline = estimatedInlineBytes <= NTAG215BudgetCalculator.safeNDEFPayloadCeilingBytes
                    HStack {
                        Label(
                            "\(powerOf2ProofCount) power-of-2 proof\(powerOf2ProofCount == 1 ? "" : "s")",
                            systemImage: "cpu"
                        )
                        Spacer()
                        Label(
                            fitsInline ? "~\(estimatedInlineBytes) / 504B (Direct Card)" : ">504B (Encrypted Relay)",
                            systemImage: fitsInline ? "checkmark.circle.fill" : "icloud.and.arrow.up"
                        )
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(
                            fitsInline
                                ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                                : SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast)
                        )
                    }
                    .font(.system(.caption, design: appFont))

                    ProgressView(
                        value: min(1.0, Double(estimatedInlineBytes) / Double(NTAG215BudgetCalculator.usableUserMemoryBytes))
                    )
                    .tint(fitsInline ? accent : .orange)
                }
            }

            TextField("Memo (optional)", text: $memoText)
                .font(.system(.body, design: appFont))
        } header: {
            Text("Amount & NTAG215 Memory Budget (504 Bytes)")
        } footer: {
            Text("NTAG215 holds 504 user bytes (~1–2 P2PK proofs inline). Larger proof splits automatically use Salt's encrypted relay pointer while preserving tap-to-open.")
        }
    }

    @ViewBuilder
    private func p2pkRefundAndCardLockSection(appFont: Font.Design) -> some View {
        Section {
            Toggle(isOn: $enableSecurityCode) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Salt Exchange Security Code", systemImage: "key.viewfinder")
                        .font(.system(.body, design: appFont))
                    Text("Encrypts the eCash payload on the card (Argon2id + ChaCha20) so recipients must enter your code before unlocking.")
                        .font(.system(.caption2, design: appFont))
                        .foregroundStyle(.secondary)
                }
            }

            if enableSecurityCode {
                HStack(spacing: 8) {
                    if revealSecurityCode {
                        TextField("Min 4 chars (e.g. 6-digit PIN or phrase)", text: $securityCodeText)
                            .font(.system(.body, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    } else {
                        SecureField("Min 4 chars (e.g. 6-digit PIN or phrase)", text: $securityCodeText)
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
                    .accessibilityLabel(revealSecurityCode ? "Hide security code" : "Show security code")
                }

                HStack {
                    Button {
                        securityCodeText = SaltExchangeSecurityCodeCodec.generateNumericCode(digits: 6)
                        revealSecurityCode = true
                    } label: {
                        Label("Generate 6-Digit Code", systemImage: "dice")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 10, verticalPadding: 6, minHeight: 32, useAccentText: true))

                    Spacer()

                    if !isSecurityCodeValidOrUnused {
                        Text("Min 4 characters")
                            .font(.system(.caption2, design: appFont))
                            .foregroundStyle(SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast))
                    } else {
                        Text("+41B encrypted")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if recipientTab != .unlockedBearer {
                Toggle("Sender Refund Locktime", isOn: $enableRefundLocktime)
                    .font(.system(.body, design: appFont))

                if enableRefundLocktime {
                    Picker("Refundable After", selection: $locktimeHours) {
                        Text("24 Hours").tag(24)
                        Text("72 Hours").tag(72)
                        Text("7 Days").tag(168)
                        Text("30 Days").tag(720)
                    }
                    .font(.system(.body, design: appFont))
                }
            }

            Picker("Physical Card Write Lock", selection: $hardwareLockSelection) {
                Text("Leave Rewritable").tag(0)
                Text("Reversible 4-Char PWD (Recommended)").tag(1)
                Text("Permanent OTP Gift Lock (Irreversible)").tag(2)
            }
            .font(.system(.body, design: appFont))

            if hardwareLockSelection == 1 {
                TextField("4-Character Chip Write Password", text: $tagPassword)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
            } else if hardwareLockSelection == 2 {
                Label("Warning: OTP write-lock permanently fuses the NTAG215 card so it can never be rewritten.", systemImage: "exclamationmark.octagon.fill")
                    .font(.system(.caption, design: appFont))
                    .foregroundStyle(SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast))
            }

            if SaltBackendConfig.networkEnvironment == .testnet {
                Toggle("Testnet Blank NTAG215 Hardware Mode", isOn: $allowTestnetDemo)
                    .font(.system(.caption, design: appFont))
            }
        } header: {
            Text("Security Code & Hardware Protection")
        } footer: {
            Text("The Salt Exchange Security Code encrypts the money itself; the NTAG chip password prevents someone from overwriting the card.")
        }
    }

    private func executePrepareAndWriteCheck() {
        guard let recipientMode = resolvedRecipientMode, parsedSats > 0 else { return }
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
        errorMessage = nil
        statusMessage = nil

        Task {
            do {
                let envelope = try await cashuService.prepareECashInstrument(
                    recipientMode: recipientMode,
                    amountSats: parsedSats,
                    memo: memoText,
                    locktimeHours: (recipientTab != .unlockedBearer && enableRefundLocktime) ? locktimeHours : nil,
                    securityCode: cleanSecurityCode,
                    allowTestnetHardwareDemo: allowTestnetDemo,
                    authAction: .nfcCardWrite,
                    requireDeviceAuth: true
                )
                preparedEnvelope = envelope

                guard nfcController.isReadingAvailable else {
                    statusMessage = "Prepared eCash card (\(recipientMode.displayLabel)). Physical NFC writing requires an iPhone."
                    return
                }

                isWritingTag = true
                let mintForJournal: String
                let pubkeyForJournal: String
                switch recipientMode {
                case .selfDevice:
                    mintForJournal = cashuService.activeMintURL
                    pubkeyForJournal = cashuService.ownReceivingPubkeyHex ?? "self"
                case .unlockedBearer:
                    mintForJournal = cashuService.activeMintURL
                    pubkeyForJournal = "bearer"
                case .trustedContact(let c):
                    mintForJournal = c.preferredMintURL ?? cashuService.activeMintURL
                    pubkeyForJournal = c.pubkeyHex
                }

                let journalEntry = await NFCTransactionJournal.shared.recordPreparedWrite(
                    checkId: envelope.checkId,
                    environment: cashuService.activeEnvironment,
                    mintURL: mintForJournal,
                    amountSats: parsedSats,
                    recipientLabel: recipientMode.displayLabel,
                    recipientPubkeyHex: pubkeyForJournal,
                    cdkOperationId: envelope.cdkOperationId,
                    encodedToken: envelope.encodedTokenString ?? "",
                    rawCBORByteCount: envelope.record2Data.count
                )
                _ = await NFCTransactionJournal.shared.updateState(id: journalEntry.id, state: .writing)

                let lockMode: NTAG215HardwareLockMode
                switch hardwareLockSelection {
                case 1: lockMode = .reversiblePassword(passphrase: tagPassword)
                case 2: lockMode = .permanentHardwareLock
                default: lockMode = .none
                }

                nfcController.writeMoneyOrderToNTAG215(
                    envelope: envelope,
                    hardwareLock: lockMode,
                    onSuccess: { message in
                        isWritingTag = false
                        statusMessage = message
                        Task {
                            _ = await NFCTransactionJournal.shared.updateState(id: journalEntry.id, state: .verifiedOnCard)
                            interruptedEntries = await NFCTransactionJournal.shared.entriesNeedingRecovery()
                        }
                    },
                    onError: { err in
                        isWritingTag = false
                        errorMessage = err
                        sliderResetToken = UUID()
                        Task {
                            _ = await NFCTransactionJournal.shared.updateState(
                                id: journalEntry.id,
                                state: .interruptedNeedsRecovery,
                                error: err
                            )
                            interruptedEntries = await NFCTransactionJournal.shared.entriesNeedingRecovery()
                        }
                    },
                    onCancel: {
                        isWritingTag = false
                        sliderResetToken = UUID()
                        Task {
                            _ = await NFCTransactionJournal.shared.updateState(
                                id: journalEntry.id,
                                state: .interruptedNeedsRecovery,
                                error: "NFC tap cancelled before writing card."
                            )
                            interruptedEntries = await NFCTransactionJournal.shared.entriesNeedingRecovery()
                        }
                    }
                )
            } catch {
                errorMessage = error.localizedDescription
                sliderResetToken = UUID()
            }
        }
    }
}

// MARK: - Receive eCash Money Order Sheet (Universal Link Open + Re-Tap Card + Slide to Confirm)

struct ReceiveECashMoneyOrderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance

    let initialUniversalLinkURL: URL?
    let initialEncryptedEnvelope: Data?

    @State private var cashuService = CashuWalletService.shared
    @State private var contactsStore = ContactBookStore.shared
    @State private var nfcController = NFCNDEFScannerController.shared
    @State private var securityPrefs = SaltSecurityPreferences.shared
    @State private var autoRedeemMonitor = CashuAutoRedemptionMonitor.shared

    @State private var decodedPayload: CashuMoneyOrderDecodedPayload?
    @State private var securityCodeEntry: String = ""
    @State private var isUnlockingCode = false
    @State private var isReadingCard = false
    @State private var isSettling = false
    @State private var claimSliderResetToken = UUID()
    @State private var importedOfflineReceiptID: UUID?
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    init(initialUniversalLinkURL: URL? = nil, initialEncryptedEnvelope: Data? = nil) {
        self.initialUniversalLinkURL = initialUniversalLinkURL
        self.initialEncryptedEnvelope = initialEncryptedEnvelope
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let accent = appearance.getAppColor()

        NavigationStack {
            VStack(spacing: 20) {
                if let decodedPayload {
                    decodedCardSummary(payload: decodedPayload, appFont: appFont, accent: accent)
                } else {
                    reTapPromptView(appFont: appFont, accent: accent)
                }

                if let statusMessage {
                    Label(statusMessage, systemImage: "checkmark.seal.fill")
                        .font(.system(.subheadline, design: appFont).weight(.semibold))
                        .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                Spacer()
            }
            .padding(20)
            .navigationTitle("Receive eCash Money Order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                await contactsStore.loadIfNeeded()
                await handleInitialURLOrAutoArmNFC()
            }
        }
    }

    @ViewBuilder
    private func reTapPromptView(appFont: Font.Design, accent: Color) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "wave.3.right.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(SaltAccessiblePalette.accessibleAccentText(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast))

            Text("Tap or Re-Tap Card to Claim")
                .font(.system(.title3, design: appFont).weight(.bold))

            Text("Hold the NTAG215 Money Order card against the top of your iPhone so Salt can read the protected Cashu proofs and prefill your check details.")
                .font(.system(.subheadline, design: appFont))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                armCardReader()
            } label: {
                Label(
                    isReadingCard ? "Listening for NTAG215 Card…" : "Tap Physical Card",
                    systemImage: "sensor.tag.radiowaves.forward.fill"
                )
                .font(.system(.subheadline, design: appFont).weight(.semibold))
            }
            .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, minHeight: 48, fullWidth: true))
            .disabled(!nfcController.isReadingAvailable || isReadingCard)
        }
        .padding(.top, 24)
    }

    @ViewBuilder
    private func decodedCardSummary(
        payload: CashuMoneyOrderDecodedPayload,
        appFont: Font.Design,
        accent: Color
    ) -> some View {
        switch payload {
        case .encryptedWithSecurityCode(let envelopeData):
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Security Code Protected", systemImage: "lock.square.stack.fill")
                        .font(.system(.headline, design: appFont).weight(.bold))
                        .foregroundStyle(SaltAccessiblePalette.accessibleAccentText(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast))
                    Spacer()
                    Text("\(envelopeData.count)B")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Text("The sender protected this Salt eCash card with a proprietary Salt Exchange Security Code. Enter the code below to decrypt and inspect the token before authenticating to claim it.")
                    .font(.system(.caption, design: appFont))
                    .foregroundStyle(.secondary)

                SecureField("Enter Salt Exchange Security Code", text: $securityCodeEntry)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button {
                    unlockProtectedCard(envelopeData)
                } label: {
                    HStack(spacing: 8) {
                        if isUnlockingCode {
                            ProgressView().controlSize(.small)
                        }
                        Label(isUnlockingCode ? "Decrypting…" : "Unlock Protected Card", systemImage: "lock.open.fill")
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, minHeight: 46, fullWidth: true))
                .disabled(isUnlockingCode || securityCodeEntry.trimmingCharacters(in: .whitespacesAndNewlines).count < SaltExchangeSecurityCodeCodec.minimumCodeLength)
            }
            .padding(18)
            .saltAdaptiveMaterial(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

        case .inlineV4Token(let token, let lock):
            let payableToMe = cashuService.isPayableToThisDevice(lock: lock)
            let isDemo = token.memo == "TESTNET HARDWARE DEMO"
            let positiveColor = SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
            let negativeColor = SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast)
            let accentText = SaltAccessiblePalette.accessibleAccentText(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label(
                        lock == nil ? "Salt Cash (Bearer Card)" : "P2PK Verified Check",
                        systemImage: lock == nil ? "banknote.fill" : "lock.shield.fill"
                    )
                    .font(.system(.subheadline, design: appFont).weight(.semibold))
                    .foregroundStyle(payableToMe ? accentText : negativeColor)

                    Spacer()

                    Label(
                        lock == nil ? "Bearer Redeemable" : (payableToMe ? "Payable to You" : "Locked to Another Key"),
                        systemImage: payableToMe ? "checkmark.circle.fill" : "lock.slash.fill"
                    )
                    .font(.system(.caption2, design: appFont).weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((payableToMe ? positiveColor : negativeColor).opacity(0.16), in: Capsule())
                    .overlay {
                        if colorSchemeContrast == .increased {
                            Capsule().strokeBorder((payableToMe ? positiveColor : negativeColor).opacity(0.7), lineWidth: 1)
                        }
                    }
                    .foregroundStyle(payableToMe ? positiveColor : negativeColor)
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("\(token.totalAmount) sats")
                        .font(.system(size: 34, weight: .bold, design: appFont))
                    Text("Mint: \(token.mint)")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let memo = token.memo {
                        Text("Memo: \(memo)")
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(.secondary)
                    }
                    if let lock {
                        Text("Recipient Key: \(String(lock.recipientPubkeyHex.prefix(12)))…")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                if isDemo {
                    Label("Testnet blank-card hardware simulation payload (no real sats moved).", systemImage: "info.circle")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast))
                }

                SlideToConfirmSlider(
                    title: securityPrefs.autoRedeemECashWhenOnline
                        ? "Slide to Authenticate & Transfer"
                        : "Slide to Authenticate & Hold On-Device",
                    confirmedTitle: "Transferred to Salt Wallet",
                    tint: accent,
                    appColor: appearance.currentAppColor,
                    isDisabled: !payableToMe || isSettling || statusMessage != nil,
                    isProcessing: isSettling,
                    resetToken: claimSliderResetToken
                ) {
                    transferAndOptionallyRedeem(token, lock: lock)
                }

                if let pendingID = importedOfflineReceiptID,
                   cashuService.pendingUnsettledReceiptIDs.contains(pendingID) {
                    Button {
                        settleImportedReceiptNow(id: pendingID)
                    } label: {
                        Label("Redeem to Settled Sats Now", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 12, verticalPadding: 8, minHeight: 38, useAccentText: true))
                    .disabled(isSettling)
                } else if payableToMe && statusMessage == nil {
                    Button {
                        transferOfflineOnly(token, lock: lock)
                    } label: {
                        Label("Authenticate & Store Offline Only", systemImage: "checkmark.shield")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 12, verticalPadding: 8, minHeight: 38, useAccentText: true))
                }
            }
            .padding(18)
            .saltAdaptiveMaterial(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

        case .rawTokenString(let tokenStr):
            VStack(spacing: 14) {
                Text("Cashu Bearer String Detected")
                    .font(.system(.headline, design: appFont))
                Text(tokenStr)
                    .font(.system(.caption2, design: .monospaced))
                    .lineLimit(4)
                    .foregroundStyle(.secondary)
                SlideToConfirmSlider(
                    title: "Slide to Sweep Token",
                    confirmedTitle: "Token Swept",
                    tint: accent,
                    appColor: appearance.currentAppColor,
                    isDisabled: isSettling || statusMessage != nil,
                    isProcessing: isSettling
                ) {
                    if let decoded = try? CashuTokenV4Codec.decodeTokenString(tokenStr) {
                        let p2pk = decoded.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first
                        claimToken(decoded, lock: p2pk)
                    } else {
                        errorMessage = "Could not decode raw Cashu token string."
                    }
                }
            }

        case .paymentRequest(let creq):
            VStack(spacing: 12) {
                Label("NUT-18 Payment Request", systemImage: "arrow.up.right.circle.fill")
                    .font(.system(.headline, design: appFont))
                Text(creq)
                    .font(.system(.caption2, design: .monospaced))
                    .lineLimit(3)
                    .foregroundStyle(.secondary)
            }

        case .encryptedOverflowCheck(let checkId):
            VStack(spacing: 12) {
                ProgressView()
                Text("Fetching Encrypted Overflow Check \(checkId.uuidString.prefix(8))…")
                    .font(.system(.subheadline, design: appFont))
            }
            .task {
                await resolveOverflowCheck(checkId: checkId)
            }
        }
    }

    private func handleInitialURLOrAutoArmNFC() async {
        if let initialEncryptedEnvelope {
            decodedPayload = .encryptedWithSecurityCode(envelopeData: initialEncryptedEnvelope)
            return
        }
        if let initialUniversalLinkURL,
           let checkId = CashuMoneyOrderCodec.parseUniversalLink(initialUniversalLinkURL) {
            decodedPayload = .encryptedOverflowCheck(checkId: checkId)
            return
        }
        // Automatically arm CoreNFC reader when opened from Universal Link without inline data
        if nfcController.isReadingAvailable {
            armCardReader()
        }
    }

    private func unlockProtectedCard(_ envelopeData: Data) {
        errorMessage = nil
        isUnlockingCode = true
        let code = securityCodeEntry
        Task {
            defer { isUnlockingCode = false }
            do {
                let unlocked = try CashuMoneyOrderCodec.unlockSecurityCodeEnvelope(envelopeData, code: code)
                securityCodeEntry = ""
                OrchardMotion.perform(.success, animation: OrchardMotion.snappy) {
                    decodedPayload = unlocked
                }
            } catch {
                OrchardMotion.HapticStyle.warning.fire()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func armCardReader() {
        errorMessage = nil
        isReadingCard = true
        nfcController.scanMoneyOrderTag(
            onDecoded: { content in
                isReadingCard = false
                if let moneyOrder = content.moneyOrderPayload {
                    decodedPayload = moneyOrder
                } else {
                    errorMessage = "Card contained NDEF records, but no readable Cashu Money Order payload."
                }
            },
            onError: { err in
                isReadingCard = false
                errorMessage = err
            }
        )
    }

    private func transferAndOptionallyRedeem(_ token: CashuTokenV4, lock: NUT11CheckMetadata?) {
        isSettling = true
        errorMessage = nil
        Task {
            do {
                let outcome = try await cashuService.receiveAndOptionallyAutoRedeemToken(
                    token,
                    lock: lock,
                    sourceDescription: "Physical NFC Card",
                    requireDeviceAuth: true,
                    preferences: securityPrefs,
                    monitor: autoRedeemMonitor
                )
                isSettling = false
                importedOfflineReceiptID = outcome.receipt.id
                if outcome.settledSats > 0 {
                    statusMessage = "Transferred & auto-redeemed +\(outcome.settledSats) sats into your Salt wallet."
                } else if securityPrefs.autoRedeemECashWhenOnline {
                    statusMessage = "Transferred \(outcome.receipt.amountSats) sats onto device (\(outcome.receipt.status.displayLabel)). Offline now — will auto-redeem when data returns."
                } else {
                    statusMessage = "Transferred \(outcome.receipt.amountSats) sats onto device (\(outcome.receipt.status.displayLabel)). Redeem anytime when online."
                }
            } catch {
                isSettling = false
                errorMessage = error.localizedDescription
                claimSliderResetToken = UUID()
            }
        }
    }

    private func transferOfflineOnly(_ token: CashuTokenV4, lock: NUT11CheckMetadata?) {
        isSettling = true
        errorMessage = nil
        Task {
            do {
                try await BiometricSpendAuthorizer.authorizeIfRequired(
                    action: .receiveOrClaim,
                    reason: "Authenticate to transfer \(token.totalAmount) sats onto this device."
                )
                let receipt = try await cashuService.importIncomingTokenOffline(
                    token,
                    lock: lock,
                    sourceDescription: "Physical NFC Card"
                )
                isSettling = false
                importedOfflineReceiptID = receipt.id
                statusMessage = "\(receipt.status.displayLabel): \(receipt.amountSats) sats stored securely on-device."
            } catch {
                isSettling = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func settleImportedReceiptNow(id: UUID) {
        isSettling = true
        errorMessage = nil
        Task {
            do {
                let settled = try await cashuService.settlePendingReceipt(id: id)
                isSettling = false
                statusMessage = "Redeemed +\(settled) sats into your settled Salt Cashu balance."
            } catch {
                isSettling = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func claimToken(_ token: CashuTokenV4, lock: NUT11CheckMetadata?) {
        transferAndOptionallyRedeem(token, lock: lock)
    }

    private func resolveOverflowCheck(checkId: UUID) async {
        do {
            let remote = try await cashuService.fetchOverflowCheck(checkId: checkId)
            guard let cipherData = Data(base64Encoded: remote.ciphertext_b64) else {
                errorMessage = "Invalid overflow check ciphertext."
                return
            }
            let plaintext = try await HybridPQVault.shared.importXWingEncryptedPayload(cipherData)
            if SaltExchangeSecurityCodeCodec.isEncryptedEnvelope(plaintext) {
                decodedPayload = .encryptedWithSecurityCode(envelopeData: plaintext)
                return
            }
            if let tokenStr = String(data: plaintext, encoding: .utf8),
               let token = try? CashuTokenV4Codec.decodeTokenString(tokenStr) {
                let lock = token.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first
                decodedPayload = .inlineV4Token(token, lockMetadata: lock)
            } else {
                errorMessage = "Could not unwrap overflow eCash check token."
            }
        } catch {
            errorMessage = "Overflow check lookup failed: \(error.localizedDescription)"
        }
    }
}
