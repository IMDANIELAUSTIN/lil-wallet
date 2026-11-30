//
//  AVMRuntimeRegistrar.swift
//  Salt
//
//  Bridges the opt-in C SaltAVMBridge (Option B) into SaltMediaCore's
//  ExternalVideoCodecRegistry when compiled with SALT_HAS_AVM_CODEC=1.
//

import Foundation
import CoreVideo
import SaltMediaCore

final class NativeAVMDecoderSession: ExternalVideoDecoderSession, @unchecked Sendable {
    private var ctx: OpaquePointer?

    init(threads: Int) throws {
        guard let created = salt_avm_decoder_create(Int32(threads)) else {
            throw ExternalVideoCodecError.initializationFailed("salt_avm_decoder_create returned NULL")
        }
        self.ctx = created
    }

    func decodePacket(_ data: Data, ptsSeconds: Double) throws -> [CVPixelBuffer] {
        guard let ctx else { return [] }
        let rc: Int32 = data.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return salt_avm_decoder_decode(ctx, ptr, raw.count)
        }
        if rc != 0 {
            throw ExternalVideoCodecError.decodeFailed("AVM decode returned code \(rc)")
        }
        return []
    }

    func flush() {}

    func close() {
        if let ctx {
            salt_avm_decoder_destroy(ctx)
            self.ctx = nil
        }
    }

    deinit {
        close()
    }
}

struct CompiledAVMCodecAdapter: ExternalVideoCodecAdapter {
    let codecFourCC = "av02"
    let displayName = "AOMedia AV2 (AVM v1.0.0 Experimental)"
    let isDecoderAvailable = true
    let isEncoderAvailable = true

    var versionDescription: String {
        if let cStr = salt_avm_version_string() {
            return String(cString: cStr)
        }
        return "AOMedia AVM"
    }

    func makeDecoderSession(width: Int, height: Int, extradata: Data?) throws -> any ExternalVideoDecoderSession {
        try NativeAVMDecoderSession(threads: max(2, ProcessInfo.processInfo.processorCount - 1))
    }

    func encodeRawY4M(
        inputY4MURL: URL,
        outputIVFURL: URL,
        crf: Int,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        throw ExternalVideoCodecError.encodeFailed("Direct AVM Y4M CLI wrapper requires enabling the AVM encoder pass.")
    }
}

enum AVMRuntimeRegistrar {
    static var isAVMCompiled: Bool {
        salt_avm_is_compiled()
    }

    static var statusSummary: String {
        if let cStr = salt_avm_version_string() {
            return String(cString: cStr)
        }
        return "Standby"
    }

    static func registerIfCompiled() {
        if salt_avm_is_compiled() {
            ExternalVideoCodecRegistry.shared.register(CompiledAVMCodecAdapter())
        }
    }
}
