//
//  PayDetentSheet.swift
//  Salt
//
//  1:1 Orchard Pay half/large detent sheet adapted for Salt with Bitcoin / Ethereum / eCash switching,
//  live camera QR scanning (universal iPhone/iPad), and native CoreNFC tag reading on iPhone.
//

import SwiftUI
import CoreData
#if canImport(UIKit)
import UIKit
#endif

struct PayDetentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject var wallet: Wallet
    @EnvironmentObject var appearance: Appearance

    @AppStorage("selectedPaymentAssetRail") private var selectedAssetRaw: String = WalletAssetRail.ethereum.rawValue
    @State private var selectedAsset: WalletAssetRail = .ethereum
    @State private var cameraState: ScannerCameraState = .ready
    @State private var isProcessing = false
    @State private var errorMessage: String?
    @State private var decodedPayload: DecodedPaymentPayload?
    @State private var copiedValue = false
    @State private var watchedConfirmation = false
    @State private var nfcController = NFCNDEFScannerController()
    @State private var showMoneyOrderSheet = false
    @State private var showWriteCheckSheet = false
    @State private var showBluetoothTransferSheet = false
    @State private var activeMoneyOrderURL: URL?
    @State private var activeEncryptedEnvelope: Data?
    @State private var scannedPayCardPayload: MultiAddressPayCardPayload?
    @State private var cashuClaimStatus: String?

    private static let cornerRadius: CGFloat = 28

    private var captionText: String {
        switch selectedAsset {
        case .ethereum:
            return "Place an Ethereum address or WalletConnect QR code in frame to pay."
        case .bitcoin:
            return "Place a Bitcoin or Lightning QR code in frame to pay."
        case .ecash:
            return "Place an eCash QR code in frame to redeem it into your wallet."
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WalletAssetSegmentedPicker(selectedAsset: $selectedAsset)
                    .padding(.top, 8)

                Spacer(minLength: OrchardDesign.Spacing.nano)

                if let decodedPayload {
                    ScannedPayloadResultCard(
                        payload: decodedPayload,
                        copiedValue: copiedValue,
                        watchedConfirmation: watchedConfirmation,
                        cashuClaimStatus: cashuClaimStatus,
                        onOpenExternal: { url in
                            Task {
                                do {
                                    try await BiometricSpendAuthorizer.authorizeIfRequired(
                                        action: .payment,
                                        reason: "Authenticate to open this external payment request."
                                    )
                                    openURL(url)
                                } catch {
                                    cashuClaimStatus = error.localizedDescription
                                }
                            }
                        },
                        onClaimCashu: { payload in handleClaimDecodedCashu(payload) },
                        onCopy: { copyDecodedValue(decodedPayload.primaryDisplayValue) },
                        onWatchAddress: { address in watchEthereumAddress(address) },
                        onScanAgain: { resetScanner() }
                    )
                    .padding(.horizontal, OrchardDesign.Spacing.small)
                } else {
                    PayCameraViewfinder(
                        cameraState: cameraState,
                        isProcessing: isProcessing,
                        cornerRadius: Self.cornerRadius,
                        onDecoded: handleScannedString,
                        onCameraStateChange: { state in cameraState = state }
                    )
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 256)
                    .padding(.horizontal, OrchardDesign.Spacing.standard)
                }

                Spacer(minLength: OrchardDesign.Spacing.nano)

                VStack(spacing: 10) {
                    if decodedPayload == nil {
                        Text(errorMessage ?? nfcController.errorMessage ?? captionText)
                            .font(.subheadline)
                            .foregroundStyle(
                                (errorMessage != nil || nfcController.errorMessage != nil)
                                    ? SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast)
                                    : Color.secondary
                            )
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 38, alignment: .top)
                            .animation(OrchardMotion.snappy, value: errorMessage)
                            .animation(OrchardMotion.snappy, value: nfcController.errorMessage)

                        PaySecondaryInputRow(
                            showsNFC: nfcController.isAvailableForDisplay,
                            appColor: appearance.currentAppColor,
                            onTapNFC: {
                                OrchardMotion.HapticStyle.light.fire()
                                nfcController.beginScan(
                                    prompt: "Hold your iPhone near an NFC tag or card to read a payment code.",
                                    onPayload: { payload in
                                        handleScannedString(payload)
                                    }
                                )
                            },
                            onTapBluetooth: {
                                OrchardMotion.HapticStyle.light.fire()
                                showBluetoothTransferSheet = true
                            },
                            onTapPaste: {
                                if let pasted = UIPasteboard.general.string {
                                    handleScannedString(pasted)
                                } else {
                                    OrchardMotion.HapticStyle.warning.fire()
                                    errorMessage = "Clipboard is empty."
                                }
                            }
                        )

                        if selectedAsset == .ecash {
                            HStack(spacing: 10) {
                                Button {
                                    showMoneyOrderSheet = true
                                } label: {
                                    Label("Claim Money Order", systemImage: "wave.3.right")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 12, verticalPadding: 8, minHeight: 36))

                                Button {
                                    showWriteCheckSheet = true
                                } label: {
                                    Label("Write eCash Check", systemImage: "signature")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 12, verticalPadding: 8, minHeight: 36))
                            }
                        }
                    }
                }
                .padding(.horizontal, OrchardDesign.Spacing.standard)
                .padding(.bottom, OrchardDesign.Spacing.small)
            }
            .navigationTitle("Scan Code to Pay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
            .sheet(isPresented: $showMoneyOrderSheet) {
                ReceiveECashMoneyOrderSheet(
                    initialUniversalLinkURL: activeMoneyOrderURL,
                    initialEncryptedEnvelope: activeEncryptedEnvelope
                )
                .environmentObject(appearance)
            }
            .sheet(isPresented: $showWriteCheckSheet) {
                WriteECashCheckSheet()
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showBluetoothTransferSheet) {
                BluetoothTransferSheet(initialTab: .send, prefilledAsset: selectedAsset)
                    .environmentObject(appearance)
            }
            .sheet(item: $scannedPayCardPayload) { cardPayload in
                TapToPayCardSheet(cardPayload: cardPayload)
                    .environmentObject(wallet)
                    .environmentObject(appearance)
            }
            .onAppear {
                selectedAsset = WalletAssetRail(rawValue: selectedAssetRaw) ?? .ethereum
            }
            .onChange(of: selectedAsset) { _, newValue in
                selectedAssetRaw = newValue.rawValue
                errorMessage = nil
                nfcController.errorMessage = nil
            }
            .onDisappear {
                nfcController.cancel()
            }
        }
    }

    private func handleScannedString(_ raw: String) {
        guard !isProcessing else { return }
        isProcessing = true
        errorMessage = nil

        if let parsed = WalletQRPayloadParser.parse(raw) {
            if case .saltMultiAddressPayCard(let cardPayload) = parsed.kind {
                OrchardMotion.perform(.success, animation: OrchardMotion.snappy) {
                    isProcessing = false
                    scannedPayCardPayload = cardPayload
                }
                return
            }
            OrchardMotion.perform(.success, animation: OrchardMotion.snappy) {
                selectedAsset = parsed.suggestedRail
                decodedPayload = parsed
                copiedValue = false
                watchedConfirmation = false
                cashuClaimStatus = nil
                isProcessing = false
            }
        } else {
            OrchardMotion.HapticStyle.warning.fire()
            isProcessing = false
            switch selectedAsset {
            case .ethereum:
                errorMessage = "That code isn't a valid Ethereum address or WalletConnect URI."
            case .bitcoin:
                errorMessage = "That code isn't a valid Bitcoin address or Lightning invoice."
            case .ecash:
                errorMessage = "That code isn't a redeemable eCash token."
            }
        }
    }

    private func handleClaimDecodedCashu(_ payload: DecodedPaymentPayload) {
        switch payload.kind {
        case .cashuEncryptedEnvelope(let envelopeData):
            activeMoneyOrderURL = nil
            activeEncryptedEnvelope = envelopeData
            showMoneyOrderSheet = true
        case .cashuMoneyOrderURL(let urlString, _):
            activeEncryptedEnvelope = nil
            activeMoneyOrderURL = URL(string: urlString)
            showMoneyOrderSheet = true
        case .cashuToken(let tokenStr):
            Task {
                do {
                    let token = try CashuTokenV4Codec.decodeTokenString(tokenStr)
                    let lock = token.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first
                    let outcome = try await CashuWalletService.shared.receiveAndOptionallyAutoRedeemToken(
                        token,
                        lock: lock,
                        sourceDescription: "QR / Paste Claim",
                        requireDeviceAuth: true
                    )
                    if outcome.settledSats > 0 {
                        cashuClaimStatus = "Transferred & auto-redeemed +\(outcome.settledSats) sats into Salt Cashu vault."
                    } else {
                        cashuClaimStatus = "Transferred \(outcome.receipt.amountSats) sats onto device (\(outcome.receipt.status.displayLabel))."
                    }
                    OrchardMotion.HapticStyle.success.fire()
                } catch {
                    cashuClaimStatus = error.localizedDescription
                }
            }
        case .cashuPaymentRequest:
            showWriteCheckSheet = true
        default:
            break
        }
    }

    private func copyDecodedValue(_ value: String) {
        UIPasteboard.general.string = value
        OrchardMotion.perform(.success, animation: OrchardMotion.snappy) {
            copiedValue = true
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedValue = false
        }
    }

    private func watchEthereumAddress(_ address: String) {
        let fetchRequest: NSFetchRequest<WalletAddress> = WalletAddress.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "address ==[c] %@", address)
        let existing = (try? viewContext.fetch(fetchRequest)) ?? []

        if existing.isEmpty {
            let entry = WalletAddress(context: viewContext)
            entry.createdAt = Date()
            entry.name = address.lowercased().hasSuffix(".eth") ? address : "Watched Wallet"
            entry.address = address
            try? viewContext.save()
        }

        wallet.currentWalletAddress = address
        wallet.reload(reset: true, refresh: false)
        OrchardMotion.perform(.success, animation: OrchardMotion.snappy) {
            watchedConfirmation = true
        }
    }

    private func resetScanner() {
        OrchardMotion.perform(.selection, animation: OrchardMotion.snappy) {
            decodedPayload = nil
            errorMessage = nil
            copiedValue = false
            watchedConfirmation = false
        }
    }
}

private struct PayCameraViewfinder: View {
    let cameraState: ScannerCameraState
    let isProcessing: Bool
    let cornerRadius: CGFloat
    let onDecoded: @MainActor (String) -> Void
    let onCameraStateChange: @MainActor (ScannerCameraState) -> Void

    var body: some View {
        ZStack {
            #if os(iOS)
            SaltQRScannerView(
                isPaused: isProcessing,
                onDecodedPayload: onDecoded,
                onCameraStateChange: onCameraStateChange
            )
            #else
            Color.black
            #endif

            if cameraState != .ready {
                Color.black.opacity(0.88)
                VStack(spacing: 10) {
                    Image(systemName: cameraState == .permissionRequired ? "camera.fill" : "qrcode.viewfinder")
                        .font(.system(size: 38, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))

                    Text(fallbackStatusLabel)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }
            }

            if isProcessing {
                Rectangle().fill(.black.opacity(0.55))
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            ScannerCornerBrackets(armLength: 28, cornerRadius: cornerRadius)
                .stroke(
                    .white.opacity(isProcessing ? 0.35 : 0.9),
                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .accessibilityIgnoresInvertColors(true)
        .animation(OrchardMotion.snappy, value: isProcessing)
    }

    private var fallbackStatusLabel: String {
        switch cameraState {
        case .ready:
            return ""
        case .permissionRequired:
            return "Allow camera access in Settings or paste a code below."
        case .unavailable:
            return "Camera unavailable here — paste or use NFC on iPhone."
        case .failed(let message):
            return message
        }
    }
}

private struct PaySecondaryInputRow: View {
    let showsNFC: Bool
    let appColor: AppColor
    let onTapNFC: () -> Void
    let onTapBluetooth: () -> Void
    let onTapPaste: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if showsNFC {
                Button(action: onTapNFC) {
                    Label("NFC", systemImage: "wave.3.right")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, horizontalPadding: 12, verticalPadding: 8, minHeight: 36))
            }

            Button(action: onTapBluetooth) {
                Label("Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, horizontalPadding: 12, verticalPadding: 8, minHeight: 36))

            Button(action: onTapPaste) {
                Label("Paste", systemImage: "doc.on.clipboard")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, horizontalPadding: 12, verticalPadding: 8, minHeight: 36))
        }
    }
}

private struct ScannedPayloadResultCard: View {
    @EnvironmentObject private var appearance: Appearance
    let payload: DecodedPaymentPayload
    let copiedValue: Bool
    let watchedConfirmation: Bool
    let cashuClaimStatus: String?
    let onOpenExternal: (URL) -> Void
    let onClaimCashu: (DecodedPaymentPayload) -> Void
    let onCopy: () -> Void
    let onWatchAddress: (String) -> Void
    let onScanAgain: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text(payload.title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(Color.appPrimary)

                if let detail = payload.detailLine {
                    Text(detail)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Text(payload.primaryDisplayValue)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )

            if let cashuClaimStatus {
                Text(cashuClaimStatus)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 10) {
                if payload.suggestedRail == .ecash {
                    Button {
                        onClaimCashu(payload)
                    } label: {
                        Label(
                            {
                                switch payload.kind {
                                case .cashuPaymentRequest:
                                    return "Fulfill via eCash Card"
                                case .cashuEncryptedEnvelope:
                                    return "Unlock with Security Code"
                                default:
                                    return "Authenticate & Claim"
                                }
                            }(),
                            systemImage: {
                                if case .cashuEncryptedEnvelope = payload.kind {
                                    return "lock.open.fill"
                                }
                                return "banknote.fill"
                            }()
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryCapsuleButtonStyle(appColor: appearance.currentAppColor))
                } else if let url = payload.openURL {
                    Button {
                        onOpenExternal(url)
                    } label: {
                        Label(
                            payload.suggestedRail == .ethereum ? "Open in Wallet App" : "Open in Bitcoin App",
                            systemImage: "arrow.up.forward.app"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryCapsuleButtonStyle(appColor: appearance.currentAppColor))
                }

                HStack(spacing: 10) {
                    Button(action: onCopy) {
                        Label(copiedValue ? "Copied" : "Copy", systemImage: copiedValue ? "checkmark" : "doc.on.doc")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, minHeight: 42, fullWidth: true))

                    if let watchAddress = payload.watchableEthereumAddress {
                        Button {
                            onWatchAddress(watchAddress)
                        } label: {
                            Label(watchedConfirmation ? "Watching" : "Watch Wallet", systemImage: watchedConfirmation ? "checkmark.circle.fill" : "eye")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, minHeight: 42, fullWidth: true))
                        .disabled(watchedConfirmation)
                    }
                }

                Button("Scan Again", action: onScanAgain)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
    }
}
