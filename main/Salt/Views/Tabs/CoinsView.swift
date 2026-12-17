//
//  CoinsView.swift
//  Salt
//
//  Created by Daniel Lee Austin on 11/28/21.
//

import SwiftUI
import CoreData
import UniformTypeIdentifiers

struct CoinsView: View {
    enum GalleryFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case nfts = "NFTs"
        case vault = "Vault"
        case archived = "Archived"
        var id: String { rawValue }
    }

    @State private var showActivityView = CommandLine.arguments.contains("-openActivity")
    @State private var showSettingsView = CommandLine.arguments.contains("-openSettings")
    @State private var showAddWalletView = false
    @State private var showImportSheet = false
    @State private var showMediaVault = false
    @State private var galleryFilter: GalleryFilter = .all
    @State private var transcodeRecord: MediaArchiveRecord?
    @State private var draggedToken: Token?
    @State private var selectedToken: Token?
    @AppStorage("lastWalletTab") private var lastWalletTabRaw: String = WalletTab.pay.rawValue
    @State private var activeTab: WalletTab = .pay
    @State private var activeDetentTab: WalletTab? = {
        if CommandLine.arguments.contains("-openPaySheet") { return .pay }
        if CommandLine.arguments.contains("-openQRSheet") { return .qrCode }
        if CommandLine.arguments.contains("-openReceiveSheet") { return .receive }
        return nil
    }()
    @State private var stablecoinService = UnifiedStablecoinService.shared
    @State private var bitcoinService = BitcoinWalletService.shared
    @State private var cashuService = CashuWalletService.shared
    @State private var marketService = MarketDataService.shared
    @State private var isBalanceSplit = false
    @State private var showStablecoinSheet = false
    @EnvironmentObject var wallet: Wallet
    @EnvironmentObject var appearance: Appearance
    @EnvironmentObject var mediaPlayer: MediaPlayerManager
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @EnvironmentObject var mediaArchive: MediaArchiveStore
    @EnvironmentObject var transcodeManager: MediaTranscodeManager
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \WalletAddress.name, ascending: true)],
        animation: .default)
    private var wallets: FetchedResults<WalletAddress>

    private var activeEVMAddress: String {
        let watched = wallet.currentWalletAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        return watched.isEmpty ? (EthereumWalletService.shared.sovereignAddress ?? "") : watched
    }

    private var balanceRefreshKey: String {
        "\(activeEVMAddress.lowercased())|\(wallet.networkEnvironmentRaw)"
    }

    private var btcSpotPriceUSD: Double? {
        marketService.seriesBySymbol["BTC"]?.currentPrice
    }

    private var portfolioSummary: UnifiedPortfolioSummary {
        PortfolioBalanceAggregator.summarize(
            tokens: wallet.tokens,
            unifiedBalance: stablecoinService.unifiedBalance,
            bitcoinSats: bitcoinService.balance.totalSats,
            cashuSats: cashuService.totalBalanceSats,
            btcPriceUSD: btcSpotPriceUSD,
            environment: wallet.networkEnvironment
        )
    }

    private var nonUnifiedTokens: [Token] {
        wallet.tokens.filter { $0.symbol.uppercased() != portfolioSummary.unifiedAssetSymbol }
    }

    private static let balanceSplitSpring = Animation.spring(duration: 0.42, bounce: 0.14)
    
    private var balanceHeader: some View {
        let appFont = appearance.getAppFont()
        let summary = portfolioSummary
        let topDisplayAmount = isBalanceSplit ? summary.unifiedStablecoinUSD : summary.overallNetWorthUSD

        return VStack(spacing: 0) {
            Button {
                OrchardMotion.perform(.selection, animation: Self.balanceSplitSpring) {
                    isBalanceSplit.toggle()
                }
            } label: {
                VStack(spacing: 3) {
                    Text(wallet.formatCurrency(value: topDisplayAmount))
                        .font(appearance.getBalanceFont(size: 34, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.appPrimary)
                        .multilineTextAlignment(.center)
                        .contentTransition(.numericText(value: topDisplayAmount))
                        .animation(Self.balanceSplitSpring, value: isBalanceSplit)
                        .animation(.default, value: summary.overallNetWorthUSD)
                        .animation(.default, value: summary.unifiedStablecoinUSD)

                    if isBalanceSplit {
                        HStack(spacing: 5) {
                            if differentiateWithoutColor {
                                Image(systemName: "dollarsign.circle.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                            } else {
                                Circle()
                                    .fill(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                                    .frame(width: 5.5, height: 5.5)
                            }
                            Text("Stablecoins")
                                .font(.system(.caption, design: appFont).weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        .transition(
                            .asymmetric(
                                insertion: .opacity.combined(with: .offset(y: -6)),
                                removal: .opacity.combined(with: .offset(y: -4))
                            )
                        )
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButtonStyle(isStatic: false, scale: 0.97, haptic: nil))
            .zIndex(1)

            if isBalanceSplit {
                Button {
                    OrchardMotion.perform(.selection, animation: Self.balanceSplitSpring) {
                        isBalanceSplit = false
                    }
                } label: {
                    VStack(spacing: 3) {
                        Text(wallet.formatCurrency(value: summary.volatileAssetsUSD))
                            .font(appearance.getBalanceFont(size: 34, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Color.appPrimary)
                            .multilineTextAlignment(.center)
                            .contentTransition(.numericText(value: summary.volatileAssetsUSD))
                            .animation(.default, value: summary.volatileAssetsUSD)

                        HStack(spacing: 5) {
                            if differentiateWithoutColor {
                                Image(systemName: "bitcoinsign.circle.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast))
                            } else {
                                Circle()
                                    .fill(SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast))
                                    .frame(width: 5.5, height: 5.5)
                            }
                            Text("Bitcoin · Portfolio · eCash")
                                .font(.system(.caption, design: appFont).weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButtonStyle(isStatic: false, scale: 0.97, haptic: nil))
                .padding(.top, 14)
                .zIndex(0)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.92, anchor: .top)),
                        removal: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.92, anchor: .top))
                    )
                )
            }

            if !wallets.isEmpty {
                Button {
                    OrchardMotion.HapticStyle.light.fire()
                    showStablecoinSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Text(isBalanceSplit
                             ? "Manage Stablecoins"
                             : "\(summary.unifiedAssetSymbol) \(wallet.formatCurrency(value: summary.unifiedStablecoinUSD))")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.appPrimary)
                            .contentTransition(.opacity)

                        if summary.gasSponsorshipAvailable {
                            HStack(spacing: 3) {
                                Image(systemName: "fuelpump.slash.fill")
                                    .font(.system(size: 9, weight: .semibold))
                                Text("0 Gas")
                                    .font(.system(.caption2, design: appFont).weight(.bold))
                            }
                            .foregroundStyle(.green)
                        }

                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        (reduceTransparency || colorSchemeContrast == .increased)
                            ? Color(uiColor: .secondarySystemGroupedBackground)
                            : Color.primary.opacity(0.055),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                                lineWidth: SaltAccessiblePalette.borderWidth(contrast: colorSchemeContrast)
                            )
                    )
                    .fixedSize()
                }
                .buttonStyle(TactileButtonStyle(isStatic: false, scale: 0.96, haptic: nil))
                .padding(.top, isBalanceSplit ? 10 : 6)
            }
        }
        .animation(Self.balanceSplitSpring, value: isBalanceSplit)
    }
    
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(.subheadline, design: appearance.getAppFont()).weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color(uiColor: .systemGroupedBackground)
                    .ignoresSafeArea()
                
                if wallet.loadingTokens {
                    VStack(spacing: 0) {
                        balanceHeader
                            .padding(.top, 8)
                            .padding(.bottom, 16)
                        WalletSegmentedControl(
                            selectedTab: $activeTab,
                            onSelect: { tab in
                                activeDetentTab = tab
                            }
                        )
                        .padding(.horizontal, 16)
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else if wallets.count == 0 {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            VStack(spacing: 16) {
                                balanceHeader
                                    .padding(.top, 8)

                                WalletSegmentedControl(
                                    selectedTab: $activeTab,
                                    onSelect: { tab in
                                        activeDetentTab = tab
                                    }
                                )
                                .padding(.horizontal, 16)
                            }

                            VStack(spacing: 8) {
                                Text("No wallets")
                                    .foregroundStyle(.secondary)
                                    .font(.system(.body, design: appearance.getAppFont()))
                                Button(action: { showAddWalletView = true }, label: {
                                    Text("Add wallet")
                                        .font(.system(.headline, design: appearance.getAppFont()))
                                })
                                .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 20, verticalPadding: 10))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .sheet(isPresented: $showAddWalletView) {
                                NavigationStack { AddWalletView() }
                                    .environmentObject(wallet)
                                    .environmentObject(appearance)
                                    .tint(appearance.getAppColor())
                            }

                            HomeEcosystemOverviewSection()
                                .environmentObject(wallet)
                                .environmentObject(appearance)
                                .padding(.horizontal, 16)
                        }
                        .padding(.bottom, 24)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            VStack(spacing: 16) {
                                balanceHeader
                                    .padding(.top, 8)

                                WalletSegmentedControl(
                                    selectedTab: $activeTab,
                                    onSelect: { tab in
                                        activeDetentTab = tab
                                    }
                                )
                                .padding(.horizontal, 16)
                            }

                            HomeEcosystemOverviewSection()
                                .environmentObject(wallet)
                                .environmentObject(appearance)
                                .padding(.horizontal, 16)
                            
                            // Portfolio Section
                            VStack(alignment: .leading, spacing: 6) {
                                sectionHeader("Portfolio")
                                
                                if wallet.tokens.isEmpty && portfolioSummary.unifiedStablecoinUSD == 0 {
                                    HStack {
                                        Spacer()
                                        Text("No crypto")
                                            .foregroundStyle(.secondary)
                                            .font(.system(.body, design: appearance.getAppFont()))
                                            .padding(.vertical, 20)
                                        Spacer()
                                    }
                                } else {
                                    VStack(spacing: 2) {
                                        UnifiedStablecoinPortfolioRow(
                                            assetSymbol: portfolioSummary.unifiedAssetSymbol,
                                            formattedAmount: wallet.formatCurrency(value: portfolioSummary.unifiedStablecoinUSD),
                                            amountValue: portfolioSummary.unifiedStablecoinUSD,
                                            gasSponsored: portfolioSummary.gasSponsorshipAvailable,
                                            onSelect: { showStablecoinSheet = true }
                                        )

                                        ForEach(nonUnifiedTokens) { token in
                                            CryptoListItem(
                                                token: token,
                                                onSelect: { selectedToken = token }
                                            )
                                            .onDrag {
                                                self.draggedToken = token
                                                return NSItemProvider(object: token.id as NSString)
                                            }
                                            .onDrop(
                                                of: [UTType.text],
                                                delegate: PortfolioDropDelegate(
                                                    targetToken: token,
                                                    wallet: wallet,
                                                    draggedToken: $draggedToken
                                                )
                                            )
                                        }
                                    }
                                    .animation(.interactiveSpring(response: 0.28, dampingFraction: 0.82), value: wallet.tokens)
                                }
                            }
                            .padding(.horizontal, 16)
                            
                            // Unified Gallery + Media Vault Section
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(alignment: .center, spacing: 8) {
                                    sectionHeader("Gallery")
                                    Spacer()

                                    Button {
                                        OrchardMotion.HapticStyle.light.fire()
                                        showImportSheet = true
                                    } label: {
                                        Label("Import", systemImage: "plus")
                                            .font(.system(.caption, design: appearance.getAppFont()).weight(.semibold))
                                    }
                                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 10, verticalPadding: 5, minHeight: 30))

                                    Button {
                                        OrchardMotion.HapticStyle.light.fire()
                                        showMediaVault = true
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "film.stack")
                                            Text("Vault")
                                            if transcodeManager.activeJobsCount > 0 {
                                                Text("\(transcodeManager.activeJobsCount)")
                                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(
                                                        SaltAccessiblePalette.prominentFill(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast),
                                                        in: Capsule()
                                                    )
                                                    .foregroundStyle(
                                                        SaltAccessiblePalette.onProminentFill(for: appearance.currentAppColor, scheme: colorScheme, contrast: colorSchemeContrast)
                                                    )
                                            }
                                        }
                                        .font(.system(.caption, design: appearance.getAppFont()).weight(.semibold))
                                    }
                                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 10, verticalPadding: 5, minHeight: 30))
                                }

                                // Filter pills when local media exists
                                if !mediaArchive.records.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(GalleryFilter.allCases) { filter in
                                                let active = galleryFilter == filter
                                                Button {
                                                    OrchardMotion.HapticStyle.selection.fire()
                                                    galleryFilter = filter
                                                } label: {
                                                    Text(filter.rawValue)
                                                        .font(.system(size: 11.5, weight: .semibold, design: appearance.getAppFont()))
                                                }
                                                .buttonStyle(SaltSelectableChipButtonStyle(isSelected: active, appColor: appearance.currentAppColor, compact: true))
                                            }
                                        }
                                    }
                                }

                                let filteredVaultRecords: [MediaArchiveRecord] = {
                                    switch galleryFilter {
                                    case .all, .vault: return mediaArchive.records
                                    case .archived: return mediaArchive.records.filter(\.isArchived)
                                    case .nfts: return []
                                    }
                                }()

                                let showNFTs = (galleryFilter == .all || galleryFilter == .nfts)

                                if wallet.loadingObjects && filteredVaultRecords.isEmpty {
                                    HStack {
                                        Spacer()
                                        ProgressView()
                                            .padding(.vertical, 24)
                                        Spacer()
                                    }
                                } else if (!showNFTs || wallet.objects.isEmpty) && filteredVaultRecords.isEmpty {
                                    HStack {
                                        Spacer()
                                        Text("No media objects yet — tap Import to add videos or audio.")
                                            .foregroundStyle(.secondary)
                                            .font(.system(.body, design: appearance.getAppFont()))
                                            .multilineTextAlignment(.center)
                                            .padding(.vertical, 24)
                                        Spacer()
                                    }
                                } else {
                                    LazyVGrid(columns: [
                                        GridItem(.flexible(minimum: 40), spacing: 12),
                                        GridItem(.flexible(minimum: 40), spacing: 12)
                                    ], spacing: 12) {
                                        ForEach(filteredVaultRecords) { record in
                                            VaultGalleryGridItem(
                                                record: record,
                                                thumbnailURL: mediaArchive.resolvedThumbnailURL(for: record),
                                                onPlay: {
                                                    if let item = mediaArchive.mediaItem(for: record) {
                                                        mediaPlayer.play(item, queue: mediaArchive.playableMediaItems, autoExpand: true)
                                                    }
                                                },
                                                onEncode: { transcodeRecord = record },
                                                onDelete: { mediaArchive.delete(record) }
                                            )
                                        }

                                        if showNFTs {
                                            ForEach(wallet.objects) { object in
                                                ObjectGridItem(object: object)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .padding(.bottom, 24)
                    }
                    .refreshable {
                        self.wallet.reload(reset: false, refresh: true)
                        await stablecoinService.refreshUnifiedBalance(
                            address: activeEVMAddress,
                            environment: wallet.networkEnvironment
                        )
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedToken) { token in
                CryptoDetailView(token: token)
            }
            .navigationDestination(isPresented: $showMediaVault) {
                MediaVaultView()
                    .environmentObject(mediaArchive)
                    .environmentObject(transcodeManager)
                    .environmentObject(mediaPlayer)
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showImportSheet) {
                MediaImportSheet()
                    .environmentObject(mediaArchive)
                    .environmentObject(mediaPlayer)
                    .environmentObject(appearance)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $transcodeRecord) { record in
                if let url = mediaArchive.resolvedMediaURL(for: record) {
                    MediaTranscodeSheet(
                        sourceURL: url,
                        sourceTitle: record.title,
                        sourceDuration: record.metadata.durationSeconds,
                        sourceMetadata: record.metadata
                    )
                    .environmentObject(transcodeManager)
                    .environmentObject(appearance)
                }
            }
            .sheet(item: $activeDetentTab) { tab in
                Group {
                    switch tab {
                    case .pay:
                        PayDetentSheet()
                            .asymmetricSheetCorners()
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.hidden)
                    case .qrCode:
                        ReceiveDetentSheet()
                            .asymmetricSheetCorners()
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.hidden)
                    case .receive:
                        AddFundsSheet()
                            .asymmetricSheetCorners()
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.hidden)
                    }
                }
                .environmentObject(wallet)
                .environmentObject(appearance)
                .environment(\.managedObjectContext, viewContext)
                .tint(appearance.getAppColor())
                .fontDesign(appearance.getAppFont())
            }
            .sheet(isPresented: $showStablecoinSheet) {
                UnifiedStablecoinActionSheet()
                    .environmentObject(wallet)
                    .environmentObject(appearance)
                    .tint(appearance.getAppColor())
                    .fontDesign(appearance.getAppFont())
            }
            .task(id: balanceRefreshKey) {
                await stablecoinService.refreshUnifiedBalance(
                    address: activeEVMAddress,
                    environment: wallet.networkEnvironment
                )
                if marketService.seriesBySymbol["BTC"] == nil {
                    await marketService.refreshWatchlist()
                }
            }
            .onAppear {
                if let savedTab = WalletTab(rawValue: lastWalletTabRaw) {
                    activeTab = savedTab
                }
            }
            .onChange(of: activeTab) { _, newTab in
                lastWalletTabRaw = newTab.rawValue
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showActivityView.toggle() }, label: { Image(systemName: "text.page").font(.headline) })
                        .sheet(isPresented: $showActivityView) {
                            ActivityView()
                                .environmentObject(wallet)
                                .environmentObject(appearance)
                        }
                }
                
                if #available(iOS 26.0, *) {
                    ToolbarSpacer(.fixed, placement: .navigationBarTrailing)
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showSettingsView.toggle() }, label: { Image(systemName: "gear").font(.headline) })
                        .sheet(isPresented: $showSettingsView) {
                            SettingsView(showSettingsView: $showSettingsView)
                                .environmentObject(wallet)
                                .environmentObject(appearance)
                                .environmentObject(mediaArchive)
                                .environmentObject(mediaPlayer)
                                .environment(\.managedObjectContext, viewContext)
                        }
                }
            }
        }
    }
}

struct CryptoView_Previews: PreviewProvider {
    static var previews: some View {
        CoinsView()
            .environmentObject(Wallet())
            .environmentObject(Appearance())
            .environmentObject(MediaPlayerManager())
            .environmentObject(MediaArchiveStore())
            .environmentObject(MediaTranscodeManager())
    }
}

private struct VaultGalleryGridItem: View {
    let record: MediaArchiveRecord
    let thumbnailURL: URL?
    let onPlay: () -> Void
    let onEncode: () -> Void
    let onDelete: () -> Void

    @EnvironmentObject var appearance: Appearance
    @EnvironmentObject var mediaPlayer: MediaPlayerManager
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let isCurrent = mediaPlayer.currentItem?.archiveRecordID == record.id
        let isActivelyPlaying = isCurrent && mediaPlayer.isPlaying

        Button(action: onPlay) {
            ZStack(alignment: .bottomTrailing) {
                PlayerArtworkImage(
                    url: thumbnailURL,
                    cachedImage: ArtworkPaletteExtractor.shared.cachedImage(for: thumbnailURL),
                    fallbackSymbol: record.mediaKind.badgeSymbol
                )
                .aspectRatio(1, contentMode: .fill)
                .accessibilityIgnoresInvertColors(true)

                LinearGradient(
                    colors: [.black.opacity(0.35), .clear, .black.opacity(0.68)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                VStack {
                    HStack(spacing: 4) {
                        if let primaryBadge = record.metadata.compactBadges.first {
                            Text(primaryBadge)
                                .font(.system(size: 9.5, weight: .bold, design: appearance.getAppFont()))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(.black.opacity(0.55), in: Capsule())
                        }
                        if record.metadata.hasDolbyVision {
                            Text("DV")
                                .font(.system(size: 9.5, weight: .bold, design: appearance.getAppFont()))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(.indigo.opacity(0.85), in: Capsule())
                        }
                        Spacer()
                    }
                    .padding(8)

                    Spacer()

                    HStack(alignment: .bottom, spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(record.title)
                                .font(.system(size: 12, weight: .semibold, design: appearance.getAppFont()))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(record.metadata.primaryVideoCodec?.shortLabel ?? record.metadata.container.displayName)
                                .font(.system(size: 10, weight: .medium, design: appearance.getAppFont()))
                                .foregroundStyle(.white.opacity(0.82))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        ZStack {
                            Circle()
                                .fill(reduceTransparency ? AnyShapeStyle(Color.black.opacity(0.85)) : AnyShapeStyle(.ultraThinMaterial))
                                .frame(width: 30, height: 30)
                                .overlay(
                                    Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.6)
                                )
                            Image(systemName: isActivelyPlaying ? "waveform" : record.mediaKind.badgeSymbol)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .symbolEffect(.variableColor.iterative, isActive: isActivelyPlaying)
                        }
                    }
                    .padding(10)
                }
            }
            .aspectRatio(1, contentMode: .fill)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isCurrent ? appearance.getAppColor().opacity(0.85) : Color.clear,
                        lineWidth: isCurrent ? 2 : 0
                    )
            )
        }
        .buttonStyle(TransportPressButtonStyle())
        .contextMenu {
            Button(action: onPlay) {
                Label("Play Now", systemImage: "play.fill")
            }
            Button(action: onEncode) {
                Label("Encode / Archive Copy", systemImage: "cpu")
            }
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label("Delete from Vault", systemImage: "trash")
            }
        }
    }
}

private struct PortfolioDropDelegate: DropDelegate {
    let targetToken: Token
    let wallet: Wallet
    @Binding var draggedToken: Token?
    
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
    
    func performDrop(info: DropInfo) -> Bool {
        draggedToken = nil
        return true
    }
    
    func dropEntered(info: DropInfo) {
        guard let draggedToken, draggedToken.id != targetToken.id else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.82)) {
            wallet.reorderToken(dragged: draggedToken, target: targetToken)
        }
    }
}

private struct UnifiedStablecoinPortfolioRow: View {
    @EnvironmentObject private var appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    let assetSymbol: String
    let formattedAmount: String
    let amountValue: Double
    let gasSponsored: Bool
    let onSelect: () -> Void

    var body: some View {
        let appFont = appearance.getAppFont()

        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 12) {
                AvatarView(
                    text: assetSymbol == "EURC" ? "EURC" : "USD Coin",
                    iconURL: assetSymbol == "USDC"
                        ? "https://assets.coingecko.com/coins/images/6319/small/usdc.png"
                        : nil
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(assetSymbol == "EURC" ? "Euro Coin" : "USD Coin")
                            .lineLimit(1)
                            .font(.system(.headline, design: appFont))
                            .foregroundStyle(Color.appPrimary)

                        Spacer()

                        if gasSponsored {
                            let positive = SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                            HStack(spacing: 3) {
                                if differentiateWithoutColor {
                                    Image(systemName: "fuelpump.slash.fill")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                Text("0 Gas")
                                    .font(.system(size: 11, weight: .semibold, design: appFont))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(positive.opacity(0.14), in: Capsule())
                            .overlay {
                                if colorSchemeContrast == .increased {
                                    Capsule().strokeBorder(positive.opacity(0.6), lineWidth: 1)
                                }
                            }
                            .foregroundStyle(positive)
                        } else {
                            Text("Unified")
                                .font(.system(.caption, design: appFont).weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(formattedAmount)
                            .font(.system(.body, design: appFont))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText(value: amountValue))
                            .animation(.default, value: amountValue)

                        Text("· Multi-Chain")
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(colorSchemeContrast == .increased ? .secondary : .tertiary)
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold, design: appFont))
                    .foregroundStyle(Color(uiColor: .tertiaryLabel))
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle(isStatic: false, scale: 0.98, haptic: nil))
    }
}
