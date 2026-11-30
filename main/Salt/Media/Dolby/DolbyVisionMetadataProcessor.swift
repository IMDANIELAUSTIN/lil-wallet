//
//  DolbyVisionMetadataProcessor.swift
//  Salt
//
//  Manages Dolby Vision profile classification, HDR10/HLG/DOVI CVPixelBuffer
//  color-space attachments, and iOS 18+/26+ VTHDRPerFrameMetadataGenerationSession
//  integration for hardware-accurate OLED/XDR display tone mapping.
//

import Foundation
import CoreVideo
import CoreMedia
import VideoToolbox

struct DolbyVisionProfileInfo: Sendable {
    let profile: Int
    let level: Int
    let compatibilityID: Int?
    let baseLayerDescription: String
    let supportsDirectAppleDisplayCompositing: Bool

    static func describe(profile: Int, level: Int, compatibilityID: Int?) -> DolbyVisionProfileInfo {
        switch profile {
        case 5:
            return DolbyVisionProfileInfo(
                profile: 5, level: level, compatibilityID: compatibilityID,
                baseLayerDescription: "Single-layer IPTPQc2 (Streaming Dolby Vision)",
                supportsDirectAppleDisplayCompositing: true
            )
        case 7:
            return DolbyVisionProfileInfo(
                profile: 7, level: level, compatibilityID: compatibilityID,
                baseLayerDescription: "UHD Blu-ray Dual-Layer (EL + RPU → Profile 8.1 Base Mapping)",
                supportsDirectAppleDisplayCompositing: false
            )
        case 8:
            let desc: String
            switch compatibilityID {
            case 1: desc = "Profile 8.1 (HDR10 PQ Backward-Compatible)"
            case 2: desc = "Profile 8.2 (SDR Backward-Compatible)"
            case 4: desc = "Profile 8.4 (Apple HLG Backward-Compatible)"
            default: desc = "Profile 8 (Cross-Compatible HDR)"
            }
            return DolbyVisionProfileInfo(
                profile: 8, level: level, compatibilityID: compatibilityID,
                baseLayerDescription: desc,
                supportsDirectAppleDisplayCompositing: true
            )
        case 10:
            return DolbyVisionProfileInfo(
                profile: 10, level: level, compatibilityID: compatibilityID,
                baseLayerDescription: "AV1 Dolby Vision (dav1)",
                supportsDirectAppleDisplayCompositing: true
            )
        default:
            return DolbyVisionProfileInfo(
                profile: profile, level: level, compatibilityID: compatibilityID,
                baseLayerDescription: "Dolby Vision Profile \(profile)",
                supportsDirectAppleDisplayCompositing: true
            )
        }
    }
}

final class DolbyVisionMetadataProcessor: @unchecked Sendable {
    private var hdrMetadataSession: VTHDRPerFrameMetadataGenerationSession?

    init() {
        let options: [CFString: Any] = [
            kVTHDRPerFrameMetadataGenerationOptionsKey_HDRFormats: [
                kVTHDRPerFrameMetadataGenerationHDRFormatType_DolbyVision
            ]
        ]
        var session: VTHDRPerFrameMetadataGenerationSession?
        let status = VTHDRPerFrameMetadataGenerationSessionCreate(
            kCFAllocatorDefault,
            30.0,
            options as CFDictionary,
            &session
        )
        if status == noErr {
            self.hdrMetadataSession = session
        }
    }

    /// Attaches proper BT.2020 / PQ / HLG CoreVideo color-space attachments and optionally
    /// generates per-frame Dolby Vision HDR metadata on 10-bit HDR frames when missing.
    func enrichPixelBuffer(_ pixelBuffer: CVPixelBuffer, hdrRange: HDRDynamicRange, generatePerFrameDolbyVision: Bool = false) {
        switch hdrRange {
        case .sdr:
            return
        case .hdr10, .hdr10Plus, .dolbyVision:
            CVBufferSetAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
            CVBufferSetAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            if case .dolbyVision(_, _, let compatID) = hdrRange, compatID == 4 {
                CVBufferSetAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
            } else {
                CVBufferSetAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, .shouldPropagate)
            }
        case .hlg:
            CVBufferSetAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
            CVBufferSetAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            CVBufferSetAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        }

        if generatePerFrameDolbyVision, let session = hdrMetadataSession {
            _ = VTHDRPerFrameMetadataGenerationSessionAttachMetadata(session, pixelBuffer, true)
        }
    }
}
