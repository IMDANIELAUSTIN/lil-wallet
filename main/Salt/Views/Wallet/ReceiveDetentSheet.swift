//
//  ReceiveDetentSheet.swift
//  Salt
//
//  1:1 Orchard Receive by Code sheet adapted for Salt's Ethereum wallet with Bitcoin / Ethereum / eCash switching.
//

import SwiftUI
import CoreData
#if canImport(UIKit)
import UIKit
#endif

struct ReceiveDetentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject var wallet: Wallet
    @EnvironmentObject var appearance: Appearance

    @AppStorage("selectedPaymentAssetRail") private var selectedAssetRaw: String = WalletAssetRail.ethereum.rawValue
    @State private var selectedAsset: WalletAssetRail = .ethereum
    @State private var copiedAddress = false
    @State private var showAddWalletSheet = false
    @State private var btcService = BitcoinWalletService.shared
    @State private var cashuService = CashuWalletService.shared
    @State private var showMoneyOrderSheet = false
    @State private var showBluetoothTransferSheet = false
    @State private var showSeedForgeSheet = false
    @State private var showBitcoinVaultSheet = false
    @State private var btcError: String?
    @State private var isProvisioningBitcoin = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WalletAssetSegmentedPicker(selectedAsset: $selectedAsset)
                    .padding(.top, 8)

                Group {
                    switch selectedAsset {
                    case .ethereum:
                        ethereumContent
                    case .bitcoin:
                        bitcoinContent
                    case .ecash:
                        eCashContent
                    }
                }
            }
            .navigationTitle("Receive by Code")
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
            .sheet(isPresented: $showMoneyOrderSheet) {
                ReceiveECashMoneyOrderSheet()
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showBluetoothTransferSheet) {
                BluetoothTransferSheet(initialTab: .receive, prefilledAsset: selectedAsset)
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showSeedForgeSheet) {
                DiceEntropySeedForgeSheet()
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showBitcoinVaultSheet) {
                BitcoinVaultDetailSheet()
                    .environmentObject(appearance)
            }
            .onAppear {
                selectedAsset = WalletAssetRail(rawValue: selectedAssetRaw) ?? .ethereum
            }
            .onChange(of: selectedAsset) { _, newValue in
                selectedAssetRaw = newValue.rawValue
            }
            .task(id: selectedAsset) {
                guard selectedAsset == .bitcoin,
                      btcService.isBDKLinked,
                      btcService.hasSovereignWallet,
                      btcService.currentReceiveAddress.isEmpty,
                      !isProvisioningBitcoin else { return }
                await provisionOrLoadBitcoinWallet()
            }
        }
    }

    private var bitcoinContent: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                let address = btcService.currentReceiveAddress
                if !address.isEmpty {
                    if let qr = QRCodeImageGenerator.generate(from: "bitcoin:\(address)") {
                        AccessibleQRCodeCard(image: qr, size: 164, padding: 14, cornerRadius: 20)
                    }

                    Text(address)
                        .font(.system(.caption, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .padding(.horizontal, 24)

                    if btcService.isSyncing {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Syncing \(btcService.selectedNetwork.displayName)…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 28)
                    } else {
                        Text("\(btcService.selectedNetwork.displayName) · \(btcService.selectedScriptStandard.shortBadge) · Fresh address rotation protects privacy.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }

                    HStack(spacing: 10) {
                        Button {
                            copyAddress(address)
                        } label: {
                            Label(copiedAddress ? "Copied!" : "Copy Address", systemImage: copiedAddress ? "checkmark" : "doc.on.doc.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, minHeight: 44, fullWidth: true))

                        Button {
                            _ = btcService.rotateFreshReceiveAddress()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 10, verticalPadding: 10, minHeight: 44))
                        .accessibilityLabel("Rotate Fresh Address")
                    }
                    .padding(.horizontal, 24)

                    HStack(spacing: 12) {
                        Button {
                            Task { await btcService.syncEsplora() }
                        } label: {
                            if btcService.isSyncing {
                                ProgressView()
                            } else {
                                Label("Sync Esplora", systemImage: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        .buttonStyle(.bordered)

                        Button {
                            showBitcoinVaultSheet = true
                        } label: {
                            Label("Vault & Send", systemImage: "shield.lefthalf.filled")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }

                    Button {
                        showBluetoothTransferSheet = true
                    } label: {
                        Label("Receive via Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, minHeight: 42, fullWidth: true))
                    .padding(.horizontal, 24)
                } else {
                    ContentUnavailableView(
                        "Provision Bitcoin Vault",
                        systemImage: "bitcoinsign.circle",
                        description: Text("Create a sovereign 24-word BIP-39 + BIP-84 Native SegWit wallet with hardware-sealed protection and optional 3D dual-dice entropy.")
                    )
                    Button {
                        showSeedForgeSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            if isProvisioningBitcoin {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(isProvisioningBitcoin ? "Provisioning Bitcoin Vault…" : "Create Sovereign Bitcoin Wallet")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 20, verticalPadding: 10))
                    .disabled(isProvisioningBitcoin)

                    if let statusMsg = btcError ?? btcService.statusMessage {
                        Text(statusMsg)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                }
            }
            .padding(.vertical, 16)
        }
    }

    @ViewBuilder
    private var eCashContent: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    Text("\(cashuService.totalBalanceSats) sats")
                        .font(.system(.title, design: .rounded).weight(.bold))
                    Text("Mint: \(cashuService.activeMintURL)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.top, 12)

                if let pubkey = cashuService.ownReceivingPubkeyHex,
                   let qr = QRCodeImageGenerator.generate(from: pubkey) {
                    AccessibleQRCodeCard(image: qr, size: 150, padding: 12, cornerRadius: 18)

                    Text("Share P2PK Key for eCash Checks")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Button {
                    showMoneyOrderSheet = true
                } label: {
                    Label("Tap eCash Money Order Card", systemImage: "wave.3.right.circle.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, minHeight: 46, fullWidth: true))
                .padding(.horizontal, 24)

                Button {
                    showBluetoothTransferSheet = true
                } label: {
                    Label("Receive via Nearby Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, minHeight: 44, fullWidth: true))
                .padding(.horizontal, 24)
            }
            .padding(.vertical, 16)
        }
    }

    @ViewBuilder
    private var ethereumContent: some View {
        let activeAddress = wallet.currentWalletAddress.trimmingCharacters(in: .whitespacesAndNewlines)

        if activeAddress.isEmpty {
            VStack(spacing: 12) {
                Spacer(minLength: 0)
                ContentUnavailableView(
                    "No Wallet Added",
                    systemImage: "qrcode",
                    description: Text("Add an Ethereum wallet address to display your receive QR code.")
                )
                Button {
                    showAddWalletSheet = true
                } label: {
                    Text("Add Wallet")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 20, verticalPadding: 10))
                .padding(.bottom, 20)
                Spacer(minLength: 0)
            }
        } else {
            EthereumQRCodePanel(
                address: activeAddress,
                copied: copiedAddress,
                onCopy: { copyAddress(activeAddress) },
                onBluetoothReceive: { showBluetoothTransferSheet = true }
            )
        }
    }

    private func provisionOrLoadBitcoinWallet() async {
        guard !isProvisioningBitcoin else { return }
        isProvisioningBitcoin = true
        btcError = nil
        defer { isProvisioningBitcoin = false }

        do {
            try await btcService.createOrLoadSovereignWallet()
            if btcService.currentReceiveAddress.isEmpty {
                btcError = btcService.statusMessage
            }
        } catch {
            btcError = error.localizedDescription
        }
    }

    private func copyAddress(_ address: String) {
        UIPasteboard.general.string = address
        OrchardMotion.perform(.success, animation: OrchardMotion.snappy) {
            copiedAddress = true
        }
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedAddress = false
        }
    }
}

private struct EthereumQRCodePanel: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance
    let address: String
    let copied: Bool
    let onCopy: () -> Void
    let onBluetoothReceive: () -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                if let qrImage = QRCodeImageGenerator.generate(from: address) {
                    AccessibleQRCodeCard(image: qrImage, size: 164, padding: 14, cornerRadius: 20)
                }

                VStack(spacing: 6) {
                    Text(address)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .padding(.horizontal, 24)

                    Text("Scan this QR code or copy the address to receive Ethereum and ERC-20 assets.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                HStack(spacing: 10) {
                    Button(action: onCopy) {
                        HStack(spacing: 6) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc.fill")
                            Text(copied ? "Copied!" : "Copy Address")
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(
                        SaltProminentButtonStyle(
                            appColor: appearance.currentAppColor,
                            overrideFill: copied
                                ? SaltAccessiblePalette.positiveFillRGB(scheme: colorScheme, contrast: colorSchemeContrast)
                                : nil,
                            minHeight: 46,
                            fullWidth: true
                        )
                    )

                    ShareLink(item: address) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 11, verticalPadding: 11, minHeight: 46))
                    .accessibilityLabel("Share Address")
                }
                .padding(.horizontal, 24)

                Button(action: onBluetoothReceive) {
                    Label("Receive via Nearby Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, minHeight: 42, fullWidth: true))
                .padding(.horizontal, 24)
            }
            .padding(.vertical, 16)
        }
    }
}
