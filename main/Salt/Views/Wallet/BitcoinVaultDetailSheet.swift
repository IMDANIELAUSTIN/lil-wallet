//
//  BitcoinVaultDetailSheet.swift
//  Salt
//
//  Sovereign Bitcoin Vault dashboard backed by BitcoinDevKit 3.2.0:
//  - Live confirmed/pending balance & Esplora sync
//  - Fresh single-use Receive QR + rotation
//  - Live PSBT signing + broadcast gated by BiometricSpendAuthorizer & Pre-Mainnet review
//  - Face ID-gated recovery phrase reveal & Argon2id/X-Wing/Shamir backup tools
//  - 3-way Import/Recover (BIP-39 Phrase, 2-of-3 Shamir Shares, or Argon2id+X-Wing Envelope)
//

import SwiftUI

struct BitcoinVaultDetailSheet: View {
    enum InitialMode {
        case dashboard
        case importRecovery
    }

    let initialMode: InitialMode

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance

    @State private var btcService = BitcoinWalletService.shared
    @State private var showSeedForge = false
    @State private var showImportSheet = false
    @State private var showRevealSheet = false

    // Send form
    @State private var recipientAddress = ""
    @State private var amountSatsText = ""
    @State private var mainnetReviewAck = false
    @State private var mainnetDrillAck = false
    @State private var isSending = false
    @State private var sendNotice: String?
    @State private var sendError: String?
    @State private var copiedAddress = false

    init(initialMode: InitialMode = .dashboard) {
        self.initialMode = initialMode
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let appColor = appearance.currentAppColor

        NavigationStack {
            List {
                headerSection(appFont: appFont, appColor: appColor)

                if btcService.hasSovereignWallet {
                    receiveSection(appFont: appFont, appColor: appColor)
                    sendSection(appFont: appFont, appColor: appColor)
                    transactionsSection(appFont: appFont)
                    securityAndRecoverySection(appFont: appFont, appColor: appColor)
                } else {
                    emptyVaultSection(appColor: appColor)
                }
            }
            .navigationTitle("Bitcoin Sovereign Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                if btcService.hasSovereignWallet {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await btcService.syncEsplora() }
                        } label: {
                            if btcService.isSyncing {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .accessibilityLabel("Sync Esplora")
                    }
                }
            }
            .sheet(isPresented: $showSeedForge) {
                DiceEntropySeedForgeSheet()
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showImportSheet) {
                BitcoinRecoveryImportSheet()
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showRevealSheet) {
                BitcoinRevealAndBackupSheet()
                    .environmentObject(appearance)
            }
            .onAppear {
                if initialMode == .importRecovery {
                    showImportSheet = true
                }
            }
            .task {
                if btcService.hasSovereignWallet && btcService.currentReceiveAddress.isEmpty {
                    try? await btcService.createOrLoadSovereignWallet()
                }
            }
        }
        .tint(appearance.getAppColor())
        .fontDesign(appFont)
    }

    @ViewBuilder
    private func headerSection(appFont: Font.Design, appColor: AppColor) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(btcService.selectedNetwork.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(btcService.selectedScriptStandard.shortBadge)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(appearance.getAppColor().opacity(0.15), in: Capsule())
                }

                Text("\(btcService.balance.totalSats) sats")
                    .font(.system(.title, design: .rounded).weight(.bold))
                Text("\(btcService.balance.btcFormatted) BTC · Confirmed: \(btcService.balance.confirmedSats) · Pending: \(btcService.balance.unconfirmedSats)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let msg = btcService.statusMessage {
                    Text(msg)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func emptyVaultSection(appColor: AppColor) -> some View {
        Section {
            Button {
                showSeedForge = true
            } label: {
                Label("Create 24-Word BIP-39 + BIP-84 Vault", systemImage: "shield.lefthalf.filled")
                    .font(.body.weight(.semibold))
            }
            .buttonStyle(SaltProminentButtonStyle(appColor: appColor, minHeight: 46, fullWidth: true))
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))

            Button {
                showImportSheet = true
            } label: {
                Label("Import / Recover Existing Wallet", systemImage: "arrow.down.doc")
                    .font(.body.weight(.medium))
            }
        } footer: {
            Text("Creates a 24-word BIP-39 recovery phrase with BIP-84 Native SegWit (bc1q/tb1q) by default, using Apple's hardware CSPRNG with optional 3D dual-dice entropy.")
        }
    }

    @ViewBuilder
    private func receiveSection(appFont: Font.Design, appColor: AppColor) -> some View {
        Section("Receive (Fresh Single-Use Address)") {
            let addr = btcService.currentReceiveAddress
            if !addr.isEmpty {
                if let qr = QRCodeImageGenerator.generate(from: "bitcoin:\(addr)", scale: 7) {
                    HStack {
                        Spacer()
                        AccessibleQRCodeCard(image: qr, size: 156, padding: 12, cornerRadius: 18)
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }
                Text(addr)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)

                HStack(spacing: 12) {
                    Button {
                        SaltSecretHygiene.copyEphemeralToPasteboard(addr, expirationSeconds: 180)
                        copiedAddress = true
                    } label: {
                        Label(copiedAddress ? "Copied" : "Copy", systemImage: copiedAddress ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        _ = btcService.rotateFreshReceiveAddress()
                        copiedAddress = false
                    } label: {
                        Label("Rotate Address", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder
    private func sendSection(appFont: Font.Design, appColor: AppColor) -> some View {
        let isMainnet = btcService.selectedNetwork == .mainnet
        let gateOk = !isMainnet || (mainnetReviewAck && mainnetDrillAck)

        Section {
            TextField("Recipient Bitcoin address (\(btcService.selectedNetwork.hrpPrefix)...)", text: $recipientAddress)
                .font(.caption.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)

            TextField("Amount (sats)", text: $amountSatsText)
                .keyboardType(.numberPad)

            Picker("Fee Rate", selection: $btcService.selectedFeePreset) {
                ForEach(btcService.feePresets) { preset in
                    Text("\(preset.label) · \(Int(preset.satPerVByte)) sat/vB").tag(preset)
                }
            }

            if isMainnet {
                Toggle("Mainnet cryptographic review acknowledged", isOn: $mainnetReviewAck)
                    .font(.caption)
                Toggle("Recovery tested on Signet/Testnet", isOn: $mainnetDrillAck)
                    .font(.caption)
            }

            if let sendError {
                Text(sendError)
                    .font(.caption)
                    .foregroundStyle(SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast))
            }
            if let sendNotice {
                Text(sendNotice)
                    .font(.caption)
                    .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
            }

            Button {
                authorizeAndSend()
            } label: {
                HStack {
                    Spacer()
                    if isSending {
                        ProgressView()
                    } else {
                        Label("Authorize & Sign (Face ID)", systemImage: "faceid")
                            .font(.subheadline.weight(.semibold))
                    }
                    Spacer()
                }
            }
            .buttonStyle(SaltProminentButtonStyle(appColor: appColor, minHeight: 44, fullWidth: true))
            .disabled(isSending || !gateOk || recipientAddress.isEmpty || (UInt64(amountSatsText) ?? 0) == 0)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
        } header: {
            Text("Send Bitcoin (On-Device PSBT Signing)")
        } footer: {
            Text("Transactions are signed on-device in memory using secp256k1 after Face ID/Passcode approval and broadcast directly via Esplora.")
        }
    }

    @ViewBuilder
    private func transactionsSection(appFont: Font.Design) -> some View {
        Section("Transactions") {
            if btcService.transactions.isEmpty {
                Text("No transactions observed on \(btcService.selectedNetwork.displayName) yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(btcService.transactions.prefix(15)) { tx in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tx.netSats >= 0 ? "+\(tx.netSats) sats" : "\(tx.netSats) sats")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(
                                    tx.netSats >= 0
                                    ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                                    : Color.primary
                                )
                            Text(tx.id)
                                .font(.caption2.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(tx.isConfirmed ? "Confirmed" : "Pending")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func securityAndRecoverySection(appFont: Font.Design, appColor: AppColor) -> some View {
        let posture = HybridPQVault.shared.securityPosture()

        Section("Security, Isolation & Recovery") {
            VStack(alignment: .leading, spacing: 6) {
                Label(posture.storageProtectionLabel, systemImage: "lock.shield.fill")
                    .font(.caption.weight(.semibold))
                Text(posture.onChainRealityNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let receipt = btcService.lastEntropyReceipt {
                    Text("Entropy: \(receipt.mode.displayName) · \(receipt.bitStrength)-bit (\(receipt.rollCount) rolls)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let layout = btcService.activeDerivationLayout {
                    Text("Architecture: \(layout.isolationMode.displayName) · \(layout.bitcoinAccountPath)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)

            Button {
                showRevealSheet = true
            } label: {
                Label("Reveal Recovery Phrase & Advanced Backups", systemImage: "key.viewfinder")
            }

            Button {
                showImportSheet = true
            } label: {
                Label("Recover / Replace Wallet from Backup", systemImage: "arrow.triangle.2.circlepath")
            }

            Button {
                showSeedForge = true
            } label: {
                Label("Forge New Sovereign Wallet", systemImage: "dice")
            }
        }
    }

    private func authorizeAndSend() {
        guard let sats = UInt64(amountSatsText.trimmingCharacters(in: .whitespacesAndNewlines)), sats > 0 else {
            sendError = BitcoinWalletError.insufficientFunds.localizedDescription
            return
        }
        sendError = nil
        sendNotice = nil
        isSending = true

        Task {
            defer { isSending = false }
            do {
                try await BiometricSpendAuthorizer.authorizeIfRequired(
                    action: .send,
                    reason: "Authorize sending \(sats) sats on \(btcService.selectedNetwork.displayName)."
                )
                let intent = try await btcService.sendBitcoin(
                    to: recipientAddress,
                    amountSats: sats,
                    feeRate: btcService.selectedFeePreset.satPerVByte
                )
                sendNotice = "Broadcasted! TxID: \(intent.chainTxHash ?? "submitted")"
                amountSatsText = ""
            } catch {
                sendError = error.localizedDescription
            }
        }
    }
}

// MARK: - Face ID Gated Reveal & Advanced Backups

private struct BitcoinRevealAndBackupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var btcService = BitcoinWalletService.shared

    @State private var revealedMnemonic: String?
    @State private var layout: SaltMultiChainDerivationLayout?
    @State private var shamirShares: [ShamirShare] = []
    @State private var backupPassword = ""
    @State private var includeXWing = true
    @State private var exportedJSON: String?
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if let revealedMnemonic {
                    Section("BIP-39 Recovery Phrase (Offline Only)") {
                        Text(revealedMnemonic)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                        Text("Never log, screenshot, or paste into cloud notes or AI tools.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if let layout {
                        Section("Derivation Layout") {
                            Text("Mode: \(layout.isolationMode.displayName)")
                                .font(.caption)
                            Text("Bitcoin: \(layout.bitcoinAccountPath)")
                                .font(.caption.monospaced())
                            if let evm = layout.evmAccountPath {
                                Text("Ethereum & Base: \(evm)")
                                    .font(.caption.monospaced())
                            }
                            if let cashu = layout.cashuNUT13PathPrefix {
                                Text("Cashu NUT-13: \(cashu)")
                                    .font(.caption.monospaced())
                                Text(CashuWalletService.mintCustodialRiskDisclosure)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Section("2-of-3 Shamir Split Shares (Optional)") {
                        Button("Generate 2-of-3 Shares") {
                            var data = Data(revealedMnemonic.utf8)
                            defer { SaltSecretHygiene.zeroize(&data) }
                            shamirShares = (try? ShamirSecretSharing.split(secret: data, threshold: 2, totalShares: 3)) ?? []
                        }
                        ForEach(shamirShares) { share in
                            HStack {
                                Text("Share \(share.index): \(share.encodedString)")
                                    .font(.caption2.monospaced())
                                    .lineLimit(2)
                                Spacer()
                                Button("Copy") {
                                    SaltSecretHygiene.copyEphemeralToPasteboard(share.encodedString)
                                    statusMessage = "Copied locally (expires in 60s)."
                                }
                                .font(.caption2.weight(.semibold))
                            }
                        }
                    }

                    Section("Argon2id + X-Wing Encrypted Backup") {
                        SecureField("Backup password (min 10 chars)", text: $backupPassword)
                        Toggle("Post-Quantum-Ready X-Wing Wrap", isOn: $includeXWing)
                        Button("Export Versioned Envelope") {
                            Task {
                                do {
                                    let payload = try await btcService.buildRecoveryBackupPayload()
                                    let data = try await SaltBackupCodec.exportEncryptedBackup(
                                        payload: payload,
                                        password: backupPassword,
                                        includeXWing: includeXWing
                                    )
                                    exportedJSON = String(data: data, encoding: .utf8)
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }
                        }
                        .disabled(backupPassword.count < 10)

                        if let exportedJSON {
                            ShareLink(item: exportedJSON) {
                                Label("Share Encrypted Backup", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                } else {
                    Section {
                        Button("Unlock with Face ID / Passcode") {
                            unlock()
                        }
                    }
                }

                if let errorMessage {
                    Section { Text(errorMessage).font(.caption).foregroundStyle(.red) }
                }
                if let statusMessage {
                    Section { Text(statusMessage).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Recovery & Backups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        revealedMnemonic = nil
                        backupPassword = ""
                        shamirShares = []
                        dismiss()
                    }
                }
            }
            .onAppear { unlock() }
        }
    }

    private func unlock() {
        errorMessage = nil
        Task {
            do {
                let res = try await btcService.revealRecoveryMaterial()
                revealedMnemonic = res.mnemonic
                layout = res.layout
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - 3-Way Recovery Import

private struct BitcoinRecoveryImportSheet: View {
    enum Method: String, CaseIterable, Identifiable {
        case phrase = "BIP-39 Phrase"
        case shamir = "2-of-3 Shamir"
        case envelope = "Encrypted Backup"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var btcService = BitcoinWalletService.shared
    @State private var method: Method = .phrase

    @State private var phraseInput = ""
    @State private var passphraseInput = ""
    @State private var scriptStandard: BitcoinScriptStandard = .bip84NativeSegWit
    @State private var isolationMode: SaltSeedIsolationMode = .unifiedMultiChain

    @State private var share1Input = ""
    @State private var share2Input = ""
    @State private var envelopeJSONInput = ""
    @State private var envelopePassword = ""

    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Recovery Method", selection: $method) {
                        ForEach(Method.allCases) { m in Text(m.rawValue).tag(m) }
                    }
                    .pickerStyle(.segmented)
                }

                switch method {
                case .phrase:
                    Section("12 or 24-Word BIP-39 Phrase") {
                        TextEditor(text: $phraseInput)
                            .frame(minHeight: 90)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        SecureField("Optional BIP-39 Passphrase", text: $passphraseInput)
                        Picker("Bitcoin Account Standard", selection: $scriptStandard) {
                            ForEach(BitcoinScriptStandard.allCases) { std in Text(std.displayName).tag(std) }
                        }
                        Picker("Seed Isolation", selection: $isolationMode) {
                            ForEach(SaltSeedIsolationMode.allCases) { mode in Text(mode.displayName).tag(mode) }
                        }
                    }

                case .shamir:
                    Section("Enter Any 2 Shamir Shares") {
                        TextField("salt-pqshare-v1-2of3-1-...", text: $share1Input)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        TextField("salt-pqshare-v1-2of3-2-...", text: $share2Input)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        SecureField("Optional BIP-39 Passphrase", text: $passphraseInput)
                        Picker("Bitcoin Account Standard", selection: $scriptStandard) {
                            ForEach(BitcoinScriptStandard.allCases) { std in Text(std.displayName).tag(std) }
                        }
                    }

                case .envelope:
                    Section("Argon2id + X-Wing Encrypted Backup") {
                        TextEditor(text: $envelopeJSONInput)
                            .frame(minHeight: 110)
                            .font(.caption.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        SecureField("Backup Password", text: $envelopePassword)
                        SecureField("Optional BIP-39 Passphrase", text: $passphraseInput)
                    }
                }

                if let errorMessage {
                    Section { Text(errorMessage).font(.caption).foregroundStyle(.red) }
                }

                Section {
                    Button {
                        performImport()
                    } label: {
                        HStack {
                            Spacer()
                            if isWorking { ProgressView() } else { Text("Recover Sovereign Vault").font(.body.weight(.semibold)) }
                            Spacer()
                        }
                    }
                    .disabled(isWorking)
                }
            }
            .navigationTitle("Recover Sovereign Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func performImport() {
        errorMessage = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                switch method {
                case .phrase:
                    try await btcService.importSovereignWallet(
                        mnemonicPhrase: phraseInput,
                        passphrase: passphraseInput,
                        scriptStandard: scriptStandard,
                        isolationMode: isolationMode
                    )
                case .shamir:
                    let s1 = try ShamirShare.parse(share1Input)
                    let s2 = try ShamirShare.parse(share2Input)
                    var secretData = try ShamirSecretSharing.reconstruct(shares: [s1, s2])
                    defer { SaltSecretHygiene.zeroize(&secretData) }
                    guard let phrase = String(data: secretData, encoding: .utf8) else {
                        throw BitcoinWalletError.invalidMnemonic
                    }
                    try await btcService.importSovereignWallet(
                        mnemonicPhrase: phrase,
                        passphrase: passphraseInput,
                        scriptStandard: scriptStandard,
                        isolationMode: isolationMode
                    )
                case .envelope:
                    guard let data = envelopeJSONInput.data(using: .utf8) else {
                        throw SaltBackupError.decryptionFailed
                    }
                    let payload = try await SaltBackupCodec.importEncryptedBackup(data, password: envelopePassword)
                    let std = BitcoinScriptStandard(rawValue: payload.scriptStandardRaw) ?? .bip84NativeSegWit
                    try await btcService.importSovereignWallet(
                        mnemonicPhrase: payload.mnemonicPhrase,
                        passphrase: passphraseInput,
                        scriptStandard: std,
                        isolationMode: payload.derivationLayout.isolationMode
                    )
                    if let cashuMeta = payload.cashuRecovery {
                        CashuWalletService.shared.restoreMintMetadata(from: cashuMeta)
                    }
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
