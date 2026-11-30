//
//  MediaFormatCatalog.swift
//  Salt
//
//  Canonical codec, container, HDR/Dolby Vision, Dolby Atmos/AC-4, hardware capability,
//  and live playback telemetry vocabulary for Salt's hybrid media platform.
//

import Foundation
import UniformTypeIdentifiers
import VideoToolbox
import CoreMedia

// MARK: - Container Format

enum ContainerFormat: String, Codable, Hashable, Sendable, CaseIterable {
    case mp4
    case mov
    case m4v
    case mkv
    case webm
    case mpegTS
    case ivf
    case hls
    case rawAVC
    case rawHEVC
    case rawAV1
    case rawAV2
    case rawVVC
    case rawVP9
    case rawAC4
    case audioContainer
    case unknown

    var displayName: String {
        switch self {
        case .mp4: return "MP4"
        case .mov: return "MOV"
        case .m4v: return "M4V"
        case .mkv: return "MKV"
        case .webm: return "WebM"
        case .mpegTS: return "MPEG-TS"
        case .ivf: return "IVF"
        case .hls: return "HLS"
        case .rawAVC: return "AVC Bitstream"
        case .rawHEVC: return "HEVC Bitstream"
        case .rawAV1: return "AV1 OBU"
        case .rawAV2: return "AV2 OBU"
        case .rawVVC: return "VVC Bitstream"
        case .rawVP9: return "VP9 Stream"
        case .rawAC4: return "Dolby AC-4"
        case .audioContainer: return "Audio"
        case .unknown: return "Media"
        }
    }

    var fileExtension: String {
        switch self {
        case .mp4: return "mp4"
        case .mov: return "mov"
        case .m4v: return "m4v"
        case .mkv: return "mkv"
        case .webm: return "webm"
        case .mpegTS: return "ts"
        case .ivf: return "ivf"
        case .hls: return "m3u8"
        case .rawAVC: return "h264"
        case .rawHEVC: return "hevc"
        case .rawAV1: return "av1"
        case .rawAV2: return "av2"
        case .rawVVC: return "vvc"
        case .rawVP9: return "vp9"
        case .rawAC4: return "ac4"
        case .audioContainer: return "m4a"
        case .unknown: return "mp4"
        }
    }

    var isAppleNativeContainer: Bool {
        switch self {
        case .mp4, .mov, .m4v, .hls, .audioContainer:
            return true
        default:
            return false
        }
    }

    static func infer(fromExtension ext: String) -> ContainerFormat {
        switch ext.lowercased() {
        case "mp4": return .mp4
        case "mov": return .mov
        case "m4v": return .m4v
        case "mkv", "mk3d", "mka": return .mkv
        case "webm": return .webm
        case "ts", "m2ts", "mts": return .mpegTS
        case "ivf": return .ivf
        case "m3u8": return .hls
        case "h264", "264", "avc": return .rawAVC
        case "h265", "265", "hevc": return .rawHEVC
        case "av1", "obu": return .rawAV1
        case "av2": return .rawAV2
        case "vvc", "266", "h266": return .rawVVC
        case "vp9": return .rawVP9
        case "ac4": return .rawAC4
        case "mp3", "m4a", "wav", "aac", "flac", "ogg", "opus", "aiff", "alac", "ec3", "ac3":
            return .audioContainer
        default:
            return .unknown
        }
    }

    static func infer(fromFFprobeFormat formatName: String, fallbackExtension ext: String) -> ContainerFormat {
        let lower = formatName.lowercased()
        if lower.contains("matroska") {
            return ext.lowercased() == "webm" ? .webm : .mkv
        }
        if lower.contains("webm") { return .webm }
        if lower.contains("mov") || lower.contains("mp4") {
            if ext.lowercased() == "mov" { return .mov }
            if ext.lowercased() == "m4v" { return .m4v }
            if ext.lowercased() == "m4a" { return .audioContainer }
            return .mp4
        }
        if lower.contains("mpegts") { return .mpegTS }
        if lower.contains("ivf") { return .ivf }
        if lower.contains("hls") { return .hls }
        if lower.contains("vvc") { return .rawVVC }
        if lower.contains("av1") { return .rawAV1 }
        if lower.contains("ac4") { return .rawAC4 }
        return infer(fromExtension: ext)
    }
}

// MARK: - Video Codec

enum VideoCodecType: String, Codable, Hashable, Sendable, CaseIterable {
    case avc
    case hevc
    case vp9
    case av1
    case vvc
    case av2
    case proRes
    case mpeg4
    case unknown

    var shortLabel: String {
        switch self {
        case .avc: return "AVC"
        case .hevc: return "HEVC"
        case .vp9: return "VP9"
        case .av1: return "AV1"
        case .vvc: return "VVC"
        case .av2: return "AV2"
        case .proRes: return "ProRes"
        case .mpeg4: return "MPEG-4"
        case .unknown: return "Video"
        }
    }

    var fullLabel: String {
        switch self {
        case .avc: return "AVC (H.264)"
        case .hevc: return "HEVC (H.265)"
        case .vp9: return "VP9"
        case .av1: return "AV1"
        case .vvc: return "VVC (H.266)"
        case .av2: return "AV2 (AOMedia)"
        case .proRes: return "Apple ProRes"
        case .mpeg4: return "MPEG-4 Part 2"
        case .unknown: return "Unknown Video"
        }
    }

    static func parse(codecName: String?, codecTag: String? = nil) -> VideoCodecType {
        let name = (codecName ?? "").lowercased()
        let tag = (codecTag ?? "").lowercased()

        if tag == "av02" || tag == "av2 " || name == "av2" || name.contains("avm") { return .av2 }
        if name == "vvc" || name == "h266" || name == "libvvenc" || tag == "vvc1" || tag == "vvi1" { return .vvc }
        if name == "av1" || name == "libdav1d" || name == "libsvtav1" || name == "libaom-av1" || tag == "av01" || tag == "dav1" { return .av1 }
        if name == "vp9" || name == "libvpx-vp9" || tag == "vp09" || tag == "vp90" { return .vp9 }
        if name == "hevc" || name == "h265" || tag == "hvc1" || tag == "hev1" || tag == "dvh1" || tag == "dvhe" { return .hevc }
        if name == "h264" || name == "avc" || name == "avc1" || tag == "avc1" || tag == "avc3" { return .avc }
        if name.contains("prores") { return .proRes }
        if name.contains("mpeg4") || tag == "mp4v" { return .mpeg4 }
        return .unknown
    }
}

// MARK: - Audio Codec

enum AudioCodecType: String, Codable, Hashable, Sendable, CaseIterable {
    case aac
    case alac
    case flac
    case mp3
    case opus
    case vorbis
    case pcm
    case ac3
    case eac3
    case eac3Atmos
    case ac4
    case ac4Atmos
    case trueHD
    case dts
    case unknown

    var displayLabel: String {
        switch self {
        case .aac: return "AAC"
        case .alac: return "ALAC Lossless"
        case .flac: return "FLAC Lossless"
        case .mp3: return "MP3"
        case .opus: return "Opus"
        case .vorbis: return "Vorbis"
        case .pcm: return "PCM"
        case .ac3: return "Dolby Digital"
        case .eac3: return "Dolby Digital Plus"
        case .eac3Atmos: return "Dolby Atmos (DD+)"
        case .ac4: return "Dolby AC-4"
        case .ac4Atmos: return "Dolby Atmos (AC-4)"
        case .trueHD: return "Dolby TrueHD"
        case .dts: return "DTS"
        case .unknown: return "Audio"
        }
    }

    var isDolbyAtmos: Bool {
        self == .eac3Atmos || self == .ac4Atmos
    }

    var isAC4: Bool {
        self == .ac4 || self == .ac4Atmos
    }

    var isAppleAVPlayerNative: Bool {
        switch self {
        case .aac, .alac, .flac, .mp3, .pcm, .ac3, .eac3, .eac3Atmos:
            return true
        case .opus, .vorbis, .ac4, .ac4Atmos, .trueHD, .dts, .unknown:
            return false
        }
    }

    static func parse(codecName: String?, codecTag: String? = nil, profile: String? = nil, isAtmosHint: Bool = false) -> AudioCodecType {
        let name = (codecName ?? "").lowercased()
        let tag = (codecTag ?? "").lowercased()
        let prof = (profile ?? "").lowercased()
        let atmos = isAtmosHint || prof.contains("atmos") || prof.contains("joc") || prof.contains("ims")

        if name == "ac4" || tag == "ac-4" || tag == "dac4" {
            return atmos ? .ac4Atmos : .ac4
        }
        if name == "eac3" || tag == "ec-3" {
            return atmos ? .eac3Atmos : .eac3
        }
        if name == "ac3" || tag == "ac-3" { return .ac3 }
        if name == "truehd" || name == "mlp" { return .trueHD }
        if name == "dts" || name == "dca" { return .dts }
        if name == "aac" || tag == "mp4a" { return .aac }
        if name == "alac" { return .alac }
        if name == "flac" { return .flac }
        if name == "opus" || name == "libopus" { return .opus }
        if name == "vorbis" { return .vorbis }
        if name == "mp3" { return .mp3 }
        if name.hasPrefix("pcm_") { return .pcm }
        return .unknown
    }
}

// MARK: - HDR & Dolby Vision

enum HDRDynamicRange: Codable, Hashable, Sendable {
    case sdr
    case hdr10
    case hdr10Plus
    case hlg
    case dolbyVision(profile: Int, level: Int, compatibilityID: Int?)

    var isHDR: Bool {
        if case .sdr = self { return false }
        return true
    }

    var isDolbyVision: Bool {
        if case .dolbyVision = self { return true }
        return false
    }

    var badgeLabel: String? {
        switch self {
        case .sdr:
            return nil
        case .hdr10:
            return "HDR10"
        case .hdr10Plus:
            return "HDR10+"
        case .hlg:
            return "HLG"
        case .dolbyVision(let profile, _, _):
            return profile > 0 ? "Dolby Vision P\(profile)" : "Dolby Vision"
        }
    }

    var shortBadgeLabel: String? {
        switch self {
        case .sdr: return nil
        case .hdr10: return "HDR10"
        case .hdr10Plus: return "HDR10+"
        case .hlg: return "HLG"
        case .dolbyVision: return "Dolby Vision"
        }
    }
}

// MARK: - Decode Engine & Hardware Capability Detection

enum DecodeEngineKind: String, Codable, Hashable, Sendable {
    case nativeAVPlayer = "Apple AVPlayer (HW)"
    case ffmpegVideoToolboxHW = "FFmpeg + VideoToolbox (HW)"
    case ffmpegSoftwareNEON = "FFmpeg ARM64 NEON"
    case externalAVM = "AOMedia AVM (AV2 SW)"
    case dolbyDAAHybrid = "Dolby DAA + Video Sync"

    var badgeShort: String {
        switch self {
        case .nativeAVPlayer, .ffmpegVideoToolboxHW: return "HW"
        case .ffmpegSoftwareNEON: return "NEON"
        case .externalAVM: return "AVM"
        case .dolbyDAAHybrid: return "DAA"
        }
    }
}

struct HardwareCodecCapabilityReport: Sendable {
    let h264Hardware: Bool
    let hevcHardware: Bool
    let dolbyVisionHEVCHardware: Bool
    let vp9Hardware: Bool
    let av1Hardware: Bool
    let vvcHardware: Bool
    let av2Hardware: Bool

    static func probeCurrentDevice() -> HardwareCodecCapabilityReport {
        if #available(iOS 26.2, *) {
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1)
        }
        return HardwareCodecCapabilityReport(
            h264Hardware: VTIsHardwareDecodeSupported(kCMVideoCodecType_H264),
            hevcHardware: VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC),
            dolbyVisionHEVCHardware: VTIsHardwareDecodeSupported(kCMVideoCodecType_DolbyVisionHEVC),
            vp9Hardware: VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9),
            av1Hardware: VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1),
            vvcHardware: false,
            av2Hardware: false
        )
    }

    func supportsHardwareDecode(for codec: VideoCodecType) -> Bool {
        switch codec {
        case .avc: return h264Hardware
        case .hevc: return hevcHardware
        case .vp9: return vp9Hardware
        case .av1: return av1Hardware
        case .proRes: return true
        case .vvc, .av2, .mpeg4, .unknown: return false
        }
    }
}

// MARK: - Track & Technical Metadata Models

enum MediaTrackKind: String, Codable, Hashable, Sendable {
    case video
    case audio
    case subtitle
    case other
}

struct MediaTrackInfo: Identifiable, Codable, Hashable, Sendable {
    var id: Int { streamIndex }
    let streamIndex: Int
    let kind: MediaTrackKind
    let codecName: String
    let codecTag: String?
    let language: String?
    let title: String?
    let width: Int?
    let height: Int?
    let frameRate: Double?
    let bitDepth: Int?
    let sampleRate: Int?
    let channels: Int?
    let bitrate: Int64?
    let isDefault: Bool
    let isForced: Bool
    let videoCodec: VideoCodecType?
    let audioCodec: AudioCodecType?
    let hdrFormat: HDRDynamicRange?
    let colorPrimaries: String?
    let colorTransfer: String?

    var displayLabel: String {
        var parts: [String] = []
        if let title, !title.isEmpty {
            parts.append(title)
        } else if let language, !language.isEmpty {
            parts.append(Locale.current.localizedString(forLanguageCode: language)?.capitalized ?? language.uppercased())
        } else {
            parts.append("Track \(streamIndex + 1)")
        }

        switch kind {
        case .audio:
            if let audioCodec {
                parts.append(audioCodec.displayLabel)
            } else {
                parts.append(codecName.uppercased())
            }
            if let channels, channels > 0 {
                parts.append(channels == 6 ? "5.1" : (channels == 8 ? "7.1" : (channels == 2 ? "Stereo" : "\(channels)ch")))
            }
        case .subtitle:
            parts.append(codecName.uppercased())
            if isForced { parts.append("Forced") }
        case .video:
            if let videoCodec {
                parts.append(videoCodec.shortLabel)
            }
            if let width, let height, width > 0, height > 0 {
                parts.append("\(width)×\(height)")
            }
        case .other:
            break
        }
        return parts.joined(separator: " · ")
    }
}

struct MediaTechnicalMetadata: Codable, Hashable, Sendable {
    let container: ContainerFormat
    let durationSeconds: TimeInterval
    let fileSizeBytes: Int64?
    let overallBitrate: Int64?
    let videoTracks: [MediaTrackInfo]
    let audioTracks: [MediaTrackInfo]
    let subtitleTracks: [MediaTrackInfo]
    let chapters: [MediaChapter]
    let detectedByBinarySignature: Bool

    var primaryVideoTrack: MediaTrackInfo? {
        videoTracks.first(where: { $0.isDefault }) ?? videoTracks.first
    }

    var primaryAudioTrack: MediaTrackInfo? {
        audioTracks.first(where: { $0.isDefault }) ?? audioTracks.first
    }

    var primaryVideoCodec: VideoCodecType? {
        primaryVideoTrack?.videoCodec
    }

    var primaryAudioCodec: AudioCodecType? {
        primaryAudioTrack?.audioCodec
    }

    var hdrDynamicRange: HDRDynamicRange {
        primaryVideoTrack?.hdrFormat ?? .sdr
    }

    var hasAC4Track: Bool {
        audioTracks.contains { $0.audioCodec?.isAC4 == true } || container == .rawAC4
    }

    var hasDolbyAtmos: Bool {
        audioTracks.contains { $0.audioCodec?.isDolbyAtmos == true }
    }

    var hasDolbyVision: Bool {
        hdrDynamicRange.isDolbyVision
    }

    var resolutionLabel: String? {
        guard let v = primaryVideoTrack, let w = v.width, let h = v.height, w > 0, h > 0 else { return nil }
        if max(w, h) >= 3800 { return "4K UHD" }
        if max(w, h) >= 2500 { return "1440p" }
        if max(w, h) >= 1900 { return "1080p" }
        if max(w, h) >= 1200 { return "720p" }
        return "\(w)×\(h)"
    }

    var compactBadges: [String] {
        var badges: [String] = []
        if let res = resolutionLabel { badges.append(res) }
        if let vCodec = primaryVideoCodec, vCodec != .unknown {
            badges.append(vCodec.shortLabel)
        }
        if let hdr = hdrDynamicRange.shortBadgeLabel {
            badges.append(hdr)
        }
        if hasDolbyAtmos {
            badges.append("Dolby Atmos")
        } else if hasAC4Track {
            badges.append("Dolby AC-4")
        } else if let aCodec = primaryAudioCodec, aCodec != .unknown {
            badges.append(aCodec.displayLabel)
        }
        return badges
    }
}

// MARK: - Playback Controls & Telemetry Enums

enum VideoAspectMode: String, CaseIterable, Identifiable, Sendable {
    case fit = "Fit"
    case fill = "Fill"
    case sixteenByNine = "16:9"
    case cinemaWide = "21:9"

    var id: String { rawValue }
}

enum DolbyAudioEndpoint: String, Codable, Sendable {
    case headphones = "Headphones"
    case builtInSpeakers = "Built-in Speakers"
    case unsupportedExternal = "External / Unvirtualized"
}

struct DolbyDAAStatus: Equatable, Sendable {
    let isSDKInstalled: Bool
    let daaVersion: String
    let apiVersion: String
    let coreDecoderVersion: String
    let latencySamples: Int
    let isActiveForCurrentItem: Bool
    let statusMessage: String

    static let standby = DolbyDAAStatus(
        isSDKInstalled: false,
        daaVersion: "Standby",
        apiVersion: "v3.5.7 Ready",
        coreDecoderVersion: "Pending Drop-In",
        latencySamples: 3168,
        isActiveForCurrentItem: false,
        statusMessage: "Drop licensed Dolby DAA SDK files into Vendor/DolbyDAA/ and run Scripts/setup-dolby-daa.sh to activate AC-4 decoding on device."
    )
}

struct PlaybackTelemetry: Equatable, Sendable {
    var activeBackendName: String = "Idle"
    var decodeEngine: DecodeEngineKind = .nativeAVPlayer
    var videoDecoderLabel: String = "—"
    var isHardwareVideoDecode: Bool = true
    var currentFPS: Double = 0
    var droppedFrames: Int = 0
    var videoBitrateKbps: Double = 0
    var audioDecoderLabel: String = "—"
    var audioSampleRateHz: Int = 48000
    var audioChannels: Int = 2
    var hdrActiveLabel: String = "SDR"
    var dolbyVisionRPUActive: Bool = false
    var dolbyAtmosActive: Bool = false
}

// MARK: - Registered UTTypes for File Importer

extension UTType {
    static let saltMKV = UTType(importedAs: "org.matroska.mkv")
    static let saltWebM = UTType(importedAs: "org.webmproject.webm")
    static let saltAV1 = UTType(importedAs: "com.salt.media.av1")
    static let saltAV2 = UTType(importedAs: "com.salt.media.av2")
    static let saltVVC = UTType(importedAs: "com.salt.media.vvc")
    static let saltVP9 = UTType(importedAs: "com.salt.media.vp9")
    static let saltIVF = UTType(importedAs: "com.salt.media.ivf")
    static let saltAVC = UTType(importedAs: "com.salt.media.avc")
    static let saltHEVC = UTType(importedAs: "com.salt.media.hevc")
    static let saltAC4 = UTType(importedAs: "com.salt.media.ac4")
    static let saltEAC3 = UTType(importedAs: "com.salt.media.eac3")
    static let saltOpus = UTType(importedAs: "org.xiph.opus")

    static var saltImportableMediaTypes: [UTType] {
        [
            .mpeg4Movie,
            .quickTimeMovie,
            .movie,
            .video,
            .audio,
            .mpeg4Audio,
            .mp3,
            .wav,
            .saltMKV,
            .saltWebM,
            .saltAV1,
            .saltAV2,
            .saltVVC,
            .saltVP9,
            .saltIVF,
            .saltAVC,
            .saltHEVC,
            .saltAC4,
            .saltEAC3,
            .saltOpus,
            .data
        ]
    }
}
