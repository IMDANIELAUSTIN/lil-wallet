//
//  AddFundsSheet.swift
//  Salt
//
//  1:1 Orchard AddFundsSheet adapted for Salt with Bitcoin / Ethereum / eCash segmented switcher.
//

import SwiftUI
import CoreData
#if canImport(UIKit)
import UIKit
#endif

struct AddFundsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject var wallet: Wallet
    @EnvironmentObject var appearance: Appearance

    @AppStorage("selectedPaymentAssetRail") private var selectedAssetRaw: String = WalletAssetRail.ethereum.rawValue
    @State private var selectedAsset: WalletAssetRail = .ethereum

    // Ethereum state
    @State private var ethAmountText = ""
    @State private var generatedEthereumRequest: String?
    @State private var copiedRequest = false
    @State private var showAddWalletSheet = false

    // Bitcoin / eCash state (matches Orchard's 1:1 Form UI)
    @State private var satsAmountText = ""
    @State private var generatedBitcoinURI: String?
    @State private var showWriteCheckSheet = false
    @State private var showMoneyOrderSheet = false
    @State private var btcService = BitcoinWalletService.shared

    private static let ethPresets = ["0.01", "0.05", "0.1", "0.5"]
    private static let satsPresets = [1_000, 5_000, 10_000, 50_000]

    private var activeEthereumAddress: String {
        wallet.currentWalletAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasValidEthAmountOrEmpty: Bool {
        let trimmed = ethAmountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        guard let value = Decimal(string: normalized) else { return false }
        return value > 0
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WalletAssetSegmentedPicker(selectedAsset: $selectedAsset)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                    .background(Color(uiColor: .systemGroupedBackground))

                Form {
                    switch selectedAsset {
                    case .ethereum:
                        if let request = generatedEthereumRequest {
                            ethereumRequestSection(for: request)
                        } else {
                            ethereumAmountSection
                        }
                    case .bitcoin:
                        bitcoinRequestSection
                    case .ecash:
                        eCashFundsSection
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(generatedEthereumRequest != nil && selectedAsset == .ethereum ? "Payment Request" : "Add Funds")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(generatedEthereumRequest != nil && selectedAsset == .ethereum ? "Done" : "Cancel") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showWriteCheckSheet) {
                WriteECashCheckSheet()
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showMoneyOrderSheet) {
                ReceiveECashMoneyOrderSheet()
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showAddWalletSheet) {
                NavigationStack {
                    AddWalletView(showsDismissButton: true)
                        .environmentObject(wallet)
                        .environmentObject(appearance)
                        .environment(\.managedObjectContext, viewContext)
                }
                .tint(appearance.getAppColor())
                .fontDesign(appearance.getAppFont())
            }
            .animation(OrchardMotion.snappy, value: generatedEthereumRequest)
            .onAppear {
                selectedAsset = WalletAssetRail(rawValue: selectedAssetRaw) ?? .ethereum
            }
            .onChange(of: selectedAsset) { _, newValue in
                selectedAssetRaw = newValue.rawValue
            }
        }
    }

    // MARK: - Ethereum Rail

    @ViewBuilder
    private var ethereumAmountSection: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                TextField("0", text: $ethAmountText)
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .keyboardType(.decimalPad)
                Text("ETH")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: OrchardDesign.Spacing.minimumTouchTarget)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: OrchardDesign.Spacing.nano) {
                    ForEach(Self.ethPresets, id: \.self) { preset in
                        Button {
                            OrchardMotion.perform(.selection, animation: OrchardMotion.snappy) {
                                ethAmountText = preset
                            }
                        } label: {
                            Text(preset)
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(
                            SaltSelectableChipButtonStyle(
                                isSelected: ethAmountText == preset,
                                appColor: appearance.currentAppColor
                            )
                        )
                        .accessibilityLabel("\(preset) ETH")
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Amount")
        } footer: {
            Text("Salt generates a scannable EIP-681 Ethereum payment request QR code for your active wallet.")
        }

        Section {
            if activeEthereumAddress.isEmpty {
                Button {
                    showAddWalletSheet = true
                } label: {
                    Text("Add Wallet First")
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, minHeight: OrchardDesign.Spacing.minimumTouchTarget, fullWidth: true))
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            } else {
                Button {
                    createEthereumRequest()
                } label: {
                    Text("Create Request QR")
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, minHeight: OrchardDesign.Spacing.minimumTouchTarget, fullWidth: true))
                .disabled(!hasValidEthAmountOrEmpty)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            }
        } footer: {
            if activeEthereumAddress.isEmpty {
                Text("Add an Ethereum wallet address to receive funds.")
            } else if !hasValidEthAmountOrEmpty {
                Text("Enter a valid positive ETH amount, or leave blank for an open address QR.")
            }
        }
    }

    @ViewBuilder
    private func ethereumRequestSection(for request: String) -> some View {
        Section {
            if let qr = QRCodeImageGenerator.generate(from: request, scale: 8) {
                HStack {
                    Spacer()
                    AccessibleQRCodeCard(image: qr, size: 196, padding: 14, cornerRadius: 20)
                        .accessibilityLabel("Ethereum payment request QR code")
                    Spacer()
                }
                .padding(.vertical, 6)
            }

            Text(request)
                .font(.caption.monospaced())
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)

            Button {
                UIPasteboard.general.string = request
                OrchardMotion.perform(.success, animation: OrchardMotion.snappy) {
                    copiedRequest = true
                }
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copiedRequest = false
                }
            } label: {
                Label(copiedRequest ? "Copied Request" : "Copy Request", systemImage: copiedRequest ? "checkmark" : "doc.on.doc")
                    .frame(minHeight: OrchardDesign.Spacing.minimumTouchTarget)
            }

            ShareLink(item: request) {
                Label("Share Request", systemImage: "square.and.arrow.up")
                    .frame(minHeight: OrchardDesign.Spacing.minimumTouchTarget)
            }
        } header: {
            let trimmed = ethAmountText.trimmingCharacters(in: .whitespacesAndNewlines)
            Text(trimmed.isEmpty ? "Receive to Wallet" : "Request \(trimmed) ETH")
        } footer: {
            Text("Scan this QR code from any Ethereum wallet on iPhone or iPad to send funds.")
        }

        Section {
            Button("Edit Amount") {
                OrchardMotion.perform(.selection, animation: OrchardMotion.snappy) {
                    generatedEthereumRequest = nil
                    copiedRequest = false
                }
            }
            .frame(maxWidth: .infinity, minHeight: OrchardDesign.Spacing.minimumTouchTarget)
        }
    }

    // MARK: - Bitcoin & eCash Rails

    @ViewBuilder
    private var bitcoinRequestSection: some View {
        satsAmountFieldSection(
            footerText: "Creates a BIP-21 Bitcoin payment request QR code using your current fresh \(btcService.selectedNetwork.displayName) address."
        )

        if let uri = generatedBitcoinURI {
            Section("Bitcoin BIP-21 Request") {
                if let qr = QRCodeImageGenerator.generate(from: uri, scale: 8) {
                    HStack {
                        Spacer()
                        AccessibleQRCodeCard(image: qr, size: 184, padding: 14, cornerRadius: 20)
                        Spacer()
                    }
                    .padding(.vertical, 6)
                }
                Text(uri)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = uri
                } label: {
                    Label("Copy Bitcoin Request", systemImage: "doc.on.doc")
                }
            }
        } else {
            Section {
                Button {
                    let sats = UInt64(satsAmountText.trimmingCharacters(in: .whitespacesAndNewlines))
                    let built = btcService.buildBIP21RequestURI(sats: (sats ?? 0) > 0 ? sats : nil)
                    if !built.isEmpty {
                        generatedBitcoinURI = built
                    }
                } label: {
                    HStack {
                        Spacer()
                        Text(btcService.currentReceiveAddress.isEmpty ? "Create Bitcoin Wallet First in QR Tab" : "Create BIP-21 Request QR")
                            .font(.body.weight(.semibold))
                        Spacer()
                    }
                    .frame(minHeight: OrchardDesign.Spacing.minimumTouchTarget)
                }
                .disabled(btcService.currentReceiveAddress.isEmpty)
            }
        }
    }

    @ViewBuilder
    private var eCashFundsSection: some View {
        satsAmountFieldSection(
            footerText: "Salt prepares P2PK eCash Checks for NTAG215 cards or claims incoming physical Money Orders."
        )

        Section("NFC Money Orders & Checks") {
            Button {
                showWriteCheckSheet = true
            } label: {
                Label("Write P2PK eCash Check (NTAG215)", systemImage: "signature")
                    .font(.body.weight(.semibold))
                    .frame(minHeight: OrchardDesign.Spacing.minimumTouchTarget)
            }

            Button {
                showMoneyOrderSheet = true
            } label: {
                Label("Tap NTAG215 Money Order to Claim", systemImage: "wave.3.right")
                    .font(.body.weight(.medium))
                    .frame(minHeight: OrchardDesign.Spacing.minimumTouchTarget)
            }
        }
    }

    @ViewBuilder
    private func satsAmountFieldSection(footerText: String) -> some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                TextField("0", text: $satsAmountText)
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .keyboardType(.numberPad)
                Text("sats")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: OrchardDesign.Spacing.minimumTouchTarget)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: OrchardDesign.Spacing.nano) {
                    ForEach(Self.satsPresets, id: \.self) { preset in
                        Button {
                            OrchardMotion.perform(.selection, animation: OrchardMotion.snappy) {
                                satsAmountText = String(preset)
                            }
                        } label: {
                            Text(preset.formatted(.number.grouping(.automatic)))
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(
                            SaltSelectableChipButtonStyle(
                                isSelected: satsAmountText == String(preset),
                                appColor: appearance.currentAppColor
                            )
                        )
                        .accessibilityLabel("\(preset) sats")
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Amount")
        } footer: {
            Text(footerText)
        }
    }

    private func createEthereumRequest() {
        let request = EthereumRequestBuilder.requestString(
            address: activeEthereumAddress,
            amountETH: ethAmountText
        )
        guard !request.isEmpty else { return }
        OrchardMotion.perform(.selection, animation: OrchardMotion.snappy) {
            generatedEthereumRequest = request
            copiedRequest = false
        }
    }
}
