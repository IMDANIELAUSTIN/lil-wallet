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
    @State private var btcError: String?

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
            .onAppear {
                selectedAsset = WalletAssetRail(rawValue: selectedAssetRaw) ?? .ethereum
            }
            .onChange(of: selectedAsset) { _, newValue in
                selectedAssetRaw = newValue.rawValue
            }
        }
    }

    private var bitcoinContent: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                let address = btcService.currentReceiveAddress
                if !address.isEmpty {
                    if let qr = QRCodeImageGenerator.generate(from: "bitcoin:\(address)") {
                        Image(uiImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 164, height: 164)
                            .padding(14)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .shadow(color: Color.black.opacity(0.08), radius: 10, y: 4)
                    }

                    Text(address)
                        .font(.system(.caption, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .padding(.horizontal, 24)

                    Text("\(btcService.selectedNetwork.displayName) · Fresh address rotation protects privacy.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)

                    HStack(spacing: 10) {
                        Button {
                            copyAddress(address)
                        } label: {
                            Label(copiedAddress ? "Copied!" : "Copy Address", systemImage: copiedAddress ? "checkmark" : "doc.on.doc.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .clipShape(Capsule())

                        Button {
                            _ = btcService.rotateFreshReceiveAddress()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.bordered)
                        .clipShape(Circle())
                        .accessibilityLabel("Rotate Fresh Address")
                    }
                    .padding(.horizontal, 24)
                } else {
                    ContentUnavailableView(
                        "Provision Bitcoin Vault",
                        systemImage: "bitcoinsign.circle",
                        description: Text("Generate a sovereign non-custodial BIP-86 Taproot wallet sealed with Secure Enclave + ML-KEM-768.")
                    )
                    Button {
                        Task {
                            do {
                                try await btcService.createOrLoadSovereignWallet()
                                if btcService.currentReceiveAddress.isEmpty {
                                    btcError = btcService.statusMessage
                                }
                            } catch {
                                btcError = error.localizedDescription
                            }
                        }
                    } label: {
                        Text("Create Sovereign Bitcoin Wallet")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .clipShape(Capsule())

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
                    Image(uiImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 150, height: 150)
                        .padding(12)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: Color.black.opacity(0.08), radius: 8, y: 4)

                    Text("Share P2PK Key for eCash Checks")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Button {
                    showMoneyOrderSheet = true
                } label: {
                    Label("Tap eCash Money Order Card", systemImage: "wave.3.right.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(Capsule())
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
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(Capsule())
                .padding(.bottom, 20)
                Spacer(minLength: 0)
            }
        } else {
            EthereumQRCodePanel(
                address: activeAddress,
                copied: copiedAddress,
                onCopy: { copyAddress(activeAddress) }
            )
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
    let address: String
    let copied: Bool
    let onCopy: () -> Void

    private var copyButtonForeground: Color {
        if copied {
            return .white
        }
        return colorScheme == .dark ? Color(red: 0x29 / 255.0, green: 0x0B / 255.0, blue: 0x00 / 255.0) : .white
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                if let qrImage = QRCodeImageGenerator.generate(from: address) {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 164, height: 164)
                        .padding(14)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: Color.black.opacity(0.08), radius: 10, y: 4)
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
                        .foregroundStyle(copyButtonForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(
                            copied ? Color.green : OrchardDesign.Colors.primaryAccent,
                            in: Capsule(style: .continuous)
                        )
                    }
                    .buttonStyle(TactileButtonStyle(isStatic: false, haptic: nil))

                    ShareLink(item: address) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(OrchardDesign.Colors.buttonSymbol)
                            .frame(width: 46, height: 46)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(TactileButtonStyle(isStatic: false, haptic: .light))
                    .accessibilityLabel("Share Address")
                }
                .padding(.horizontal, 24)
            }
            .padding(.vertical, 16)
        }
    }
}
