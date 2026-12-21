//
//  ConfigurePayCardSheet.swift
//  Salt
//
//  Preconfigures a blank NTAG215 (504B) NFC card with multiple receive addresses
//  (Bitcoin, Ethereum, Base USDC, Cashu eCash, and optional Polygon/Solana/XRP slots)
//  plus a Universal Link trigger and Reversible 4-Byte PWD Lock (default) or opt-in Permanent Lock.
//

import SwiftUI

struct ConfigurePayCardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var wallet: Wallet
    @EnvironmentObject private var appearance: Appearance

    @State private var btcService = BitcoinWalletService.shared
    @State private var ethService = EthereumWalletService.shared
    @State private var cashuService = CashuWalletService.shared
    @State private var nfcController = NFCNDEFScannerController.shared

    @State private var cardLabel: String = "Salt Pay Card"
    @State private var includeBitcoin: Bool = true
    @State private var bitcoinAddress: String = ""

    @State private var includeEthereum: Bool = true
    @State private var includeBaseUSDC: Bool = true
    @State private var includePolygonMatic: Bool = false
    @State private var evmAddress: String = ""

    @State private var includeCashu: Bool = true
    @State private var cashuMintURL: String = ""
    @State private var cashuP2PKHex: String = ""

    @State private var includeSolana: Bool = false
    @State private var solanaAddress: String = ""
    @State private var includeXRP: Bool = false
    @State private var xrpAddress: String = ""
    @State private var xrpDestinationTagText: String = ""

    // Default per user selection: Reversible 4-Byte PWD Lock (1), with opt-in Permanent Lock (2)
    @State private var hardwareLockModeIndex: Int = 1
    @State private var writePassword: String = "4242"
    @State private var showPermanentLockConfirmation = false
    @State private var isWriting = false
    @State private var sliderResetToken = UUID()
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var generatedPreviewURL: String?

    private var currentPayload: MultiAddressPayCardPayload {
        var nets: Set<SaltCardSupportedNetwork> = []
        if includeBitcoin { nets.insert(.bitcoin) }
        if includeEthereum { nets.insert(.ethereum) }
        if includeBaseUSDC { nets.insert(.baseUSDC) }
        if includePolygonMatic { nets.insert(.polygonMatic) }
        if includeCashu { nets.insert(.cashuECash) }
        if includeSolana { nets.insert(.solana) }
        if includeXRP { nets.insert(.xrp) }

        return MultiAddressPayCardPayload(
            label: cardLabel,
            enabledNetworks: nets,
            bitcoinAddress: includeBitcoin ? bitcoinAddress : nil,
            evmAddress: (includeEthereum || includeBaseUSDC || includePolygonMatic) ? evmAddress : nil,
            cashuMintURL: includeCashu ? cashuMintURL : nil,
            cashuP2PKPubkeyHex: includeCashu && !cashuP2PKHex.isEmpty ? cashuP2PKHex : nil,
            solanaAddress: includeSolana ? solanaAddress : nil,
            xrpAddress: includeXRP ? xrpAddress : nil,
            xrpDestinationTag: includeXRP ? UInt32(xrpDestinationTagText.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
        )
    }

    private var encodedPreviewResult: (url: String?, bytes: Int, error: String?) {
        do {
            let url = try MultiAddressNFCCardCodec.encodeUniversalLink(currentPayload)
            let bytes = MultiAddressNFCCardCodec.estimateRecord1NDEFBytes(urlString: url)
            return (url, bytes, nil)
        } catch {
            return (nil, 0, error.localizedDescription)
        }
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let accent = appearance.getAppColor()
        let preview = encodedPreviewResult

        NavigationStack {
            Form {
                Section {
                    TextField("Card / Business Name (max 24 chars)", text: $cardLabel)
                        .font(.system(.body, design: appFont))

                    Button {
                        autoFillFromSaltVaults()
                    } label: {
                        Label("Auto-Fill My Salt Addresses", systemImage: "wand.and.stars")
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                    }
                    .foregroundStyle(SaltAccessiblePalette.accessibleAccentText(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast))
                } header: {
                    Text("Card Identity")
                }

                Section {
                    Toggle("Bitcoin (\(btcService.selectedNetwork.displayName))", isOn: $includeBitcoin)
                        .font(.system(.body, design: appFont))
                    if includeBitcoin {
                        TextField("bc1... / tb1... address", text: $bitcoinAddress)
                            .font(.system(.caption, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    }

                    Toggle("Ethereum", isOn: $includeEthereum)
                        .font(.system(.body, design: appFont))
                    Toggle("Base Network (USDC)", isOn: $includeBaseUSDC)
                        .font(.system(.body, design: appFont))
                    Toggle("Polygon ($MATIC · Card Slot)", isOn: $includePolygonMatic)
                        .font(.system(.body, design: appFont))

                    if includeEthereum || includeBaseUSDC || includePolygonMatic {
                        TextField("Shared EVM 0x... address", text: $evmAddress)
                            .font(.system(.caption, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    }

                    Toggle("Cashu eCash", isOn: $includeCashu)
                        .font(.system(.body, design: appFont))
                    if includeCashu {
                        TextField("Mint URL (https://...)", text: $cashuMintURL)
                            .font(.system(.caption, design: appFont))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .keyboardType(.URL)
                        TextField("Optional P2PK Key (02.../03...)", text: $cashuP2PKHex)
                            .font(.system(.caption, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    }
                } header: {
                    Text("Supported Networks on Card")
                } footer: {
                    Text("Ethereum, Base USDC, and Polygon share one compact 20-byte EVM slot on the card to preserve NTAG215 memory.")
                }

                Section {
                    Toggle("Solana ($SOL · Future Slot)", isOn: $includeSolana)
                        .font(.system(.body, design: appFont))
                    if includeSolana {
                        TextField("Solana Base58 address", text: $solanaAddress)
                            .font(.system(.caption, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    }

                    Toggle("XRP ($XRP · Future Slot)", isOn: $includeXRP)
                        .font(.system(.body, design: appFont))
                    if includeXRP {
                        TextField("r... Classic address", text: $xrpAddress)
                            .font(.system(.caption, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        TextField("Destination Tag (optional)", text: $xrpDestinationTagText)
                            .font(.system(.caption, design: .monospaced))
                            .keyboardType(.numberPad)
                    }
                } header: {
                    Text("Reserved Future Chain Slots")
                }

                Section {
                    if preview.bytes > 0 {
                        HStack {
                            Label("NTAG215 Memory Used", systemImage: "memorychip")
                            Spacer()
                            Text("\(preview.bytes) / 504 bytes")
                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                        }
                        ProgressView(
                            value: min(1.0, Double(preview.bytes) / Double(NTAG215BudgetCalculator.usableUserMemoryBytes))
                        )
                        .tint(accent)
                    } else if let previewErr = preview.error {
                        Text(previewErr)
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Single-Tap Hardware Budget")
                }

                Section {
                    Picker("Write Protection", selection: $hardwareLockModeIndex) {
                        Text("Reversible 4-Byte PWD (Default)").tag(1)
                        Text("Leave Unlocked (Testing)").tag(0)
                        Text("Permanent Read-Only Lock (Irreversible)").tag(2)
                    }
                    .font(.system(.body, design: appFont))

                    if hardwareLockModeIndex == 1 {
                        TextField("4-Character Write Password", text: $writePassword)
                            .font(.system(.body, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    } else if hardwareLockModeIndex == 2 {
                        Label("Permanent Lock fuses NTAG215 lock bytes forever so attackers can never overwrite your addresses. Grab a fresh card if keys rotate.", systemImage: "lock.trianglebadge.exclamationmark.fill")
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(SaltAccessiblePalette.negativeText(scheme: colorScheme, contrast: colorSchemeContrast))
                    }
                } header: {
                    Text("Card Tamper Protection")
                } footer: {
                    Text("Reversible PWD keeps customer tapping public while preventing unauthorized writes. Permanent Lock enforces hardware immutability.")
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

                if let generatedPreviewURL, let qr = QRCodeImageGenerator.generate(from: generatedPreviewURL) {
                    Section {
                        HStack {
                            Spacer()
                            AccessibleQRCodeCard(image: qr, size: 150, padding: 10, cornerRadius: 16)
                            Spacer()
                        }
                    } header: {
                        Text("Backup QR Code (Same Card Link)")
                    }
                }

                Section {
                    SlideToConfirmSlider(
                        title: nfcController.isReadingAvailable ? "Slide to Authenticate & Write Card" : "Slide to Generate Card Link",
                        confirmedTitle: isWriting ? "Hold NTAG215 Card Near Top…" : "Card Written",
                        tint: accent,
                        appColor: appearance.currentAppColor,
                        isDisabled: preview.url == nil || isWriting,
                        isProcessing: false,
                        resetToken: sliderResetToken
                    ) {
                        if hardwareLockModeIndex == 2 {
                            showPermanentLockConfirmation = true
                        } else {
                            performWrite(urlString: preview.url)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Configure Pay Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                autoFillFromSaltVaults()
            }
            .alert("Permanently Lock NFC Card?", isPresented: $showPermanentLockConfirmation) {
                Button("Write & Permanently Lock", role: .destructive) {
                    performWrite(urlString: preview.url)
                }
                Button("Cancel", role: .cancel) {
                    sliderResetToken = UUID()
                }
            } message: {
                Text("This permanently fuses the NTAG215 chip to Read-Only so nobody can ever change these addresses. To update addresses later, you must write a new blank NTAG215 card.")
            }
        }
    }

    private func autoFillFromSaltVaults() {
        if bitcoinAddress.isEmpty {
            bitcoinAddress = btcService.currentReceiveAddress
        }
        if evmAddress.isEmpty {
            let watched = wallet.currentWalletAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            evmAddress = watched.isEmpty ? (ethService.sovereignAddress ?? "") : watched
        }
        if cashuMintURL.isEmpty {
            cashuMintURL = cashuService.activeMintURL
        }
        if cashuP2PKHex.isEmpty {
            cashuP2PKHex = cashuService.ownReceivingPubkeyHex ?? ""
        }
    }

    private func performWrite(urlString: String?) {
        guard let urlString else { return }
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
        errorMessage = nil
        statusMessage = nil

        Task {
            do {
                try await BiometricSpendAuthorizer.authorizeIfRequired(
                    action: .nfcCardWrite,
                    reason: "Authenticate to write your Salt Pay Card onto this NFC tag."
                )
            } catch {
                errorMessage = error.localizedDescription
                sliderResetToken = UUID()
                return
            }

            generatedPreviewURL = urlString

            guard nfcController.isReadingAvailable else {
                statusMessage = "Card Universal Link generated. Physical NFC writing requires an iPhone."
                return
            }

            isWriting = true
            let lockMode: NTAG215HardwareLockMode
            switch hardwareLockModeIndex {
            case 1: lockMode = .reversiblePassword(passphrase: writePassword)
            case 2: lockMode = .permanentHardwareLock
            default: lockMode = .none
            }

            nfcController.writeMultiAddressPayCardToNTAG215(
                universalLinkURL: urlString,
                hardwareLock: lockMode,
                onSuccess: { message in
                    isWriting = false
                    statusMessage = message
                },
                onError: { err in
                    isWriting = false
                    errorMessage = err
                    sliderResetToken = UUID()
                },
                onCancel: {
                    isWriting = false
                    sliderResetToken = UUID()
                }
            )
        }
    }
}
