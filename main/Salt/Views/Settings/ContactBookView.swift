//
//  ContactBookView.swift
//  Salt
//
//  Verified Contact Book in Settings enabling P2PK-locked Cashu "Write eCash Check"
//  transfers so physical NTAG215 cards can only be claimed by trusted contacts.
//

import SwiftUI

struct ContactBookView: View {
    @EnvironmentObject private var appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var store = ContactBookStore.shared
    @State private var cashuService = CashuWalletService.shared
    @State private var showAddSheet = false
    @State private var showOwnKeyQR = false
    @State private var copiedFeedback = false

    var body: some View {
        let appFont = appearance.getAppFont()
        let accent = appearance.getAppColor()

        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Verified P2PK Recipients", systemImage: "checkmark.seal.fill")
                        .font(.system(.subheadline, design: appFont).weight(.semibold))
                        .foregroundStyle(SaltAccessiblePalette.accessibleAccentText(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast))

                    Text("Salt restricts \"Write eCash Check\" P2PK hardware locks to contacts saved here so stolen NTAG215 cards cannot be redeemed by strangers.")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Section {
                if let ownHex = cashuService.ownReceivingPubkeyHex {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Your Receiving Public Key")
                                .font(.system(.subheadline, design: appFont).weight(.semibold))
                            Spacer()
                            Button {
                                UIPasteboard.general.string = ownHex
                                copiedFeedback = true
                            } label: {
                                Label(copiedFeedback ? "Copied" : "Copy", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                                    .font(.system(.caption, design: appFont).weight(.semibold))
                            }
                            .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 10, verticalPadding: 5, minHeight: 30))
                        }

                        Text(ownHex)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        Text("Verification Code: \(ContactKeyParser.sha256VerificationCode(for: ownHex))")
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(.primary)

                        Button {
                            showOwnKeyQR = true
                        } label: {
                            Label("Show Key QR for Contact Exchange", systemImage: "qrcode")
                                .font(.system(.footnote, design: appFont).weight(.medium))
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Receiving Secp256k1 Key Pending SDK")
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                        Text("Link `web3swift` or `cdk-swift` in Xcode Package Dependencies to provision your hardware-sealed secp256k1 receiving key for claiming P2PK checks.")
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Your Identity")
            }

            Section {
                if store.contacts.isEmpty {
                    ContentUnavailableView(
                        "No Trusted Contacts",
                        systemImage: "person.crop.circle.badge.plus",
                        description: Text("Add a friend or hardware key via compressed secp256k1 hex, npub1, or QR scan before writing P2PK eCash Checks.")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(store.contacts) { contact in
                        ContactRowView(contact: contact, appFont: appFont)
                    }
                    .onDelete { offsets in
                        Task { await store.removeContacts(at: offsets) }
                    }
                }
            } header: {
                Text("Trusted Contacts (\(store.contacts.count))")
            }
        }
        .navigationTitle("Contact Book")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .task {
            await store.loadIfNeeded()
        }
        .sheet(isPresented: $showAddSheet) {
            AddTrustedContactSheet()
                .environmentObject(appearance)
        }
        .sheet(isPresented: $showOwnKeyQR) {
            if let ownHex = cashuService.ownReceivingPubkeyHex {
                OwnKeyQRSheet(pubkeyHex: ownHex)
                    .environmentObject(appearance)
            }
        }
    }
}

private struct ContactRowView: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let contact: TrustedContact
    let appFont: Font.Design

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(contact.displayName)
                    .font(.system(.body, design: appFont).weight(.semibold))
                Spacer()
                Text(ContactKeyParser.sha256VerificationCode(for: contact.pubkeyHex))
                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .saltAdaptiveMaterial(.thinMaterial, in: Capsule())
            }

            Text(contact.shortPubkeyFingerprint)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)

            if let npub = contact.npubString {
                Text(npub)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(colorSchemeContrast == .increased ? .secondary : .tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if let mint = contact.preferredMintURL {
                Label(mint, systemImage: "building.columns")
                    .font(.system(.caption2, design: appFont))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

struct AddTrustedContactSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance
    @State private var store = ContactBookStore.shared

    @State private var displayName = ""
    @State private var rawPubkey = ""
    @State private var evmAddress = ""
    @State private var preferredMintURL = ""
    @State private var note = ""
    @State private var showQRScanner = false
    @State private var errorMessage: String?

    private var normalizedPreview: String? {
        ContactKeyParser.normalizeSecp256k1CompressedHex(rawPubkey)
    }

    var body: some View {
        let appFont = appearance.getAppFont()

        NavigationStack {
            Form {
                Section("Contact Details") {
                    TextField("Display Name (e.g. Alex)", text: $displayName)
                        .font(.system(.body, design: appFont))

                    TextField("Note (optional)", text: $note)
                        .font(.system(.body, design: appFont))
                }

                Section {
                    TextField("02.../03... compressed hex or npub1...", text: $rawPubkey, axis: .vertical)
                        .font(.system(.caption, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)

                    HStack(spacing: 12) {
                        Button {
                            if let paste = UIPasteboard.general.string {
                                rawPubkey = paste
                            }
                        } label: {
                            Label("Paste", systemImage: "doc.on.clipboard")
                                .font(.system(.caption, design: appFont).weight(.semibold))
                        }
                        .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 12, verticalPadding: 7, minHeight: 36))

                        Button {
                            showQRScanner = true
                        } label: {
                            Label("Scan QR", systemImage: "qrcode.viewfinder")
                                .font(.system(.caption, design: appFont).weight(.semibold))
                        }
                        .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 12, verticalPadding: 7, minHeight: 36))
                    }

                    if let normalizedPreview {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Valid Secp256k1 Key", systemImage: "checkmark.circle.fill")
                                .font(.system(.caption, design: appFont).weight(.semibold))
                                .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                            Text("Fingerprint: \(ContactKeyParser.sha256VerificationCode(for: normalizedPreview))")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Verified P2PK Public Key (Required)")
                } footer: {
                    Text("Compare the 12-character verification code in person before sending high-value eCash Checks.")
                }

                Section("Optional Routing") {
                    TextField("EVM Address (0x...)", text: $evmAddress)
                        .font(.system(.caption, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)

                    TextField("Preferred Cashu Mint URL", text: $preferredMintURL)
                        .font(.system(.caption, design: appFont))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .keyboardType(.URL)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Add Trusted Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        Task {
                            do {
                                try await store.addContact(
                                    displayName: displayName,
                                    rawPubkeyInput: rawPubkey,
                                    evmAddress: evmAddress,
                                    preferredMintURL: preferredMintURL,
                                    note: note
                                )
                                dismiss()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || normalizedPreview == nil)
                }
            }
            .sheet(isPresented: $showQRScanner) {
                NavigationStack {
                    SaltQRScannerView(
                        onDecodedPayload: { scanned in
                            rawPubkey = scanned
                            showQRScanner = false
                        },
                        onCameraStateChange: { state in
                            if case .permissionRequired = state {
                                errorMessage = "Camera permission is required to scan a contact's QR key."
                                showQRScanner = false
                            }
                        }
                    )
                    .ignoresSafeArea()
                    .accessibilityIgnoresInvertColors(true)
                    .navigationTitle("Scan Contact Key")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Close") { showQRScanner = false }
                        }
                    }
                }
            }
        }
    }
}

private struct OwnKeyQRSheet: View {
    @Environment(\.dismiss) private var dismiss
    let pubkeyHex: String

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let qr = QRCodeImageGenerator.generate(from: pubkeyHex) {
                    AccessibleQRCodeCard(image: qr, size: 220, padding: 16, cornerRadius: 20)
                }

                Text(pubkeyHex)
                    .font(.system(.caption2, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .textSelection(.enabled)

                Text("Code: \(ContactKeyParser.sha256VerificationCode(for: pubkeyHex))")
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))

                Spacer()
            }
            .padding(.top, 24)
            .navigationTitle("Your Receiving Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
