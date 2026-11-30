//
//  ExternalVideoCodecAdapter.swift
//  SaltMediaCore
//
//  Pluggable next-generation video codec adapter architecture (Option A default for AV2,
//  plus clean registration point for Option B AOMedia AVM reference software codec).
//

import Foundation
import CoreVideo

public enum ExternalVideoCodecError: LocalizedError, Sendable {
    case codecNotCompiled(codecName: String, instructions: String)
    case initializationFailed(String)
    case decodeFailed(String)
    case encodeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .codecNotCompiled(let codecName, let instructions):
            return "\(codecName) software codec is not compiled into this build. \(instructions)"
        case .initializationFailed(let msg):
            return "Failed to initialize external codec: \(msg)"
        case .decodeFailed(let msg):
            return "External video decode failed: \(msg)"
        case .encodeFailed(let msg):
            return "External video encode failed: \(msg)"
        }
    }
}

public protocol ExternalVideoDecoderSession: AnyObject, Sendable {
    func decodePacket(_ data: Data, ptsSeconds: Double) throws -> [CVPixelBuffer]
    func flush()
    func close()
}

public protocol ExternalVideoCodecAdapter: Sendable {
    var codecFourCC: String { get }
    var displayName: String { get }
    var versionDescription: String { get }
    var isDecoderAvailable: Bool { get }
    var isEncoderAvailable: Bool { get }

    func makeDecoderSession(width: Int, height: Int, extradata: Data?) throws -> any ExternalVideoDecoderSession
    func encodeRawY4M(
        inputY4MURL: URL,
        outputIVFURL: URL,
        crf: Int,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws
}

/// Default standby AV2 adapter (Option A): recognizes, probes, imports, and archives AV2
/// streams cleanly without adding AOMedia's research AVM binary weight unless opted in.
public struct StandbyAV2CodecAdapter: ExternalVideoCodecAdapter {
    public let codecFourCC = "av02"
    public let displayName = "AOMedia AV2 (Pluggable Standby)"
    public let versionDescription = "AV2 v1.0.0 Spec · Standby (run Scripts/build-avm-ios.sh --enable for experimental AVM)"
    public let isDecoderAvailable = false
    public let isEncoderAvailable = false

    public init() {}

    public func makeDecoderSession(width: Int, height: Int, extradata: Data?) throws -> any ExternalVideoDecoderSession {
        throw ExternalVideoCodecError.codecNotCompiled(
            codecName: "AV2 (AVM)",
            instructions: "Your AV2 media is archived and recognized. To enable experimental software AV2 decode/encode, run `./Scripts/build-avm-ios.sh --enable` and rebuild."
        )
    }

    public func encodeRawY4M(
        inputY4MURL: URL,
        outputIVFURL: URL,
        crf: Int,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        throw ExternalVideoCodecError.codecNotCompiled(
            codecName: "AV2 (AVM)",
            instructions: "Run `./Scripts/build-avm-ios.sh --enable` to compile AOMedia's experimental AVM v1.0.0 encoder into Salt."
        )
    }
}

/// Thread-safe global registry allowing the host app to plug in AOMedia AVM (Option B)
/// or future FFmpeg native AV2 / SVT-AV2 codecs without altering the playback pipeline.
public final class ExternalVideoCodecRegistry: @unchecked Sendable {
    public static let shared = ExternalVideoCodecRegistry()

    private let lock = NSLock()
    private var adapters: [String: any ExternalVideoCodecAdapter] = [
        "av02": StandbyAV2CodecAdapter()
    ]

    public func register(_ adapter: any ExternalVideoCodecAdapter) {
        lock.lock()
        defer { lock.unlock() }
        adapters[adapter.codecFourCC.lowercased()] = adapter
    }

    public func adapter(forFourCC fourCC: String) -> (any ExternalVideoCodecAdapter)? {
        lock.lock()
        defer { lock.unlock() }
        return adapters[fourCC.lowercased()]
    }

    public var allAdapters: [any ExternalVideoCodecAdapter] {
        lock.lock()
        defer { lock.unlock() }
        return Array(adapters.values)
    }
}
