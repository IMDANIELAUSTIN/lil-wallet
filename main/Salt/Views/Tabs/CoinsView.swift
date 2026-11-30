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
    @EnvironmentObject var wallet: Wallet
    @EnvironmentObject var appearance: Appearance
    @EnvironmentObject var mediaPlayer: MediaPlayerManager
    @EnvironmentObject var mediaArchive: MediaArchiveStore
    @EnvironmentObject var transcodeManager: MediaTranscodeManager
    @Environment(\.managedObjectContext) private var viewContext
    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \WalletAddress.name, ascending: true)],
        animation: .default)
    private var wallets: FetchedResults<WalletAddress>
    
    private var balanceHeader: some View {
        HStack {
            Spacer()
            Text(wallet.formatCurrency(value: wallet.value))
                .font(appearance.getBalanceFont(size: 34, weight: .bold))
                .foregroundStyle(Color.appPrimary)
                .multilineTextAlignment(.center)
                .contentTransition(.numericText(value: wallet.value))
                .animation(.default, value: wallet.value)
            Spacer()
        }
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
                    VStack {
                        balanceHeader
                            .padding(.top, 4)
                            .padding(.bottom, 8)
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else if wallets.count == 0 {
                    VStack {
                        balanceHeader
                            .padding(.top, 4)
                            .padding(.bottom, 8)
                        Spacer()
                        Text("No wallets")
                            .foregroundStyle(.secondary)
                            .font(.system(.body, design: appearance.getAppFont()))
                        Button(action: { showAddWalletView = true }, label: {
                            Text("Add wallet")
                                .font(.system(.headline, design: appearance.getAppFont()))
                        })
                        .buttonStyle(.bordered)
                        .sheet(isPresented: $showAddWalletView) {
                            NavigationStack { AddWalletView() }
                                .environmentObject(wallet)
                                .environmentObject(appearance)
                                .tint(appearance.getAppColor())
                        }
                        Spacer()
                    }
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 24) {
                            balanceHeader
                                .padding(.top, 8)
                                .padding(.bottom, 4)
                            
                            // Portfolio Section
                            VStack(alignment: .leading, spacing: 6) {
                                sectionHeader("Portfolio")
                                
                                if wallet.tokens.isEmpty {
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
                                        ForEach(wallet.tokens) { token in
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
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(Color.primary.opacity(0.08), in: Capsule())
                                            .foregroundStyle(Color.appPrimary)
                                    }
                                    .buttonStyle(.plain)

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
                                                    .background(appearance.getAppColor(), in: Capsule())
                                                    .foregroundStyle(Color(.systemBackground))
                                            }
                                        }
                                        .font(.system(.caption, design: appearance.getAppFont()).weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.primary.opacity(0.08), in: Capsule())
                                        .foregroundStyle(Color.appPrimary)
                                    }
                                    .buttonStyle(.plain)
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
                                                        .padding(.horizontal, 10)
                                                        .padding(.vertical, 5)
                                                        .background(
                                                            active ? appearance.getAppColor() : Color(.secondarySystemGroupedBackground),
                                                            in: Capsule()
                                                        )
                                                        .foregroundStyle(active ? Color(.systemBackground) : Color.appPrimary)
                                                }
                                                .buttonStyle(.plain)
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
                                .fill(.ultraThinMaterial)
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
