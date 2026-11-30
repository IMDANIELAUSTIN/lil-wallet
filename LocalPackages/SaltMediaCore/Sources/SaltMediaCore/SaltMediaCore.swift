//
//  SaltMediaCore.swift
//  SaltMediaCore
//
//  Swift 6 async facade over CSaltFFmpegBridge (libavformat, libavcodec, FFmpegKit, FFprobeKit).
//

import Foundation
@_exported import CSaltFFmpegBridge

public struct FFmpegTranscodeProgress: Sendable {
    public let sessionId: Int64
    public let frameNumber: Int
    public let fps: Float
    public let bitrateKbps: Double
    public let timeSeconds: Double
    public let speed: Double
    public let outputSizeBytes: Int64

    public init(from stats: SaltFFmpegTranscodeStatistics) {
        self.sessionId = stats.sessionId
        self.frameNumber = Int(stats.videoFrameNumber)
        self.fps = stats.videoFps
        self.bitrateKbps = stats.bitrateKbps
        self.timeSeconds = stats.timeMilliseconds / 1000.0
        self.speed = stats.speed
        self.outputSizeBytes = stats.outputSizeBytes
    }
}

public struct FFmpegCommandResult: Sendable {
    public let succeeded: Bool
    public let cancelled: Bool
    public let returnCode: Int
    public let logOutput: String
}

public enum SaltMediaEngineInfo {
    public static var ffmpegVersion: String {
        SaltFFmpegToolkit.ffmpegVersionString()
    }

    public static var availableFFmpegCodecs: [String] {
        SaltFFmpegToolkit.availableCodecCapabilities()
    }

    public static func registerAppleSupplementalDecoders() {
        SaltFFmpegDemuxDecoder.registerSupplementalHardwareDecoders()
    }

    public static func probeJSON(for inputPathOrURL: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            SaltFFmpegToolkit.probeJSON(forInput: inputPathOrURL) { json, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let json {
                    continuation.resume(returning: json)
                } else {
                    continuation.resume(throwing: NSError(
                        domain: "com.astndsgn.salt.ffmpeg",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "FFprobe returned empty JSON output."]
                    ))
                }
            }
        }
    }

    @discardableResult
    public static func runFFmpeg(
        arguments: [String],
        onSessionCreated: (@Sendable (Int) -> Void)? = nil,
        onProgress: (@Sendable (FFmpegTranscodeProgress) -> Void)? = nil,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async -> FFmpegCommandResult {
        await withCheckedContinuation { continuation in
            let sessionID = SaltFFmpegToolkit.executeAsync(
                withArguments: arguments,
                onProgress: { stats in
                    onProgress?(FFmpegTranscodeProgress(from: stats))
                },
                onLog: { message in
                    onLog?(message)
                },
                onComplete: { success, cancelled, code, output in
                    continuation.resume(returning: FFmpegCommandResult(
                        succeeded: success,
                        cancelled: cancelled,
                        returnCode: code,
                        logOutput: output ?? ""
                    ))
                }
            )
            onSessionCreated?(sessionID)
        }
    }

    public static func cancelFFmpegSession(_ sessionID: Int) {
        SaltFFmpegToolkit.cancelSession(sessionID)
    }

    public static func cancelAllFFmpegSessions() {
        SaltFFmpegToolkit.cancelAllSessions()
    }
}
