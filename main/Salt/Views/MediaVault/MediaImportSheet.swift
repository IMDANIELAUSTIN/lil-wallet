//
//  MediaImportSheet.swift
//  Salt
//
//  Unified media importer supporting iOS Files (MP4, MOV, MKV, WebM, AV1, AV2, VVC, VP9, AC-4),
//  HDR/Dolby Vision-preserving Photos Library import, and Direct URL / HLS / SRT / IPFS / Arweave streams.
//

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct MediaImportSheet: View {
    @EnvironmentObject var archiveStore: MediaArchiveStore
    @EnvironmentObject var mediaPlayer: MediaPlayerManager
    @EnvironmentObject var appearance: Appearance
    @Environment(\.dismiss) private var dismiss

    @State private var showFileImporter = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var streamURLString: String = ""
    @State private var streamTitle: String = ""
    @State private var autoPlayAfterImport: Bool = true
    @State private var importError: String?
    @State private var importSuccessMessage: String?

    var body: some View {
        let appFont = appearance.getAppFont()

        NavigationStack {
            Form {
                Section {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Import from Files")
                                    .font(.system(.body, design: appFont).weight(.semibold))
                                    .foregroundStyle(Color.appPrimary)
                                Text("MP4, MOV, MKV, WebM, AV1, AV2, VVC, VP9, AC-4")
                                    .font(.system(.caption, design: appFont))
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "folder.badge.plus")
                                .foregroundStyle(appearance.getAppColor())
                        }
                    }

                    PhotosPicker(
                        selection: $selectedPhotoItems,
                        maxSelectionCount: 5,
                        matching: .videos,
                        photoLibrary: .shared()
                    ) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Import from Photos Library")
                                    .font(.system(.body, design: appFont).weight(.semibold))
                                    .foregroundStyle(Color.appPrimary)
                                Text("Preserves original 10-bit HDR & Dolby Vision assets")
                                    .font(.system(.caption, design: appFont))
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "photo.on.rectangle.angled")
                                .foregroundStyle(appearance.getAppColor())
                        }
                    }
                } header: {
                    Text("Local Media & Archive")
                }

                Section {
                    TextField("https://, hls (.m3u8), srt://, ipfs://, ar://", text: $streamURLString)
                        .font(.system(.body, design: appFont))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)

                    TextField("Optional Title", text: $streamTitle)
                        .font(.system(.body, design: appFont))

                    Button {
                        importDirectStream()
                    } label: {
                        HStack {
                            Spacer()
                            if archiveStore.isImporting {
                                ProgressView()
                                    .padding(.trailing, 6)
                            }
                            Text("Add Stream to Vault")
                                .font(.system(.headline, design: appFont))
                            Spacer()
                        }
                    }
                    .disabled(streamURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || archiveStore.isImporting)
                } header: {
                    Text("Direct Network / Decentralized Stream")
                }

                Section {
                    Toggle("Play immediately after import", isOn: $autoPlayAfterImport)
                        .font(.system(.body, design: appFont))
                }

                if let importError {
                    Section {
                        Label(importError, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(.footnote, design: appFont))
                            .foregroundStyle(.red)
                    }
                }

                if let importSuccessMessage {
                    Section {
                        Label(importSuccessMessage, systemImage: "checkmark.circle.fill")
                            .font(.system(.footnote, design: appFont))
                            .foregroundStyle(.green)
                    }
                }
            }
            .navigationTitle("Import Media")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(.body, design: appFont).weight(.semibold))
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: UTType.saltImportableMediaTypes,
                allowsMultipleSelection: true
            ) { result in
                handleFileImportResult(result)
            }
            .onChange(of: selectedPhotoItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                handlePhotoImport(newItems)
            }
        }
        .fontDesign(appFont)
    }

    private func handleFileImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let urls):
            importError = nil
            Task { @MainActor in
                var lastRecord: MediaArchiveRecord?
                for url in urls {
                    do {
                        lastRecord = try await archiveStore.importLocalFile(from: url, origin: .importedFile, markArchived: true)
                    } catch {
                        importError = error.localizedDescription
                    }
                }
                if let rec = lastRecord {
                    importSuccessMessage = "Imported & archived \(urls.count) item(s)."
                    if autoPlayAfterImport, let playable = archiveStore.mediaItem(for: rec) {
                        dismiss()
                        mediaPlayer.play(playable, queue: archiveStore.playableMediaItems, autoExpand: true)
                    }
                }
            }
        }
    }

    private func handlePhotoImport(_ items: [PhotosPickerItem]) {
        importError = nil
        Task { @MainActor in
            var lastRecord: MediaArchiveRecord?
            for item in items {
                do {
                    lastRecord = try await archiveStore.importFromPhotosItem(item)
                } catch {
                    importError = error.localizedDescription
                }
            }
            selectedPhotoItems = []
            if let rec = lastRecord {
                importSuccessMessage = "Imported \(items.count) video(s) from Photos."
                if autoPlayAfterImport, let playable = archiveStore.mediaItem(for: rec) {
                    dismiss()
                    mediaPlayer.play(playable, queue: archiveStore.playableMediaItems, autoExpand: true)
                }
            }
        }
    }

    private func importDirectStream() {
        let trimmed = streamURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        importError = nil
        Task { @MainActor in
            do {
                let rec = try await archiveStore.importStreamURL(
                    trimmed,
                    customTitle: streamTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                importSuccessMessage = "Added \(rec.title) to Media Vault."
                streamURLString = ""
                streamTitle = ""
                if autoPlayAfterImport, let playable = archiveStore.mediaItem(for: rec) {
                    dismiss()
                    mediaPlayer.play(playable, queue: archiveStore.playableMediaItems, autoExpand: true)
                }
            } catch {
                importError = error.localizedDescription
            }
        }
    }
}
