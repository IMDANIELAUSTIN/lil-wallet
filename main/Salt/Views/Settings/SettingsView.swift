//
//  SettingsView.swift
//  Salt
//
//  Created by Daniel Lee Austin on 11/28/21.
//

import SwiftUI
import CoreData

struct SettingsView: View {
    @Binding var showSettingsView: Bool
    @AppStorage("currentWalletAddress") private var currentWalletAddress: String = ""
    @State private var contactsStore = ContactBookStore.shared
    @State private var networkEnvironment: SaltNetworkEnvironment = SaltBackendConfig.networkEnvironment
    @State private var backendBaseURL: String = SaltBackendConfig.baseURLString
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject var wallet: Wallet
    @EnvironmentObject var appearance: Appearance
    @EnvironmentObject var mediaArchive: MediaArchiveStore
    @EnvironmentObject var mediaPlayer: MediaPlayerManager
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @AppStorage("appColor") private var appColor = AppColor.monochrome
    @AppStorage("appFont") private var appFont = AppFont.rounded
    @State private var iconManager = AppIconManager.shared
    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \WalletAddress.createdAt, ascending: true)],
        animation: OrchardMotion.snappy)
    private var wallets: FetchedResults<WalletAddress>
    @State private var showAddWalletSheet = CommandLine.arguments.contains("-openAddWalletSheet")
    @State private var showBitcoinVaultSheet = false
    @State private var walletToDelete: WalletAddress?
    @State private var showDeleteWalletAlert = CommandLine.arguments.contains("-openDeleteWalletAlert")
    @State private var showingSupportCenterSheet = false
    @State private var showingAcknowledgementsSheet = false
    @State private var showingPrivacyPolicySheet = false
    @State private var showingTermsSheet = false
    @State private var experienceModeStore = SaltExperienceModeStore.shared
    @State private var advancedModeAccess = SaltAdvancedModeAccess.shared
    @State private var isChangingExperienceMode = false
    @State private var modeAuthenticationError: String?
    @State private var academyStore = SaltAcademyStore.shared
    @State private var paperService = UBIPaperTradingService.shared
    @State private var plaidService = PlaidPortfolioService.shared
    @State private var showingUBIPaperSheet = false
    @State private var showingPlaidLinkSheet = false
    @State private var showingAcademyHubSheet = false
    @State private var securityPrefs = SaltSecurityPreferences.shared
    @State private var autoRedeemMonitor = CashuAutoRedemptionMonitor.shared
    @State private var cashuService = CashuWalletService.shared
    @State private var manualRedeemStatus: String?
    @AppStorage("salt.onboarding.completed.v1") private var onboardingCompleted = false

    private var appVersionDisplay: String {
        let info = Bundle.main.infoDictionary
        let shortVersion = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let buildNumber = info?["CFBundleVersion"] as? String ?? "1"
        return "\(shortVersion) (\(buildNumber))"
    }
    
    var body: some View {
        let appFont = appearance.getAppFont()
        
        NavigationStack {
            Form {
                Section {
                    Picker("Mode", selection: Binding(
                        get: { experienceModeStore.mode },
                        set: { requestedMode in
                            guard requestedMode != experienceModeStore.mode, !isChangingExperienceMode else { return }
                            Task { @MainActor in
                                isChangingExperienceMode = true
                                defer { isChangingExperienceMode = false }

                                if requestedMode == .advanced,
                                   !(await advancedModeAccess.authenticateForModeSwitch()) {
                                    modeAuthenticationError = advancedModeAccess.lastErrorMessage
                                    return
                                }

                                modeAuthenticationError = nil
                                experienceModeStore.setMode(requestedMode)
                                networkEnvironment = SaltBackendConfig.networkEnvironment
                            }
                        }
                    )) {
                        ForEach(SaltExperienceMode.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .font(.system(.body, design: appFont))
                    .disabled(isChangingExperienceMode)

                    if let modeAuthenticationError {
                        Text(modeAuthenticationError)
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(.red)
                    }

                    if experienceModeStore.mode == .simple {
                        Button {
                            showingUBIPaperSheet = true
                        } label: {
                            HStack {
                                Label("UBI Paper Portfolio", systemImage: "graduationcap.fill")
                                    .font(.system(.body, design: appFont))
                                Spacer()
                                Text("Tap to view")
                                    .font(.system(.caption, design: .rounded).weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                } header: {
                    Text("Experience Mode")
                } footer: {
                    Text(experienceModeStore.mode.subtitle)
                }

                Section {
                    Button {
                        showingPlaidLinkSheet = true
                    } label: {
                        HStack {
                            Label("Linked Bank & Brokerage Accounts", systemImage: "building.columns.fill")
                                .font(.system(.body, design: appFont))
                            Spacer()
                            Text(plaidService.accounts.isEmpty ? "Connect" : "\(plaidService.accounts.count) accounts")
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Traditional Finance (Plaid)")
                } footer: {
                    Text("Securely import checking, savings, and brokerage accounts via Plaid to shape your unified Abstracted Net Worth.")
                }

                Section {
                    Button {
                        showingAcademyHubSheet = true
                    } label: {
                        HStack {
                            Label("Salt Academy & NFT Medals", systemImage: "medal.fill")
                                .font(.system(.body, design: appFont))
                            Spacer()
                            Text("\(academyStore.availablePoints) pts · \(academyStore.earnedMedals.count) medals")
                                .font(.system(.caption, design: .rounded).weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        Task {
                            await SaltTipCoordinator.shared.resetAndReplayTour()
                            showSettingsView = false
                        }
                    } label: {
                        Label("Reset & Replay Guided Tips", systemImage: "sparkles")
                            .font(.system(.body, design: appFont))
                    }

                    Button {
                        onboardingCompleted = false
                        showSettingsView = false
                    } label: {
                        Label("Replay Onboarding", systemImage: "arrow.counterclockwise")
                            .font(.system(.body, design: appFont))
                    }
                } header: {
                    Text("Education & Guided Tour")
                }

                Section(content: {
                    if wallets.isEmpty {
                        NavigationLink {
                            WalletsView()
                                .environmentObject(wallet)
                                .environment(\.managedObjectContext, viewContext)
                        } label: {
                            HStack {
                                Text("Wallet #1")
                                    .font(.system(.body, design: appFont))
                                Spacer()
                                if currentWalletAddress != "" {
                                    Text(wallet.formatAddress(address: currentWalletAddress))
                                        .font(.system(.body, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        ForEach(Array(wallets.enumerated()), id: \.element.objectID) { index, savedWallet in
                            NavigationLink {
                                WalletsView()
                                    .environmentObject(wallet)
                                    .environment(\.managedObjectContext, viewContext)
                            } label: {
                                HStack {
                                    Text("Wallet #\(index + 1)")
                                        .font(.system(.body, design: appFont))
                                    Spacer()
                                    if let address = savedWallet.address, !address.isEmpty {
                                        Text(wallet.formatAddress(address: address))
                                            .font(.system(.body, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    walletToDelete = savedWallet
                                    showDeleteWalletAlert = true
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .tint(.red)
                            }
                        }
                    }
                }, header: {
                    Text("Wallets")
                })
                
                Section(content: {
                    Picker(selection: $appColor, label: Text("Color").font(.system(.body, design: appFont))) {
                        ForEach(Array(AppColor.allCases), id: \.self) { option in
                            Text(option.rawValue.capitalized)
                                .font(.system(.body, design: appFont))
                                .foregroundStyle(
                                    SaltAccessiblePalette.accessibleAccentText(
                                        for: option,
                                        scheme: colorScheme,
                                        contrast: colorSchemeContrast
                                    )
                                )
                        }
                    }
                    
                    Picker(selection: $appFont, label: Text("Font").font(.system(.body, design: appFont))) {
                        ForEach(Array(AppFont.allCases), id: \.self) {
                            Text($0.rawValue.capitalized)
                                .font(.system(.body, design: $0.font))
                        }
                    }

                    NavigationLink {
                        AppIconPickerView()
                            .environmentObject(appearance)
                    } label: {
                        HStack(spacing: 12) {
                            Text("App Icon")
                                .font(.system(.body, design: appFont))
                                .foregroundStyle(Color.appPrimary)
                            Spacer()
                            Text(iconManager.currentIcon.displayName)
                                .font(.system(.subheadline, design: appFont))
                                .foregroundStyle(.secondary)
                            Image(iconManager.currentIcon.previewImageName)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 28, height: 28)
                                .clipShape(AppIconSquircleShape())
                                .accessibilityIgnoresInvertColors(true)
                                .overlay(
                                    AppIconSquircleShape()
                                        .strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
                                )
                        }
                    }
                }, header: {
                    Text("Appearance")
                })
                
                Section {
                    NavigationLink {
                        ContactBookView()
                            .environmentObject(appearance)
                    } label: {
                        HStack {
                            Image(systemName: "person.2.badge.key.fill")
                                .foregroundStyle(appearance.getAppColor())
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Contact Book")
                                    .font(.system(.body, design: appFont))
                                Text("Verified P2PK recipients for eCash Checks")
                                    .font(.system(.caption, design: appFont))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(contactsStore.contacts.count)")
                                .font(.system(.caption, design: appFont).weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Trusted Contacts & eCash Checks")
                }

                Section {
                    Picker("Network Environment", selection: Binding(
                        get: { networkEnvironment },
                        set: { newValue in
                            networkEnvironment = newValue
                            experienceModeStore.selectNetworkEnvironment(newValue)
                        }
                    )) {
                        ForEach(SaltNetworkEnvironment.allCases) { env in
                            Text(env.displayName).tag(env)
                        }
                    }
                    .font(.system(.body, design: appFont))

                    TextField("Backend Relay URL", text: $backendBaseURL)
                        .font(.system(.caption, design: appFont))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .keyboardType(.URL)
                        .onChange(of: backendBaseURL) { _, newValue in
                            SaltBackendConfig.baseURLString = newValue
                        }

                    NavigationLink {
                        MeshNetworkSettingsView()
                            .environmentObject(appearance)
                    } label: {
                        HStack {
                            Label("Mesh & Resilient Networking", systemImage: "dot.radiowaves.left.and.right")
                                .font(.system(.body, design: appFont))
                            Spacer()
                            Text(SaltMeshCoordinator.shared.participationMode.title)
                                .font(.system(.caption, design: appFont).weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Network & Zero-Secret Relay")
                } footer: {
                    Text("NFT indexing, market series, and Circle gas sponsorship route through your Salt Cloudflare Worker without storing secret keys on iOS.")
                }

                let pendingUnsettledCount = cashuService.pendingUnsettledReceiptIDs.count
                Section {
                    Toggle(isOn: Binding(
                        get: { securityPrefs.requireAuthForAllTransactions },
                        set: { securityPrefs.requireAuthForAllTransactions = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Require On-Device Authentication", systemImage: "faceid")
                                .font(.system(.body, design: appFont))
                            Text("Face ID, Touch ID, or device passcode for all sends, exchanges, NFC writes, Bluetooth transfers, and token claims (works offline).")
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: Binding(
                        get: { securityPrefs.requireAuthForAdvancedModeAccess },
                        set: { securityPrefs.requireAuthForAdvancedModeAccess = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Require Authentication for Advanced Mode", systemImage: "lock.shield")
                                .font(.system(.body, design: appFont))
                            Text("Authenticate before showing wallets and connected accounts, including after reopening or returning to Salt. Face ID, Touch ID, or device passcode works offline.")
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: Binding(
                        get: { securityPrefs.autoRedeemECashWhenOnline },
                        set: { securityPrefs.autoRedeemECashWhenOnline = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Automatic eCash Redemption", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                                .font(.system(.body, design: appFont))
                            Text("Automatically converts received Cashu eCash tokens into fresh settled satoshis when a data connection is available. Offline tokens stay safely on-device.")
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack {
                        Label(
                            autoRedeemMonitor.isNetworkOnline ? "Data Connection Available" : "Offline (Tokens Held On-Device)",
                            systemImage: autoRedeemMonitor.isNetworkOnline ? "wifi" : "wifi.slash"
                        )
                        .font(.system(.caption, design: appFont).weight(.semibold))
                        .foregroundStyle(
                            autoRedeemMonitor.isNetworkOnline
                                ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                                : .secondary
                        )
                        Spacer()
                        Text("\(pendingUnsettledCount) pending")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    if pendingUnsettledCount > 0 {
                        Button {
                            manualRedeemStatus = nil
                            Task {
                                let outcome = await autoRedeemMonitor.redeemAllPendingManually()
                                if outcome.settledSats > 0 {
                                    manualRedeemStatus = "Redeemed +\(outcome.settledSats) sats into your settled Cashu balance."
                                } else if let err = outcome.errorMessage {
                                    manualRedeemStatus = err
                                }
                            }
                        } label: {
                            HStack {
                                if autoRedeemMonitor.isRedeeming {
                                    ProgressView().controlSize(.small)
                                }
                                Label(
                                    autoRedeemMonitor.isRedeeming ? "Redeeming Pending Tokens…" : "Redeem \(pendingUnsettledCount) Pending Token\(pendingUnsettledCount == 1 ? "" : "s") Now",
                                    systemImage: "arrow.down.circle.fill"
                                )
                                .font(.system(.subheadline, design: appFont).weight(.semibold))
                            }
                        }
                        .disabled(autoRedeemMonitor.isRedeeming)
                    }

                    if let summary = manualRedeemStatus ?? autoRedeemMonitor.lastAutoRedemptionSummary {
                        Text(summary)
                            .font(.system(.caption2, design: appFont))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Security & eCash Redemption")
                } footer: {
                    Text("Disabling On-Device Authentication allows frictionless offline sends and receipts; recovery seed reveals always remain protected.")
                }

                let posture = HybridPQVault.shared.securityPosture()
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(posture.storageProtectionLabel, systemImage: "lock.shield.fill")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                            .foregroundStyle(.primary)
                        Label(posture.requestAuthLabel, systemImage: "checkmark.shield.fill")
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(.secondary)
                        Text(posture.onChainRealityNote)
                            .font(.system(.caption2, design: appFont))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)

                    Button {
                        showBitcoinVaultSheet = true
                    } label: {
                        HStack {
                            Label("Sovereign Bitcoin Vault & Recovery", systemImage: "bitcoinsign.circle.fill")
                                .font(.system(.body, design: appFont))
                            Spacer()
                            Text(BitcoinWalletService.shared.isBDKLinked ? "BDK 3.2.0" : "Not Linked")
                                .font(.system(.caption, design: appFont).weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Post-Quantum Security Posture")
                }
                
                Section(content: {
                    NavigationLink {
                        MediaEngineSettingsView()
                            .environmentObject(mediaArchive)
                            .environmentObject(mediaPlayer)
                            .environmentObject(appearance)
                    } label: {
                        HStack {
                            Label("Media Engine & Codecs", systemImage: "cpu")
                                .font(.system(.body, design: appFont))
                            Spacer()
                            Text("AVFoundation · FFmpeg 9")
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(.secondary)
                        }
                    }
                }, header: {
                    Text("Playback & Archive")
                })

                aboutSection(appFont: appFont)
                appInformationSection(appFont: appFont)
                
                Section {
                    HStack {
                        Spacer()
                        Image("SettingsLogo")
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 28, height: 28)
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }
                    .padding(.vertical, 24)
                }
                .listRowBackground(
                    colorScheme == .light ?
                        Color(.secondarySystemBackground) :
                        Color(.systemBackground)
                )
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done", action: { self.showSettingsView = false })
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showAddWalletSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .foregroundStyle(SaltAccessiblePalette.onProminentFill(for: .blue, scheme: colorScheme, contrast: colorSchemeContrast))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SaltAccessiblePalette.prominentFill(for: .blue, scheme: colorScheme, contrast: colorSchemeContrast))
                }
            }
            .alert("Delete Wallet?", isPresented: $showDeleteWalletAlert) {
                Button("Delete", role: .destructive) {
                    if let target = walletToDelete ?? wallets.first {
                        deleteWallet(target)
                    }
                    walletToDelete = nil
                }
                Button("Cancel", role: .cancel) {
                    walletToDelete = nil
                }
            } message: {
                Text("Continuing with this action is permanent and irreversible. Please continue with care.")
            }
            .sheet(isPresented: $showAddWalletSheet) {
                NavigationStack {
                    AddWalletView(showsDismissButton: true)
                        .environmentObject(wallet)
                        .environmentObject(appearance)
                        .environment(\.managedObjectContext, viewContext)
                }
                .tint(appearance.getAppColor())
                .fontDesign(appFont)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showBitcoinVaultSheet) {
                BitcoinVaultDetailSheet()
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showingSupportCenterSheet) {
                SupportCenterView()
                    .environmentObject(appearance)
                    .tint(appearance.getAppColor())
                    .fontDesign(appFont)
                    .presentationDetents([.large])
            }
            .sheet(isPresented: $showingAcknowledgementsSheet) {
                NavigationStack {
                    AcknowledgementsView()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") {
                                    showingAcknowledgementsSheet = false
                                }
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.appPrimary)
                            }
                        }
                }
                .environmentObject(appearance)
                .tint(appearance.getAppColor())
                .fontDesign(appFont)
                .presentationDetents([.large])
            }
            .sheet(isPresented: $showingPrivacyPolicySheet) {
                PrivacyPolicyView()
                    .environmentObject(appearance)
                    .tint(appearance.getAppColor())
                    .fontDesign(appFont)
                    .presentationDetents([.large])
            }
            .sheet(isPresented: $showingTermsSheet) {
                TermsOfServiceView()
                    .environmentObject(appearance)
                    .tint(appearance.getAppColor())
                    .fontDesign(appFont)
                    .presentationDetents([.large])
            }
            .sheet(isPresented: $showingUBIPaperSheet) {
                UBIPaperTradingSheet()
                    .environmentObject(appearance)
                    .tint(appearance.getAppColor())
                    .fontDesign(appFont)
            }
            .sheet(isPresented: $showingPlaidLinkSheet) {
                PlaidLinkAccountsSheet()
                    .environmentObject(appearance)
                    .tint(appearance.getAppColor())
                    .fontDesign(appFont)
            }
            .sheet(isPresented: $showingAcademyHubSheet) {
                SaltAcademyHubView()
                    .environmentObject(appearance)
                    .environmentObject(wallet)
                    .tint(appearance.getAppColor())
                    .fontDesign(appFont)
            }
        }
        .tint(appearance.getAppColor())
        .fontDesign(appFont)
        .onAppear {
            iconManager.syncWithSystem()
        }
        .onChange(of: appFont) {
            appearance.updateNavBarTypography()
        }
    }

    @ViewBuilder
    private func aboutSection(appFont: Font.Design) -> some View {
        Section("About") {
            aboutTopicLink(.cashu, appFont: appFont)
            aboutTopicLink(.nuts, appFont: appFont)
            aboutTopicLink(.bitcoin, appFont: appFont)
            aboutTopicLink(.bitcoinCore, appFont: appFont)
            aboutTopicLink(.stablecoins, appFont: appFont)
        }
    }

    private func aboutTopicLink(_ topic: WalletAboutDetailView.Topic, appFont: Font.Design) -> some View {
        NavigationLink {
            WalletAboutDetailView(topic: topic)
        } label: {
            Text(topic.title)
                .font(.system(.body, design: appFont))
                .foregroundStyle(Color.appPrimary)
        }
    }

    @ViewBuilder
    private func appInformationSection(appFont: Font.Design) -> some View {
        Section("App Information") {
            NavigationLink {
                UpcomingFeaturesView()
            } label: {
                appInfoRowLabel("Upcoming Features", symbol: "star.fill", design: appFont)
            }

            NavigationLink {
                ProFeaturesView()
            } label: {
                appInfoRowLabel("Pro Features", symbol: "heart.fill", design: appFont)
            }

            Button {
                showingSupportCenterSheet = true
            } label: {
                appInfoRowLabel("Support Center", symbol: "questionmark.circle.fill", design: appFont)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                showingAcknowledgementsSheet = true
            } label: {
                appInfoRowLabel("Acknowledgements", symbol: "doc.text.fill", design: appFont)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                showingPrivacyPolicySheet = true
            } label: {
                appInfoRowLabel("Privacy Policy", symbol: "hand.raised.fill", design: appFont)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                showingTermsSheet = true
            } label: {
                appInfoRowLabel("Terms of Service", symbol: "doc.text.fill", design: appFont)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack {
                Text("Version")
                    .font(.system(.body, design: appFont))
                    .foregroundStyle(Color.appPrimary)
                Spacer()
                Text(appVersionDisplay)
                    .font(.system(.body, design: appFont))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func appInfoRowLabel(_ title: String, symbol: String, design: Font.Design) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.appPrimary)
                .frame(width: 24)
            Text(title)
                .font(.system(.body, design: design))
                .foregroundStyle(Color.appPrimary)
        }
    }
    
    private func deleteWallet(_ walletToDelete: WalletAddress) {
        let deletedAddress = walletToDelete.address
        withAnimation {
            viewContext.delete(walletToDelete)
            do {
                try viewContext.save()
                if deletedAddress == currentWalletAddress {
                    let remaining = wallets.first(where: { $0.objectID != walletToDelete.objectID })
                    currentWalletAddress = remaining?.address ?? ""
                    wallet.reload(reset: true, refresh: false)
                }
            } catch {
                let nsError = error as NSError
                fatalError("Unresolved error \(nsError), \(nsError.userInfo)")
            }
        }
    }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView(showSettingsView: .constant(true))
            .environmentObject(Wallet())
            .environmentObject(Appearance())
            .environmentObject(MediaArchiveStore())
            .environmentObject(MediaPlayerManager())
    }
}
