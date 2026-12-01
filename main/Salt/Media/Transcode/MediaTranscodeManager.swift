//
//  MediaTranscodeManager.swift
//  Salt
//
//  On-device hardware & software media encoding, transcoding, and archival remuxing
//  engine powered by Apple VideoToolbox / AudioToolbox + FFmpegKit 9.0.2
//  (AVC HW, HEVC 10-bit HDR HW, AV1 SVT-AV1, VP9 libvpx, VVC libvvenc, and opt-in AVM AV2).
//

import Foundation
import SwiftUI
import SaltMediaCore

// MARK: - Transcode Configuration Models

enum TranscodeTargetContainer: String, CaseIterable, Identifiable, Codable, Sendable {
    case mp4 = "MP4"
    case mov = "MOV"
    case mkv = "MKV"
    case webm = "WebM"

    var id: String { rawValue }

    var fileExtension: String {
        rawValue.lowercased()
    }

    var containerFormat: ContainerFormat {
        switch self {
        case .mp4: return .mp4
        case .mov: return .mov
        case .mkv: return .mkv
        case .webm: return .webm
        }
    }
}

enum TranscodeTargetVideoCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case losslessCopy = "Lossless Remux (Copy)"
    case avcHardware = "AVC / H.264 (Apple HW)"
    case hevcHardware10Bit = "HEVC / H.265 10-bit HDR (Apple HW)"
    case av1SVT = "AV1 (SVT-AV1 10-bit)"
    case vp9 = "VP9 (libvpx 10-bit)"
    case vvc = "VVC / H.266 (Fraunhofer VVenC)"
    case av2Experimental = "AV2 (Experimental AVM)"

    var id: String { rawValue }

    var shortBadge: String {
        switch self {
        case .losslessCopy: return "Copy"
        case .avcHardware: return "AVC HW"
        case .hevcHardware10Bit: return "HEVC HW"
        case .av1SVT: return "AV1"
        case .vp9: return "VP9"
        case .vvc: return "VVC"
        case .av2Experimental: return "AV2"
        }
    }

    var recommendedContainer: TranscodeTargetContainer {
        switch self {
        case .losslessCopy, .avcHardware, .hevcHardware10Bit, .av1SVT, .vvc:
            return .mp4
        case .vp9:
            return .webm
        case .av2Experimental:
            return .mkv
        }
    }

    var isAvailableOnThisBuild: Bool {
        if self == .av2Experimental {
            return ExternalVideoCodecRegistry.shared.adapter(forFourCC: "av02")?.isEncoderAvailable ?? false
        }
        return true
    }
}

enum TranscodeTargetAudioCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case copy = "Original (Copy · Preserves Atmos/AC-4)"
    case aacHardware = "AAC (Apple AudioToolbox)"
    case opus = "Opus (High Efficiency)"
    case flac = "FLAC (Lossless)"
    case alac = "ALAC (Apple Lossless)"

    var id: String { rawValue }
}

enum TranscodeQualityPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case archival = "Archival (Highest)"
    case balanced = "Balanced"
    case compact = "Compact"

    var id: String { rawValue }

    var videoBitrateKbps: Int {
        switch self {
        case .archival: return 14_000
        case .balanced: return 6_500
        case .compact: return 2_800
        }
    }

    var crfValue: Int {
        switch self {
        case .archival: return 20
        case .balanced: return 28
        case .compact: return 35
        }
    }
}

struct TranscodeRequest: Sendable {
    let sourceURL: URL
    let sourceTitle: String
    let sourceDuration: TimeInterval
    let container: TranscodeTargetContainer
    let videoCodec: TranscodeTargetVideoCodec
    let audioCodec: TranscodeTargetAudioCodec
    let quality: TranscodeQualityPreset
    let preserveHDRMetadata: Bool
    let saveToArchiveVault: Bool
}

enum TranscodeJobStatus: Equatable, Sendable {
    case queued
    case running
    case completed(outputArchiveID: UUID?)
    case cancelled
    case failed(String)

    var isActive: Bool {
        self == .queued || self == .running
    }
}

struct TranscodeJob: Identifiable, Sendable {
    let id: UUID
    let title: String
    let presetSummary: String
    let sourceDuration: TimeInterval
    var sessionID: Int?
    var status: TranscodeJobStatus
    var progress: Double
    var fps: Float
    var speed: Double
    var bitrateKbps: Double
    var outputSizeBytes: Int64
    var createdAt: Date

    var etaSeconds: TimeInterval? {
        guard status == .running, sourceDuration > 0, speed > 0.05 else { return nil }
        let remainingMedia = max(0, sourceDuration * (1.0 - progress))
        return remainingMedia / speed
    }
}

// MARK: - Transcode Manager

@MainActor
final class MediaTranscodeManager: ObservableObject {
    @Published private(set) var jobs: [TranscodeJob] = []

    weak var archiveStore: MediaArchiveStore?

    var activeJobsCount: Int {
        jobs.filter { $0.status.isActive }.count
    }

    init(archiveStore: MediaArchiveStore? = nil) {
        self.archiveStore = archiveStore
    }

    // MARK: - Build Verified FFmpeg Command Arguments

    nonisolated static func buildFFmpegArguments(
        for request: TranscodeRequest,
        outputURL: URL,
        thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    ) -> [String] {
        let inputPath = request.sourceURL.isFileURL ? request.sourceURL.path : request.sourceURL.absoluteString
        var args: [String] = ["-y", "-i", inputPath]

        // Thermal-aware thread budgeting for sustained Apple Silicon encoding
        let cpuCount = max(2, ProcessInfo.processInfo.processorCount)
        let threadLimit: Int = {
            switch thermalState {
            case .critical: return 2
            case .serious: return max(2, cpuCount / 2)
            default: return max(2, cpuCount - 1)
            }
        }()
        args += ["-threads", "\(threadLimit)"]

        // Map primary streams & preserve chapters/metadata
        args += ["-map", "0:v:0?", "-map", "0:a?", "-map_metadata", "0"]

        // Video Encoder Selection
        switch request.videoCodec {
        case .losslessCopy:
            args += ["-c:v", "copy"]

        case .avcHardware:
            args += [
                "-c:v", "h264_videotoolbox",
                "-b:v", "\(request.quality.videoBitrateKbps)k",
                "-profile:v", "high",
                "-pix_fmt", "yuv420p"
            ]

        case .hevcHardware10Bit:
            args += [
                "-c:v", "hevc_videotoolbox",
                "-b:v", "\(request.quality.videoBitrateKbps)k",
                "-tag:v", "hvc1"
            ]
            if request.preserveHDRMetadata {
                args += ["-profile:v", "main10", "-pix_fmt", "p010le"]
            } else {
                args += ["-profile:v", "main", "-pix_fmt", "yuv420p"]
            }

        case .av1SVT:
            args += [
                "-c:v", "libsvtav1",
                "-crf", "\(request.quality.crfValue)",
                "-preset", "8",
                "-pix_fmt", request.preserveHDRMetadata ? "yuv420p10le" : "yuv420p"
            ]

        case .vp9:
            args += [
                "-c:v", "libvpx-vp9",
                "-crf", "\(request.quality.crfValue)",
                "-b:v", "0",
                "-row-mt", "1",
                "-cpu-used", "4",
                "-pix_fmt", request.preserveHDRMetadata ? "yuv420p10le" : "yuv420p"
            ]

        case .vvc:
            args += [
                "-c:v", "libvvenc",
                "-qp", "\(request.quality.crfValue)",
                "-preset", "faster",
                "-pix_fmt", "yuv420p10le"
            ]

        case .av2Experimental:
            // Handled via dedicated two-stage Y4M -> AVM pipeline in executeJob
            args += ["-c:v", "copy"]
        }

        // Audio Encoder Selection (WebM requires Opus/Vorbis)
        let effectiveAudio: TranscodeTargetAudioCodec = {
            if request.container == .webm && (request.audioCodec == .aacHardware || request.audioCodec == .alac || request.audioCodec == .flac) {
                return .opus
            }
            return request.audioCodec
        }()

        switch effectiveAudio {
        case .copy:
            args += ["-c:a", "copy"]
        case .aacHardware:
            args += ["-c:a", "aac_at", "-b:a", "256k"]
        case .opus:
            args += ["-c:a", "libopus", "-b:a", "192k"]
        case .flac:
            args += ["-c:a", "flac"]
        case .alac:
            args += ["-c:a", "alac"]
        }

        // Fast-start atom relocation for streaming-ready MP4 / MOV archival outputs
        if request.container == .mp4 || request.container == .mov {
            args += ["-movflags", "+faststart"]
        }

        args.append(outputURL.path)
        return args
    }

    // MARK: - Enqueue & Execute Job

    @discardableResult
    func startTranscode(_ request: TranscodeRequest) -> UUID {
        let jobID = UUID()
        let job = TranscodeJob(
            id: jobID,
            title: "\(request.sourceTitle) → \(request.videoCodec.shortBadge)",
            presetSummary: "\(request.container.rawValue) · \(request.videoCodec.shortBadge) · \(request.quality.rawValue)",
            sourceDuration: request.sourceDuration,
            sessionID: nil,
            status: .running,
            progress: 0,
            fps: 0,
            speed: 0,
            bitrateKbps: 0,
            outputSizeBytes: 0,
            createdAt: Date()
        )
        jobs.insert(job, at: 0)

        Task { @MainActor [weak self] in
            await self?.executeJob(id: jobID, request: request)
        }
        return jobID
    }

    private func executeJob(id jobID: UUID, request: TranscodeRequest) async {
        // Handle opt-in AV2 experimental pipeline
        if request.videoCodec == .av2Experimental {
            guard let av2 = ExternalVideoCodecRegistry.shared.adapter(forFourCC: "av02"), av2.isEncoderAvailable else {
                updateJob(id: jobID) { job in
                    job.status = .failed("Experimental AVM AV2 encoder is not compiled. Run Scripts/build-avm-ios.sh --enable to enable.")
                }
                return
            }
            let tempY4M = FileManager.default.temporaryDirectory.appendingPathComponent("salt-av2-\(jobID.uuidString).y4m")
            let tempIVF = FileManager.default.temporaryDirectory.appendingPathComponent("salt-av2-\(jobID.uuidString).ivf")
            defer {
                try? FileManager.default.removeItem(at: tempY4M)
            }
            let y4mResult = await SaltMediaEngineInfo.runFFmpeg(arguments: [
                "-y", "-i", request.sourceURL.path, "-pix_fmt", "yuv420p", "-f", "yuv4mpegpipe", tempY4M.path
            ])
            guard y4mResult.succeeded else {
                updateJob(id: jobID) { $0.status = .failed("Failed preparing raw Y4M stream for AV2 encoder.") }
                return
            }
            do {
                try await av2.encodeRawY4M(inputY4MURL: tempY4M, outputIVFURL: tempIVF, crf: request.quality.crfValue) { [weak self] frac in
                    Task { @MainActor [weak self] in
                        self?.updateJob(id: jobID) { $0.progress = frac }
                    }
                }
                await finalizeOutput(jobID: jobID, outputURL: tempIVF, request: request)
            } catch {
                updateJob(id: jobID) { $0.status = .failed(error.localizedDescription) }
            }
            return
        }

        let tempOut = FileManager.default.temporaryDirectory
            .appendingPathComponent("salt-encode-\(jobID.uuidString).\(request.container.fileExtension)")
        let args = Self.buildFFmpegArguments(for: request, outputURL: tempOut)

        let result = await SaltMediaEngineInfo.runFFmpeg(
            arguments: args,
            onSessionCreated: { [weak self] sessionID in
                Task { @MainActor [weak self] in
                    self?.updateJob(id: jobID) { $0.sessionID = sessionID }
                }
            },
            onProgress: { [weak self] stats in
                Task { @MainActor [weak self] in
                    self?.updateJob(id: jobID) { job in
                        job.fps = stats.fps
                        job.speed = stats.speed
                        job.bitrateKbps = stats.bitrateKbps
                        job.outputSizeBytes = stats.outputSizeBytes
                        if job.sourceDuration > 0 {
                            job.progress = min(max(stats.timeSeconds / job.sourceDuration, 0), 0.99)
                        }
                    }
                }
            }
        )

        if result.cancelled {
            try? FileManager.default.removeItem(at: tempOut)
            updateJob(id: jobID) { $0.status = .cancelled }
        } else if result.succeeded, FileManager.default.fileExists(atPath: tempOut.path) {
            await finalizeOutput(jobID: jobID, outputURL: tempOut, request: request)
        } else {
            try? FileManager.default.removeItem(at: tempOut)
            let tail = result.logOutput.split(separator: "\n").suffix(4).joined(separator: " ")
            updateJob(id: jobID) { $0.status = .failed(tail.isEmpty ? "Encoding failed (code \(result.returnCode))." : tail) }
        }
    }

    private func finalizeOutput(jobID: UUID, outputURL: URL, request: TranscodeRequest) async {
        var archiveID: UUID?
        if request.saveToArchiveVault, let store = archiveStore {
            let newTitle = "\(request.sourceTitle) (\(request.videoCodec.shortBadge))"
            if let record = try? await store.registerGeneratedFile(
                at: outputURL,
                title: newTitle,
                creator: "Encoded · \(request.videoCodec.shortBadge)",
                origin: .transcodedOutput,
                archiveTag: request.videoCodec.shortBadge
            ) {
                archiveID = record.id
            }
        }
        updateJob(id: jobID) { job in
            job.progress = 1.0
            job.status = .completed(outputArchiveID: archiveID)
        }
    }

    func cancelJob(_ jobID: UUID) {
        guard let job = jobs.first(where: { $0.id == jobID }), let sid = job.sessionID else { return }
        SaltMediaEngineInfo.cancelFFmpegSession(sid)
        updateJob(id: jobID) { $0.status = .cancelled }
    }

    func removeFinishedJobs() {
        jobs.removeAll { !$0.status.isActive }
    }

    private func updateJob(id: UUID, mutate: (inout TranscodeJob) -> Void) {
        guard let idx = jobs.firstIndex(where: { $0.id == id }) else { return }
        mutate(&jobs[idx])
    }
}
