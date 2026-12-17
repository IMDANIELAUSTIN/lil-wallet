//
//  MediaVaultView.swift
//  Salt
//
//  Dedicated Plex / VLC-class local Media Vault & Archive manager:
//  search, codec/HDR/Dolby filtering, live transcode queue banner,
//  storage summary, archival management, and instant playback.
//

import SwiftUI

struct MediaVaultView: View {
    enum VaultFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case archived = "Archived"
        case dolbyVision = "Dolby Vision"
        case dolbyAtmos = "Dolby Atmos"
        case av1 = "AV1"
        case vp9 = "VP9"
        case vvc = "VVC"
        case av2 = "AV2"
        case ac4 = "AC-4"

        var id: String { rawValue }
    }

    @EnvironmentObject var archiveStore: MediaArchiveStore
    @EnvironmentObject var transcodeManager: MediaTranscodeManager
    @EnvironmentObject var mediaPlayer: MediaPlayerManager
    @EnvironmentObject var appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var searchText: String = ""
    @State private var selectedFilter: VaultFilter = .all
    @State private var showImportSheet: Bool = false
    @State private var transcodeTarget: MediaArchiveRecord?
    @State private var shareURL: URL?

    private var filteredRecords: [MediaArchiveRecord] {
        archiveStore.records.filter { record in
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                let matchesTitle = record.title.lowercased().contains(q)
                let matchesBadges = record.metadata.compactBadges.joined(separator: " ").lowercased().contains(q)
                guard matchesTitle || matchesBadges else { return false }
            }

            switch selectedFilter {
            case .all: return true
            case .archived: return record.isArchived
            case .dolbyVision: return record.metadata.hasDolbyVision
            case .dolbyAtmos: return record.metadata.hasDolbyAtmos
            case .av1: return record.metadata.primaryVideoCodec == .av1
            case .vp9: return record.metadata.primaryVideoCodec == .vp9
            case .vvc: return record.metadata.primaryVideoCodec == .vvc
            case .av2: return record.metadata.primaryVideoCodec == .av2
            case .ac4: return record.metadata.hasAC4Track
            }
        }
    }

    var body: some View {
        let appFont = appearance.getAppFont()

        List {
            // Storage & Archive Summary Card
            Section {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(archiveStore.records.count) Media Items")
                            .font(.system(.headline, design: appFont))
                            .foregroundStyle(Color.appPrimary)
                        Text("\(archiveStore.archivedCount) archived · \(archiveStore.formattedTotalStorage) on device")
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        showImportSheet = true
                    } label: {
                        Label("Import", systemImage: "plus")
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                    }
                    .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, horizontalPadding: 14, verticalPadding: 8, minHeight: 36))
                }
                .padding(.vertical, 4)
            }

            // Active Encoding Jobs Banner
            if !transcodeManager.jobs.isEmpty {
                Section {
                    ForEach(transcodeManager.jobs.prefix(3)) { job in
                        TranscodeJobRow(job: job) {
                            transcodeManager.cancelJob(job.id)
                        }
                    }
                } header: {
                    HStack {
                        Text("On-Device Encoder Queue")
                        Spacer()
                        if transcodeManager.jobs.contains(where: { !$0.status.isActive }) {
                            Button("Clear") { transcodeManager.removeFinishedJobs() }
                                .font(.caption)
                                .textCase(nil)
                        }
                    }
                }
            }

            // Filter Strip
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(VaultFilter.allCases) { filter in
                            let isSelected = selectedFilter == filter
                            Button {
                                OrchardMotion.HapticStyle.selection.fire()
                                selectedFilter = filter
                            } label: {
                                Text(filter.rawValue)
                                    .font(.system(.caption, design: appFont).weight(.semibold))
                            }
                            .buttonStyle(SaltSelectableChipButtonStyle(isSelected: isSelected, appColor: appearance.currentAppColor, compact: true))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                .listRowBackground(Color.clear)
            }

            // Vault Media List
            if filteredRecords.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 34))
                            .foregroundStyle(.secondary)
                        Text("No matching media in Vault")
                            .font(.system(.headline, design: appFont))
                        Text("Import MP4, MOV, MKV, WebM, AV1, AV2, VVC, VP9, Dolby Vision, or AC-4 files from Files, Photos, or direct stream URLs.")
                            .font(.system(.caption, design: appFont))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                }
            } else {
                Section("Library (\(filteredRecords.count))") {
                    ForEach(filteredRecords) { record in
                        MediaVaultRow(
                            record: record,
                            thumbnailURL: archiveStore.resolvedThumbnailURL(for: record),
                            onPlay: {
                                if let item = archiveStore.mediaItem(for: record) {
                                    mediaPlayer.play(item, queue: archiveStore.playableMediaItems, autoExpand: true)
                                }
                            },
                            onEncode: {
                                transcodeTarget = record
                            }
                        )
                        .contextMenu {
                            Button {
                                if let item = archiveStore.mediaItem(for: record) {
                                    mediaPlayer.play(item, queue: archiveStore.playableMediaItems, autoExpand: true)
                                }
                            } label: {
                                Label("Play Now", systemImage: "play.fill")
                            }

                            Button {
                                if let item = archiveStore.mediaItem(for: record) {
                                    mediaPlayer.addToQueue(item)
                                }
                            } label: {
                                Label("Add to Queue", systemImage: "text.append")
                            }

                            Button {
                                transcodeTarget = record
                            } label: {
                                Label("Encode / Archive Copy", systemImage: "cpu")
                            }

                            Button {
                                archiveStore.toggleArchived(record.id)
                            } label: {
                                Label(
                                    record.isArchived ? "Unmark Archived" : "Mark Archived",
                                    systemImage: record.isArchived ? "archivebox" : "archivebox.fill"
                                )
                            }

                            if let fileURL = archiveStore.resolvedMediaURL(for: record) {
                                ShareLink(item: fileURL) {
                                    Label("Export / Share", systemImage: "square.and.arrow.up")
                                }
                            }

                            Divider()

                            Button(role: .destructive) {
                                archiveStore.delete(record)
                            } label: {
                                Label("Delete from Vault", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            if filteredRecords.indices.contains(idx) {
                                archiveStore.delete(filteredRecords[idx])
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $searchText, prompt: "Search titles, codecs, Dolby Vision...")
        .navigationTitle("Media Vault")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showImportSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showImportSheet) {
            MediaImportSheet()
                .environmentObject(archiveStore)
                .environmentObject(mediaPlayer)
                .environmentObject(appearance)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $transcodeTarget) { record in
            if let url = archiveStore.resolvedMediaURL(for: record) {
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
        .fontDesign(appFont)
    }
}

private struct MediaVaultRow: View {
    let record: MediaArchiveRecord
    let thumbnailURL: URL?
    let onPlay: () -> Void
    let onEncode: () -> Void

    @EnvironmentObject var appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        let appFont = appearance.getAppFont()

        Button(action: onPlay) {
            HStack(spacing: 12) {
                PlayerArtworkImage(
                    url: thumbnailURL,
                    cachedImage: ArtworkPaletteExtractor.shared.cachedImage(for: thumbnailURL),
                    fallbackSymbol: record.mediaKind.badgeSymbol
                )
                .frame(width: 68, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityIgnoresInvertColors(true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(record.title)
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                            .foregroundStyle(Color.appPrimary)
                            .lineLimit(1)
                        if record.isArchived {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.caption2)
                                .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(record.metadata.compactBadges, id: \.self) { badge in
                                Text(badge)
                                    .font(.system(size: 10, weight: .semibold, design: appFont))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                                    .foregroundStyle(Color.appPrimary.opacity(0.85))
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        Text(record.metadata.container.displayName)
                        Text("·")
                        Text(record.formattedFileSize)
                        if record.metadata.durationSeconds > 0 {
                            Text("·")
                            Text(PlayerTimeFormatter.formatElapsed(record.metadata.durationSeconds))
                        }
                    }
                    .font(.system(size: 11, design: appFont).monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                Button(action: onEncode) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
    }
}
