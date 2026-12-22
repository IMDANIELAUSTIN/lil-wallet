//
//  DiceEntropySeedForgeSheet.swift
//  Salt
//
//  Guided 4-step Sovereign Vault provisioning flow:
//  1. Configure (24-word BIP-39 + BIP-84 Native SegWit default, toggles for 12-word & BIP-86 Taproot,
//     Unified vs Isolated architecture, optional 3D Dual Dice supplement, optional BIP-39 Passphrase,
//     and Pre-Mainnet Cryptographic Review gate).
//  2. Optional 3D Dual-Dice Physics Supplement (CoreMotion + HKDF-SHA512 on top of SecRandomCopyBytes).
//  3. Recovery Phrase Write-Down & 3-Word Verification Quiz.
//  4. Vault Ready & Collapsible Advanced Recovery (2-of-3 Shamir Split + Argon2id/X-Wing Backup).
//

import SwiftUI

struct DiceEntropySeedForgeSheet: View {
    enum Step: Int {
        case configure = 1
        case diceSupplement = 2
        case verifyPhrase = 3
        case readyAndBackup = 4
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance

    @State private var btcService = BitcoinWalletService.shared
    @State private var entropyEngine = SensorDiceEntropyEngine()

    @State private var step: Step = .configure
    @State private var use24Words: Bool = true
    @State private var scriptStandard: BitcoinScriptStandard = .bip84NativeSegWit
    @State private var isolationMode: SaltSeedIsolationMode = .unifiedMultiChain
    @State private var useDualDiceSupplement: Bool = false
    @State private var showAdvancedOptions: Bool = false
    @State private var optionalPassphrase: String = ""

    // Pre-Mainnet gate
    @State private var mainnetReviewChecked: Bool = false
    @State private var mainnetRecoveryDrillChecked: Bool = false

    // 3D Dice state
    @State private var rollTrigger: Int = 0
    @State private var manualDie1: Int = 1
    @State private var manualDie2: Int = 6

    // Forged state (never logged or persisted unsealed)
    @State private var forgedWords: [String] = []
    @State private var quizIndices: [Int] = []
    @State private var quizChoices: [Int: [String]] = [:]
    @State private var quizAnswers: [Int: String] = [:]

    // Collapsible Advanced Recovery
    @State private var showAdvancedRecovery: Bool = false
    @State private var shamirShares: [ShamirShare] = []
    @State private var backupPassword: String = ""
    @State private var includeXWingWrap: Bool = true
    @State private var exportedBackupJSON: String?
    @State private var isWorking: Bool = false
    @State private var errorMessage: String?
    @State private var copiedNotice: String?

    var body: some View {
        let appFont = appearance.getAppFont()
        let appColor = appearance.currentAppColor

        NavigationStack {
            Group {
                switch step {
                case .configure:
                    configureStep(appFont: appFont, appColor: appColor)
                case .diceSupplement:
                    diceSupplementStep(appFont: appFont, appColor: appColor)
                case .verifyPhrase:
                    verifyPhraseStep(appFont: appFont, appColor: appColor)
                case .readyAndBackup:
                    readyAndBackupStep(appFont: appFont, appColor: appColor)
                }
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if step == .diceSupplement {
                        Button("Back") {
                            entropyEngine.stopMotionCapture()
                            step = .configure
                        }
                    } else {
                        Button("Close") {
                            entropyEngine.stopMotionCapture()
                            dismiss()
                        }
                    }
                }
            }
            .onDisappear {
                entropyEngine.stopMotionCapture()
            }
        }
        .tint(appearance.getAppColor())
        .fontDesign(appFont)
    }

    private var navigationTitle: String {
        switch step {
        case .configure: return "Create Sovereign Vault"
        case .diceSupplement: return "3D Dual-Dice Supplement"
        case .verifyPhrase: return "Verify Recovery Phrase"
        case .readyAndBackup: return "Vault Provisioned"
        }
    }

    // MARK: - Step 1: Configure

    @ViewBuilder
    private func configureStep(appFont: Font.Design, appColor: AppColor) -> some View {
        let isMainnet = btcService.selectedNetwork == .mainnet
        let mainnetGatePassed = !isMainnet || (mainnetReviewChecked && mainnetRecoveryDrillChecked)

        Form {
            Section {
                HStack {
                    Label(btcService.selectedNetwork.displayName, systemImage: "network")
                        .font(.system(.subheadline, design: appFont).weight(.semibold))
                    Spacer()
                    Text(isMainnet ? "Real Funds" : "Learning")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            (isMainnet ? Color.orange : Color.green).opacity(0.18),
                            in: Capsule()
                        )
                }

                if isMainnet {
                    Toggle("Independent cryptographic review acknowledged for real funds", isOn: $mainnetReviewChecked)
                        .font(.caption)
                    Toggle("I have verified a seed recovery drill on Signet or Testnet4", isOn: $mainnetRecoveryDrillChecked)
                        .font(.caption)
                }
            } header: {
                Text("Network")
            } footer: {
                if isMainnet {
                    Text("Before using real Mainnet funds, Salt requires acknowledging independent cryptographic review and recovery testing.")
                }
            }

            Section {
                Picker("Recovery Phrase Length", selection: $use24Words) {
                    Text("24 Words (256-bit · Default)").tag(true)
                    Text("12 Words (128-bit)").tag(false)
                }

                Picker("Bitcoin Account Standard", selection: $scriptStandard) {
                    ForEach(BitcoinScriptStandard.allCases) { std in
                        Text(std.displayName).tag(std)
                    }
                }

                Text(scriptStandard.securityNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("BIP-39 Phrase + Bitcoin Account")
            } footer: {
                Text("BIP-39 generates your recovery phrase; BIP-84 defines your Native SegWit account. 24 words provides 256-bit initial entropy vs. 128-bit for 12 words; both resist guessing, and neither makes Bitcoin quantum-proof.")
            }

            Section {
                Picker("Seed Architecture", selection: $isolationMode) {
                    ForEach(SaltSeedIsolationMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Text(isolationMode.summaryDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if isolationMode == .unifiedMultiChain {
                    Label(SaltSeedIsolationMode.unifiedRiskWarning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast))
                }
            } header: {
                Text("Multi-Chain Isolation")
            }

            Section {
                Toggle("Supplement with 3D Dual Dice (Advanced)", isOn: $useDualDiceSupplement)

                DisclosureGroup("Advanced Options", isExpanded: $showAdvancedOptions) {
                    SecureField("Optional BIP-39 Passphrase (25th Word)", text: $optionalPassphrase)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    Text("Memory-only passphrase. Salt never stores it — losing this passphrase permanently locks the derived wallet.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Entropy & Protection")
            } footer: {
                Text("Apple's hardware CSPRNG (`SecRandomCopyBytes`) is always primary. Secure Enclave seals keys at rest using P-256 + ML-KEM-768, while on-device secp256k1 signatures execute in memory.")
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast))
                }
            }

            Section {
                Button {
                    if useDualDiceSupplement {
                        entropyEngine.reset()
                        entropyEngine.startMotionCapture()
                        step = .diceSupplement
                    } else {
                        forgeWithAppleCSPRNG()
                    }
                } label: {
                    HStack {
                        Spacer()
                        if isWorking {
                            ProgressView()
                        } else {
                            Text(useDualDiceSupplement ? "Continue to 3D Dual Dice" : "Create Vault with Apple CSPRNG")
                                .font(.body.weight(.semibold))
                        }
                        Spacer()
                    }
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appColor, minHeight: 48, fullWidth: true))
                .disabled(!mainnetGatePassed || isWorking)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            }
        }
    }

    // MARK: - Step 2: 3D Dual Dice Supplement

    @ViewBuilder
    private func diceSupplementStep(appFont: Font.Design, appColor: AppColor) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                DicePhysicsTraySceneView(
                    rollTrigger: rollTrigger,
                    gravity: entropyEngine.currentGravity,
                    shakeMagnitude: entropyEngine.latestShakeMagnitude,
                    accentColor: appearance.getAppColor(),
                    onRollSettled: { sample in
                        entropyEngine.ingestDiceRoll(sample)
                    }
                )
                .frame(height: 270)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )

                VStack(spacing: 8) {
                    ProgressView(value: entropyEngine.readinessProgress)
                        .tint(appearance.getAppColor())

                    HStack {
                        Label("\(entropyEngine.rollCount) rolls", systemImage: "dice.fill")
                        Spacer()
                        Label("\(entropyEngine.sensorFrameCount) sensor frames", systemImage: "gyroscope")
                        Spacer()
                        Text(String(format: "%.0f bits mixed", entropyEngine.estimatedPhysicalEntropyBitsSafe))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Button {
                        rollTrigger += 1
                    } label: {
                        Label("Roll 3D Dice", systemImage: "dice.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, horizontalPadding: 14, verticalPadding: 10, minHeight: 44))

                    Button {
                        forgeWithHybridDiceEntropy()
                    } label: {
                        if isWorking {
                            ProgressView()
                        } else {
                            Text(entropyEngine.rollCount >= SensorDiceEntropyEngine.targetDualDiceRolls
                                 ? "Forge Recovery Phrase"
                                 : "Forge Now (CSPRNG + Dice)")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .buttonStyle(SaltProminentButtonStyle(appColor: appColor, minHeight: 44, fullWidth: true))
                    .disabled(isWorking)
                }

                GroupBox("Physical Casino Dice Entry (Optional)") {
                    HStack(spacing: 12) {
                        Picker("Die 1", selection: $manualDie1) {
                            ForEach(1...6, id: \.self) { Text("D1: \($0)").tag($0) }
                        }
                        .pickerStyle(.menu)

                        Picker("Die 2", selection: $manualDie2) {
                            ForEach(1...6, id: \.self) { Text("D2: \($0)").tag($0) }
                        }
                        .pickerStyle(.menu)

                        Button("Add Roll") {
                            entropyEngine.ingestManualCasinoDice(die1: manualDie1, die2: manualDie2)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Text("Physical dice and CoreMotion frames are cryptographically mixed with 64 bytes from Apple's `SecRandomCopyBytes` via `HKDF<SHA512>`.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
        }
    }

    // MARK: - Step 3: Verify Phrase

    @ViewBuilder
    private func verifyPhraseStep(appFont: Font.Design, appColor: AppColor) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Write these \(forgedWords.count) words down offline. Never share with cloud backups, screenshots, or AI.", systemImage: "eye.slash.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(Array(forgedWords.enumerated()), id: \.offset) { idx, word in
                        HStack(spacing: 6) {
                            Text("\(idx + 1).")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 24, alignment: .trailing)
                            Text(word)
                                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                Divider()

                Text("Quick Recovery Check")
                    .font(.headline)
                Text("Select the matching word for each position to confirm your written backup:")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(quizIndices, id: \.self) { wordIndex in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Word #\(wordIndex + 1)")
                            .font(.caption.weight(.semibold))
                        HStack(spacing: 8) {
                            ForEach(quizChoices[wordIndex] ?? [], id: \.self) { option in
                                let selected = quizAnswers[wordIndex] == option
                                Button(option) {
                                    quizAnswers[wordIndex] = option
                                }
                                .buttonStyle(SaltSelectableChipButtonStyle(isSelected: selected, appColor: appColor))
                            }
                        }
                    }
                }

                Button {
                    Task {
                        try? await btcService.markBackupVerified()
                        step = .readyAndBackup
                    }
                } label: {
                    Text("Confirm Written Backup")
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appColor, minHeight: 48, fullWidth: true))
                .disabled(!isQuizPassed)
            }
            .padding()
        }
    }

    // MARK: - Step 4: Ready & Collapsible Advanced Recovery

    @ViewBuilder
    private func readyAndBackupStep(appFont: Font.Design, appColor: AppColor) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.title)
                        .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(forgedWords.count)-Word \(scriptStandard.displayName)")
                            .font(.headline)
                        Text(btcService.selectedNetwork.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                GroupBox("First Fresh Receive Address") {
                    Text(btcService.currentReceiveAddress)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let layout = btcService.activeDerivationLayout {
                    GroupBox("Separated Derivation Layout") {
                        VStack(alignment: .leading, spacing: 6) {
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
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                DisclosureGroup("Advanced Recovery Options", isExpanded: $showAdvancedRecovery) {
                    VStack(alignment: .leading, spacing: 14) {
                        // 2-of-3 Shamir Split
                        VStack(alignment: .leading, spacing: 8) {
                            Text("2-of-3 Shamir Split Shares (GF(2^8))")
                                .font(.subheadline.weight(.semibold))
                            Text("Any 2 shares recover your wallet. A single share reveals zero bits even to a quantum computer.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            Button("Generate 2-of-3 Shares") {
                                generateShamirShares()
                            }
                            .buttonStyle(.bordered)

                            ForEach(shamirShares) { share in
                                HStack {
                                    Text("Share \(share.index)/\(share.totalShares): \(share.encodedString)")
                                        .font(.caption2.monospaced())
                                        .lineLimit(2)
                                    Spacer()
                                    Button("Copy") {
                                        SaltSecretHygiene.copyEphemeralToPasteboard(share.encodedString)
                                        copiedNotice = "Share #\(share.index) copied locally (expires in 60s)."
                                    }
                                    .font(.caption2.weight(.semibold))
                                }
                                .padding(8)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }

                        Divider()

                        // Argon2id + Post-Quantum-Ready X-Wing Backup
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Argon2id + X-Wing Encrypted Backup")
                                .font(.subheadline.weight(.semibold))
                            Text("Uses RFC 9106 Argon2id (32 MiB) + optional X-Wing (ML-KEM-768 + X25519) post-quantum-ready wrapping and preserves Cashu mint metadata.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            SecureField("Backup password (min 10 chars)", text: $backupPassword)
                                .textFieldStyle(.roundedBorder)
                            Toggle("Post-Quantum-Ready X-Wing Wrap", isOn: $includeXWingWrap)
                                .font(.caption)

                            Button("Export Encrypted Backup") {
                                exportEncryptedBackup()
                            }
                            .buttonStyle(.bordered)
                            .disabled(backupPassword.count < 10 || isWorking)

                            if let exportedBackupJSON {
                                HStack {
                                    ShareLink(item: exportedBackupJSON) {
                                        Label("Share Encrypted Envelope", systemImage: "square.and.arrow.up")
                                    }
                                    Spacer()
                                    Button("Copy JSON") {
                                        SaltSecretHygiene.copyEphemeralToPasteboard(exportedBackupJSON)
                                        copiedNotice = "Encrypted backup copied locally (expires in 60s)."
                                    }
                                }
                                .font(.caption.weight(.semibold))
                            }
                        }
                    }
                    .padding(.top, 8)
                }

                if let copiedNotice {
                    Text(copiedNotice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button("Done") {
                    forgedWords.removeAll()
                    shamirShares.removeAll()
                    optionalPassphrase = ""
                    backupPassword = ""
                    dismiss()
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appColor, minHeight: 48, fullWidth: true))
            }
            .padding()
        }
    }

    // MARK: - Actions

    private var isQuizPassed: Bool {
        guard !quizIndices.isEmpty else { return false }
        return quizIndices.allSatisfy { idx in
            quizAnswers[idx] == forgedWords[idx]
        }
    }

    private func forgeWithAppleCSPRNG() {
        errorMessage = nil
        isWorking = true
        let byteCount = use24Words ? 32 : 16
        Task {
            defer { isWorking = false }
            do {
                var (entropy, receipt) = try SensorDiceEntropyEngine.generateCSPRNGEntropy(byteCount: byteCount)
                defer { SaltSecretHygiene.zeroize(&entropy) }
                let phrase = try await btcService.provisionSovereignWallet(
                    entropy: entropy,
                    passphrase: optionalPassphrase,
                    scriptStandard: scriptStandard,
                    isolationMode: isolationMode,
                    entropyReceipt: receipt
                )
                prepareVerificationQuiz(phrase: phrase)
                step = .verifyPhrase
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func forgeWithHybridDiceEntropy() {
        errorMessage = nil
        isWorking = true
        entropyEngine.stopMotionCapture()
        let byteCount = use24Words ? 32 : 16
        Task {
            defer { isWorking = false }
            do {
                var (entropy, receipt) = try entropyEngine.finalizeMixedEntropy(byteCount: byteCount)
                defer { SaltSecretHygiene.zeroize(&entropy) }
                let phrase = try await btcService.provisionSovereignWallet(
                    entropy: entropy,
                    passphrase: optionalPassphrase,
                    scriptStandard: scriptStandard,
                    isolationMode: isolationMode,
                    entropyReceipt: receipt
                )
                prepareVerificationQuiz(phrase: phrase)
                step = .verifyPhrase
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func prepareVerificationQuiz(phrase: String) {
        let words = phrase.split(separator: " ").map(String.init)
        forgedWords = words
        let picked = Array((0..<words.count).shuffled().prefix(3)).sorted()
        quizIndices = picked
        quizAnswers = [:]
        var choicesMap: [Int: [String]] = [:]
        for idx in picked {
            let distractors = words.enumerated()
                .filter { $0.offset != idx && $0.element != words[idx] }
                .map(\.element)
                .shuffled()
                .prefix(2)
            choicesMap[idx] = ([words[idx]] + distractors).shuffled()
        }
        quizChoices = choicesMap
    }

    private func generateShamirShares() {
        Task {
            do {
                let revealed = try await btcService.revealRecoveryMaterial()
                var phraseData = Data(revealed.mnemonic.utf8)
                defer { SaltSecretHygiene.zeroize(&phraseData) }
                shamirShares = try ShamirSecretSharing.split(secret: phraseData, threshold: 2, totalShares: 3)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func exportEncryptedBackup() {
        isWorking = true
        errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                let payload = try await btcService.buildRecoveryBackupPayload()
                let data = try await SaltBackupCodec.exportEncryptedBackup(
                    payload: payload,
                    password: backupPassword,
                    includeXWing: includeXWingWrap
                )
                exportedBackupJSON = String(data: data, encoding: .utf8)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private extension SensorDiceEntropyEngine {
    var estimatedPhysicalEntropyBitsSafe: Double {
        estimatedPhysicalBits
    }
}
