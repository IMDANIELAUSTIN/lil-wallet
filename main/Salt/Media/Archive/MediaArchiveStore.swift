//
//  MediaArchiveStore.swift
//  Salt
//
//  Persistent on-device Media Vault supporting Files import, HDR-preserving Photos import,
//  direct stream bookmarking, SHA-256 content-addressed archiving, FFmpeg thumbnail
//  extraction, and deep codec/HDR/Dolby metadata cataloging.
//

import Foundation
import SwiftUI
import CryptoKit
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers
import SaltMediaCore
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Archive Record Model

struct MediaArchiveRecord: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var creator: String
    var importedAt: Date
    var sourceOrigin: MediaSourceOrigin
    /// Relative path inside SaltMediaArchive/Media/ when stored locally; nil for remote-only streams.
    var localRelativePath: String?
    /// Original stream URL for direct/IPFS/Arweave streams (or nil for local imports).
    var remoteStreamURLString: String?
    /// Optional relative path to extracted thumbnail JPEG inside SaltMediaArchive/Thumbnails/.
    var thumbnailRelativePath: String?
    /// Optional relative path to paired .ac4 sidecar track.
    var ac4SidecarRelativePath: String?
    var sha256Hex: String?
    var isArchived: Bool
    var archiveTag: String?
    var metadata: MediaTechnicalMetadata

    var mediaKind: NFTMediaKind {
        if metadata.videoTracks.isEmpty && !metadata.audioTracks.isEmpty {
            return .song
        }
        return .video
    }

    var formattedFileSize: String {
        guard let bytes = metadata.fileSizeBytes, bytes > 0 else { return "Stream" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Transferable Movie Wrapper (Preserves Original HDR / Dolby Vision Asset)

struct SaltTransferableMovie: Transferable {
    let fileURL: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.fileURL)
        } importing: { received in
            let tempDir = FileManager.default.temporaryDirectory
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = tempDir.appendingPathComponent("salt-photo-\(UUID().uuidString).\(ext)")
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: received.file, to: dest)
            return SaltTransferableMovie(fileURL: dest)
        }
    }
}

// MARK: - Media Archive Store

@MainActor
final class MediaArchiveStore: ObservableObject {
    @Published private(set) var records: [MediaArchiveRecord] = []
    @Published private(set) var isImporting: Bool = false
    @Published var lastError: String?

    let rootDirectory: URL
    let mediaDirectory: URL
    let thumbnailsDirectory: URL
    private let catalogURL: URL

    init(customRootDirectory: URL? = nil) {
        let base: URL
        if let customRootDirectory {
            base = customRootDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            base = appSupport.appendingPathComponent("SaltMediaArchive", isDirectory: true)
        }

        self.rootDirectory = base
        self.mediaDirectory = base.appendingPathComponent("Media", isDirectory: true)
        self.thumbnailsDirectory = base.appendingPathComponent("Thumbnails", isDirectory: true)
        self.catalogURL = base.appendingPathComponent("catalog.json", isDirectory: false)

        ensureDirectoriesExist()
        loadCatalog()
    }

    private func ensureDirectoriesExist() {
        let fm = FileManager.default
        try? fm.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Computed Properties & URL Resolution

    var totalStorageBytes: Int64 {
        records.compactMap { $0.metadata.fileSizeBytes }.reduce(0, +)
    }

    var formattedTotalStorage: String {
        ByteCountFormatter.string(fromByteCount: totalStorageBytes, countStyle: .file)
    }

    var archivedCount: Int {
        records.filter(\.isArchived).count
    }

    var playableMediaItems: [MediaItem] {
        records.compactMap { mediaItem(for: $0) }
    }

    func resolvedMediaURL(for record: MediaArchiveRecord) -> URL? {
        if let rel = record.localRelativePath {
            let localURL = mediaDirectory.appendingPathComponent(rel)
            if FileManager.default.fileExists(atPath: localURL.path) {
                return localURL
            }
        }
        if let remote = record.remoteStreamURLString {
            return MediaURLResolver.resolve(remote)
        }
        return nil
    }

    func resolvedThumbnailURL(for record: MediaArchiveRecord) -> URL? {
        guard let rel = record.thumbnailRelativePath else { return nil }
        let url = thumbnailsDirectory.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func resolvedAC4SidecarURL(for record: MediaArchiveRecord) -> URL? {
        guard let rel = record.ac4SidecarRelativePath else { return nil }
        let url = mediaDirectory.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func mediaItem(for record: MediaArchiveRecord) -> MediaItem? {
        guard let streamURL = resolvedMediaURL(for: record) else { return nil }
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "MM/dd/yyyy"

        let badge: String = {
            if record.metadata.hasDolbyAtmos { return "Dolby Atmos" }
            if record.metadata.hasAC4Track { return "Dolby AC-4" }
            if let audio = record.metadata.primaryAudioCodec { return audio.displayLabel }
            return "Stereo"
        }()

        return MediaItem(
            id: "vault-\(record.id.uuidString)",
            assetID: abs(record.id.hashValue),
            kind: record.mediaKind,
            title: record.title,
            creator: record.creator,
            releaseDateText: dateFormatter.string(from: record.importedAt),
            artworkURL: resolvedThumbnailURL(for: record),
            streamURL: streamURL,
            audioFallbackURL: nil,
            durationHint: record.metadata.durationSeconds > 0 ? record.metadata.durationSeconds : nil,
            audioQualityBadge: badge,
            lyricsOrTranscript: nil,
            chapters: record.metadata.chapters,
            permalinkURL: record.remoteStreamURLString.flatMap(URL.init(string:)),
            sourceAsset: nil,
            sourceOrigin: record.sourceOrigin,
            archiveRecordID: record.id,
            technicalMetadata: record.metadata,
            ac4SidecarURL: resolvedAC4SidecarURL(for: record)
        )
    }

    // MARK: - Import Workflows

    @discardableResult
    func importLocalFile(
        from externalURL: URL,
        origin: MediaSourceOrigin = .importedFile,
        customTitle: String? = nil,
        markArchived: Bool = true
    ) async throws -> MediaArchiveRecord {
        isImporting = true
        lastError = nil
        defer { isImporting = false }

        let accessed = externalURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { externalURL.stopAccessingSecurityScopedResource() }
        }

        // Compute streaming SHA-256 for archival integrity & deduplication
        let sha256 = try await Task.detached(priority: .userInitiated) {
            try Self.computeSHA256(for: externalURL)
        }.value

        if let existing = records.first(where: { $0.sha256Hex == sha256 && $0.localRelativePath != nil }) {
            return existing
        }

        let id = UUID()
        let ext = externalURL.pathExtension.isEmpty ? "mp4" : externalURL.pathExtension.lowercased()
        let safeStem = externalURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (customTitle?.isEmpty == false ? customTitle! : (safeStem.isEmpty ? "Imported Media" : safeStem))
        let storedFileName = "\(id.uuidString).\(ext)"
        let destURL = mediaDirectory.appendingPathComponent(storedFileName)

        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.copyItem(at: externalURL, to: destURL)
        }.value

        let metadata = await MediaProbeService.shared.probe(url: destURL)
        let thumbRel = await generateThumbnailIfPossible(for: destURL, recordID: id, metadata: metadata)

        let record = MediaArchiveRecord(
            id: id,
            title: title,
            creator: origin.displayLabel,
            importedAt: Date(),
            sourceOrigin: origin,
            localRelativePath: storedFileName,
            remoteStreamURLString: nil,
            thumbnailRelativePath: thumbRel,
            ac4SidecarRelativePath: nil,
            sha256Hex: sha256,
            isArchived: markArchived,
            archiveTag: metadata.container.displayName,
            metadata: metadata
        )

        records.insert(record, at: 0)
        saveCatalog()
        return record
    }

    @discardableResult
    func importFromPhotosItem(_ item: PhotosPickerItem) async throws -> MediaArchiveRecord {
        isImporting = true
        lastError = nil
        defer { isImporting = false }

        guard let transferred = try await item.loadTransferable(type: SaltTransferableMovie.self) else {
            let err = NSError(
                domain: "com.astndsgn.salt.archive",
                code: -10,
                userInfo: [NSLocalizedDescriptionKey: "Unable to load selected video from Photos Library."]
            )
            lastError = err.localizedDescription
            throw err
        }

        defer { try? FileManager.default.removeItem(at: transferred.fileURL) }
        return try await importLocalFile(
            from: transferred.fileURL,
            origin: .photosLibrary,
            customTitle: "Photos Video",
            markArchived: true
        )
    }

    @discardableResult
    func importStreamURL(_ rawURLString: String, customTitle: String? = nil) async throws -> MediaArchiveRecord {
        guard let resolved = MediaURLResolver.resolve(rawURLString) else {
            let err = NSError(
                domain: "com.astndsgn.salt.archive",
                code: -11,
                userInfo: [NSLocalizedDescriptionKey: "Invalid media stream URL."]
            )
            lastError = err.localizedDescription
            throw err
        }

        isImporting = true
        lastError = nil
        defer { isImporting = false }

        let metadata = await MediaProbeService.shared.probe(url: resolved)
        let id = UUID()
        let fallbackTitle = resolved.deletingPathExtension().lastPathComponent
        let title = (customTitle?.isEmpty == false ? customTitle! : (fallbackTitle.isEmpty ? (resolved.host ?? "Direct Stream") : fallbackTitle))

        let record = MediaArchiveRecord(
            id: id,
            title: title,
            creator: resolved.host ?? "Direct Stream",
            importedAt: Date(),
            sourceOrigin: .directStream,
            localRelativePath: nil,
            remoteStreamURLString: rawURLString,
            thumbnailRelativePath: nil,
            ac4SidecarRelativePath: nil,
            sha256Hex: nil,
            isArchived: false,
            archiveTag: metadata.container.displayName,
            metadata: metadata
        )

        records.insert(record, at: 0)
        saveCatalog()
        return record
    }

    /// Registers a newly transcoded or archivally remuxed local file into the Vault.
    @discardableResult
    func registerGeneratedFile(
        at tempURL: URL,
        title: String,
        creator: String = "Encoded on Device",
        origin: MediaSourceOrigin = .transcodedOutput,
        archiveTag: String? = nil
    ) async throws -> MediaArchiveRecord {
        let id = UUID()
        let ext = tempURL.pathExtension.isEmpty ? "mp4" : tempURL.pathExtension.lowercased()
        let fileName = "\(id.uuidString).\(ext)"
        let destURL = mediaDirectory.appendingPathComponent(fileName)

        try await Task.detached(priority: .userInitiated) {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.moveItem(at: tempURL, to: destURL)
        }.value

        let sha256 = try? await Task.detached(priority: .utility) {
            try Self.computeSHA256(for: destURL)
        }.value

        let metadata = await MediaProbeService.shared.probe(url: destURL)
        let thumbRel = await generateThumbnailIfPossible(for: destURL, recordID: id, metadata: metadata)

        let record = MediaArchiveRecord(
            id: id,
            title: title,
            creator: creator,
            importedAt: Date(),
            sourceOrigin: origin,
            localRelativePath: fileName,
            remoteStreamURLString: nil,
            thumbnailRelativePath: thumbRel,
            ac4SidecarRelativePath: nil,
            sha256Hex: sha256,
            isArchived: true,
            archiveTag: archiveTag ?? metadata.primaryVideoCodec?.shortLabel ?? metadata.container.displayName,
            metadata: metadata
        )

        records.insert(record, at: 0)
        saveCatalog()
        return record
    }

    func toggleArchived(_ recordID: UUID) {
        guard let idx = records.firstIndex(where: { $0.id == recordID }) else { return }
        records[idx].isArchived.toggle()
        saveCatalog()
    }

    func delete(_ record: MediaArchiveRecord) {
        if let rel = record.localRelativePath {
            try? FileManager.default.removeItem(at: mediaDirectory.appendingPathComponent(rel))
        }
        if let thumb = record.thumbnailRelativePath {
            try? FileManager.default.removeItem(at: thumbnailsDirectory.appendingPathComponent(thumb))
        }
        if let sidecar = record.ac4SidecarRelativePath {
            try? FileManager.default.removeItem(at: mediaDirectory.appendingPathComponent(sidecar))
        }
        records.removeAll { $0.id == record.id }
        saveCatalog()
    }

    func clearNonArchivedCache() {
        let toDelete = records.filter { !$0.isArchived && $0.localRelativePath != nil }
        for rec in toDelete {
            delete(rec)
        }
    }

    // MARK: - Thumbnail Extraction (AVAsset + FFmpeg Fallback for MKV / VP9 / VVC / AV1)

    private func generateThumbnailIfPossible(
        for fileURL: URL,
        recordID: UUID,
        metadata: MediaTechnicalMetadata
    ) async -> String? {
        guard !metadata.videoTracks.isEmpty else { return nil }
        let thumbName = "\(recordID.uuidString).jpg"
        let thumbURL = thumbnailsDirectory.appendingPathComponent(thumbName)

        // 1. Fast Apple AVAssetImageGenerator for native containers
        if metadata.container.isAppleNativeContainer {
            let asset = AVURLAsset(url: fileURL)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 720, height: 720)
            let seekTime = CMTime(seconds: min(2.0, max(0.0, metadata.durationSeconds * 0.15)), preferredTimescale: 600)
            if let cgImage = try? await generator.image(at: seekTime).image {
                #if canImport(UIKit)
                if let jpeg = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.82) {
                    try? jpeg.write(to: thumbURL, options: .atomic)
                    return thumbName
                }
                #endif
            }
        }

        // 2. FFmpegKit frame extraction for MKV, WebM, VP9, AV1, VVC
        let seekSec = String(format: "%.2f", min(2.0, max(0.0, metadata.durationSeconds * 0.1)))
        let result = await SaltMediaEngineInfo.runFFmpeg(arguments: [
            "-y", "-ss", seekSec,
            "-i", fileURL.path,
            "-frames:v", "1",
            "-vf", "scale=720:-2",
            "-q:v", "4",
            thumbURL.path
        ])
        if result.succeeded && FileManager.default.fileExists(atPath: thumbURL.path) {
            return thumbName
        }
        return nil
    }

    // MARK: - Persistence & Hashing

    private func loadCatalog() {
        guard let data = try? Data(contentsOf: catalogURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([MediaArchiveRecord].self, from: data) {
            self.records = decoded
        }
    }

    private func saveCatalog() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: catalogURL, options: .atomic)
    }

    nonisolated static func computeSHA256(for url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
