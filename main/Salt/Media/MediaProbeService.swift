//
//  MediaProbeService.swift
//  Salt
//
//  Deep media inspector combining:
//  1. Fast binary signature / FourCC / Box scanner (AC-4 sync words, AV2 av02, VVC vvc1,
//     AV1 av01, VP9 vp09, Dolby Vision dvcC/dvvC/dvh1, IVF, Matroska/WebM)
//  2. Full FFprobeKit JSON analysis (tracks, HDR, DOVI profile/level, Atmos, chapters)
//  3. AVURLAsset fast fallback when FFprobe cannot access remote/protected URLs
//

import Foundation
import AVFoundation
import SaltMediaCore

actor MediaProbeService {
    static let shared = MediaProbeService()

    struct BinarySignatureHints: Sendable {
        var detectedContainer: ContainerFormat?
        var detectedVideoCodec: VideoCodecType?
        var detectedAudioCodec: AudioCodecType?
        var detectedDolbyVision: Bool = false
        var detectedAC4SyncFrames: Bool = false
        var width: Int?
        var height: Int?
    }

    func probe(url: URL) async -> MediaTechnicalMetadata {
        let ext = url.pathExtension.lowercased()
        let fileSize = url.isFileURL ? Self.fileSize(at: url) : nil
        let binaryHints = url.isFileURL ? Self.scanBinarySignatures(at: url) : BinarySignatureHints()

        // Try FFprobeKit JSON inspection first for complete track/HDR/DOVI/chapter detail
        let inputArg = url.isFileURL ? url.path : url.absoluteString
        if let jsonString = try? await SaltMediaEngineInfo.probeJSON(for: inputArg),
           let parsed = Self.parseFFprobeJSON(
               jsonString,
               fallbackExtension: ext,
               fileSizeBytes: fileSize,
               binaryHints: binaryHints
           ) {
            return parsed
        }

        // If pure binary signature detected raw AC-4 or AV2/IVF elementary stream
        if binaryHints.detectedAC4SyncFrames || binaryHints.detectedVideoCodec == .av2 {
            return Self.buildMetadataFromBinaryHints(
                url: url,
                ext: ext,
                fileSizeBytes: fileSize,
                hints: binaryHints
            )
        }

        // Fast AVURLAsset fallback (e.g. HLS playlists or Apple-native streams)
        if let avMeta = await Self.probeWithAVFoundation(url: url, ext: ext, fileSizeBytes: fileSize) {
            return avMeta
        }

        return Self.buildMetadataFromBinaryHints(
            url: url,
            ext: ext,
            fileSizeBytes: fileSize,
            hints: binaryHints
        )
    }

    // MARK: - Binary Signature & FourCC Scanner

    nonisolated static func scanBinarySignatures(at url: URL) -> BinarySignatureHints {
        var hints = BinarySignatureHints()
        guard let handle = try? FileHandle(forReadingFrom: url) else { return hints }
        defer { try? handle.close() }

        // Read up to 256 KB from file header (covers ftyp/moov/EBML/IVF/AC-4 sync words)
        let headerData = (try? handle.read(upToCount: 262_144)) ?? Data()
        guard headerData.count >= 4 else { return hints }
        let bytes = [UInt8](headerData)

        // 1. Standalone AC-4 sync frame (ETSI TS 103 190-1 Annex G: 0xAC40 or 0xAC41)
        if bytes[0] == 0xAC && (bytes[1] == 0x40 || bytes[1] == 0x41) {
            hints.detectedContainer = .rawAC4
            hints.detectedAudioCodec = .ac4Atmos
            hints.detectedAC4SyncFrames = true
            return hints
        }

        // 2. IVF container ("DKIF") used by VP9, AV1, and AV2 bitstreams
        if headerData.count >= 32,
           bytes[0] == 0x44, bytes[1] == 0x4B, bytes[2] == 0x49, bytes[3] == 0x46 {
            hints.detectedContainer = .ivf
            let fourCC = String(bytes: bytes[8..<12], encoding: .ascii)?.uppercased() ?? ""
            let width = Int(bytes[12]) | (Int(bytes[13]) << 8)
            let height = Int(bytes[14]) | (Int(bytes[15]) << 8)
            if width > 0 && height > 0 {
                hints.width = width
                hints.height = height
            }
            switch fourCC {
            case "AV02", "AV20": hints.detectedVideoCodec = .av2
            case "AV01": hints.detectedVideoCodec = .av1
            case "VP90": hints.detectedVideoCodec = .vp9
            default: break
            }
            return hints
        }

        // 3. EBML header (Matroska / WebM: 0x1A 0x45 0xDF 0xA3)
        if bytes[0] == 0x1A && bytes[1] == 0x45 && bytes[2] == 0xDF && bytes[3] == 0xA3 {
            let containsWebM = headerData.range(of: Data("webm".utf8)) != nil
            hints.detectedContainer = containsWebM ? .webm : .mkv
            if headerData.range(of: Data("V_AV2".utf8)) != nil || headerData.range(of: Data("av02".utf8)) != nil {
                hints.detectedVideoCodec = .av2
            } else if headerData.range(of: Data("V_MPEGH/ISO/HEVC".utf8)) != nil {
                hints.detectedVideoCodec = .hevc
            } else if headerData.range(of: Data("V_AV1".utf8)) != nil {
                hints.detectedVideoCodec = .av1
            } else if headerData.range(of: Data("V_VP9".utf8)) != nil {
                hints.detectedVideoCodec = .vp9
            } else if headerData.range(of: Data("V_VVC".utf8)) != nil || headerData.range(of: Data("V_MPEGI/ISO/VVC".utf8)) != nil {
                hints.detectedVideoCodec = .vvc
            }
            if headerData.range(of: Data("A_AC4".utf8)) != nil {
                hints.detectedAudioCodec = .ac4Atmos
            }
            return hints
        }

        // 4. ISO BMFF (MP4 / MOV / M4V) box FourCC scan
        if headerData.count >= 12,
           bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 { // "ftyp"
            let brand = String(bytes: bytes[8..<12], encoding: .ascii)?.lowercased() ?? ""
            hints.detectedContainer = brand.hasPrefix("qt") ? .mov : .mp4

            // Check tail moov box too if header didn't contain moov
            var scanBlob = headerData
            if scanBlob.range(of: Data("moov".utf8)) == nil,
               let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? UInt64,
               size > 262_144 {
                let tailOffset = size - min(size, 262_144)
                try? handle.seek(toOffset: tailOffset)
                if let tail = try? handle.read(upToCount: 262_144) {
                    scanBlob.append(tail)
                }
            }

            if scanBlob.range(of: Data("av02".utf8)) != nil { hints.detectedVideoCodec = .av2 }
            else if scanBlob.range(of: Data("vvc1".utf8)) != nil || scanBlob.range(of: Data("vvi1".utf8)) != nil { hints.detectedVideoCodec = .vvc }
            else if scanBlob.range(of: Data("av01".utf8)) != nil || scanBlob.range(of: Data("dav1".utf8)) != nil { hints.detectedVideoCodec = .av1 }
            else if scanBlob.range(of: Data("vp09".utf8)) != nil { hints.detectedVideoCodec = .vp9 }
            else if scanBlob.range(of: Data("dvh1".utf8)) != nil || scanBlob.range(of: Data("dvhe".utf8)) != nil || scanBlob.range(of: Data("hvc1".utf8)) != nil || scanBlob.range(of: Data("hev1".utf8)) != nil {
                hints.detectedVideoCodec = .hevc
            } else if scanBlob.range(of: Data("avc1".utf8)) != nil {
                hints.detectedVideoCodec = .avc
            }

            if scanBlob.range(of: Data("dvcC".utf8)) != nil
                || scanBlob.range(of: Data("dvvC".utf8)) != nil
                || scanBlob.range(of: Data("dvh1".utf8)) != nil
                || scanBlob.range(of: Data("dvhe".utf8)) != nil
                || scanBlob.range(of: Data("dav1".utf8)) != nil {
                hints.detectedDolbyVision = true
            }

            if scanBlob.range(of: Data("ac-4".utf8)) != nil || scanBlob.range(of: Data("dac4".utf8)) != nil {
                hints.detectedAudioCodec = .ac4Atmos
            } else if scanBlob.range(of: Data("ec-3".utf8)) != nil || scanBlob.range(of: Data("dec3".utf8)) != nil {
                hints.detectedAudioCodec = .eac3
            }
        }

        return hints
    }

    // MARK: - FFprobe JSON Parser

    nonisolated static func parseFFprobeJSON(
        _ jsonString: String,
        fallbackExtension ext: String,
        fileSizeBytes: Int64?,
        binaryHints: BinarySignatureHints = BinarySignatureHints()
    ) -> MediaTechnicalMetadata? {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let formatDict = root["format"] as? [String: Any] ?? [:]
        let rawFormatName = formatDict["format_name"] as? String ?? ""
        var container = ContainerFormat.infer(fromFFprobeFormat: rawFormatName, fallbackExtension: ext)
        if container == .unknown, let hinted = binaryHints.detectedContainer {
            container = hinted
        }

        let duration = Double(formatDict["duration"] as? String ?? "") ?? 0
        let size = Int64(formatDict["size"] as? String ?? "") ?? fileSizeBytes
        let overallBitrate = Int64(formatDict["bit_rate"] as? String ?? "")

        var videoTracks: [MediaTrackInfo] = []
        var audioTracks: [MediaTrackInfo] = []
        var subtitleTracks: [MediaTrackInfo] = []

        let rawStreams = root["streams"] as? [[String: Any]] ?? []
        for stream in rawStreams {
            let index = stream["index"] as? Int ?? 0
            let codecTypeStr = (stream["codec_type"] as? String ?? "").lowercased()
            let codecName = stream["codec_name"] as? String ?? "unknown"
            let codecTag = stream["codec_tag_string"] as? String
            let profile = stream["profile"] as? String
            let tags = stream["tags"] as? [String: Any] ?? [:]
            let disposition = stream["disposition"] as? [String: Any] ?? [:]
            let sideDataList = stream["side_data_list"] as? [[String: Any]] ?? []

            let language = tags["language"] as? String
            let title = tags["title"] as? String
            let isDefault = (disposition["default"] as? Int ?? 0) != 0
            let isForced = (disposition["forced"] as? Int ?? 0) != 0
            let bitrate = Int64(stream["bit_rate"] as? String ?? "")

            switch codecTypeStr {
            case "video":
                // Skip embedded cover art (attached_pic)
                if (disposition["attached_pic"] as? Int ?? 0) != 0 { continue }

                let width = stream["width"] as? Int
                let height = stream["height"] as? Int
                let fps = parseFraction(stream["avg_frame_rate"] as? String)
                    ?? parseFraction(stream["r_frame_rate"] as? String)
                let bitDepth = Int(stream["bits_per_raw_sample"] as? String ?? "")
                    ?? inferBitDepth(pixFmt: stream["pix_fmt"] as? String)
                let colorPrimaries = stream["color_primaries"] as? String
                let colorTransfer = stream["color_transfer"] as? String

                var vCodec = VideoCodecType.parse(codecName: codecName, codecTag: codecTag)
                if vCodec == .unknown, let hinted = binaryHints.detectedVideoCodec {
                    vCodec = hinted
                }

                let hdr = parseHDR(
                    colorTransfer: colorTransfer,
                    codecTag: codecTag,
                    sideDataList: sideDataList,
                    binaryDolbyVisionHint: binaryHints.detectedDolbyVision
                )

                videoTracks.append(MediaTrackInfo(
                    streamIndex: index,
                    kind: .video,
                    codecName: codecName,
                    codecTag: codecTag,
                    language: language,
                    title: title,
                    width: width,
                    height: height,
                    frameRate: fps,
                    bitDepth: bitDepth,
                    sampleRate: nil,
                    channels: nil,
                    bitrate: bitrate,
                    isDefault: isDefault,
                    isForced: isForced,
                    videoCodec: vCodec,
                    audioCodec: nil,
                    hdrFormat: hdr,
                    colorPrimaries: colorPrimaries,
                    colorTransfer: colorTransfer
                ))

            case "audio":
                let sampleRate = Int(stream["sample_rate"] as? String ?? "")
                let channels = stream["channels"] as? Int
                let isAtmosSideData = sideDataList.contains {
                    let t = ($0["side_data_type"] as? String ?? "").lowercased()
                    return t.contains("atmos") || t.contains("joc") || t.contains("dolby")
                }
                let aCodec = AudioCodecType.parse(
                    codecName: codecName,
                    codecTag: codecTag,
                    profile: profile,
                    isAtmosHint: isAtmosSideData
                )

                audioTracks.append(MediaTrackInfo(
                    streamIndex: index,
                    kind: .audio,
                    codecName: codecName,
                    codecTag: codecTag,
                    language: language,
                    title: title,
                    width: nil,
                    height: nil,
                    frameRate: nil,
                    bitDepth: nil,
                    sampleRate: sampleRate,
                    channels: channels,
                    bitrate: bitrate,
                    isDefault: isDefault,
                    isForced: isForced,
                    videoCodec: nil,
                    audioCodec: aCodec,
                    hdrFormat: nil,
                    colorPrimaries: nil,
                    colorTransfer: nil
                ))

            case "subtitle":
                subtitleTracks.append(MediaTrackInfo(
                    streamIndex: index,
                    kind: .subtitle,
                    codecName: codecName,
                    codecTag: codecTag,
                    language: language,
                    title: title,
                    width: nil,
                    height: nil,
                    frameRate: nil,
                    bitDepth: nil,
                    sampleRate: nil,
                    channels: nil,
                    bitrate: nil,
                    isDefault: isDefault,
                    isForced: isForced,
                    videoCodec: nil,
                    audioCodec: nil,
                    hdrFormat: nil,
                    colorPrimaries: nil,
                    colorTransfer: nil
                ))

            default:
                break
            }
        }

        // Preserve binary AV2/AC-4 track if FFprobe couldn't identify codec_type
        if videoTracks.isEmpty, binaryHints.detectedVideoCodec == .av2 {
            videoTracks.append(MediaTrackInfo(
                streamIndex: 0,
                kind: .video,
                codecName: "av2",
                codecTag: "av02",
                language: nil,
                title: "AOMedia AV2",
                width: binaryHints.width,
                height: binaryHints.height,
                frameRate: nil,
                bitDepth: 10,
                sampleRate: nil,
                channels: nil,
                bitrate: overallBitrate,
                isDefault: true,
                isForced: false,
                videoCodec: .av2,
                audioCodec: nil,
                hdrFormat: .sdr,
                colorPrimaries: nil,
                colorTransfer: nil
            ))
        }
        if audioTracks.isEmpty, let hintedAudio = binaryHints.detectedAudioCodec, hintedAudio.isAC4 {
            audioTracks.append(MediaTrackInfo(
                streamIndex: videoTracks.count,
                kind: .audio,
                codecName: "ac4",
                codecTag: "ac-4",
                language: nil,
                title: "Dolby AC-4",
                width: nil,
                height: nil,
                frameRate: nil,
                bitDepth: nil,
                sampleRate: 48000,
                channels: 2,
                bitrate: overallBitrate,
                isDefault: true,
                isForced: false,
                videoCodec: nil,
                audioCodec: hintedAudio,
                hdrFormat: nil,
                colorPrimaries: nil,
                colorTransfer: nil
            ))
        }

        var chapters: [MediaChapter] = []
        let rawChapters = root["chapters"] as? [[String: Any]] ?? []
        for (idx, ch) in rawChapters.enumerated() {
            let start = Double(ch["start_time"] as? String ?? "") ?? 0
            let chTags = ch["tags"] as? [String: Any] ?? [:]
            let title = (chTags["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            chapters.append(MediaChapter(
                id: "ch-\(idx)",
                title: (title?.isEmpty == false ? title! : "Chapter \(idx + 1)"),
                startTime: max(0, start)
            ))
        }

        return MediaTechnicalMetadata(
            container: container,
            durationSeconds: max(0, duration),
            fileSizeBytes: size,
            overallBitrate: overallBitrate,
            videoTracks: videoTracks,
            audioTracks: audioTracks,
            subtitleTracks: subtitleTracks,
            chapters: chapters,
            detectedByBinarySignature: binaryHints.detectedVideoCodec != nil || binaryHints.detectedAC4SyncFrames
        )
    }

    // MARK: - Helpers

    private nonisolated static func parseHDR(
        colorTransfer: String?,
        codecTag: String?,
        sideDataList: [[String: Any]],
        binaryDolbyVisionHint: Bool
    ) -> HDRDynamicRange {
        for sd in sideDataList {
            let typeStr = (sd["side_data_type"] as? String ?? "").lowercased()
            if typeStr.contains("dovi") || typeStr.contains("dolby vision") {
                let profile = sd["dv_profile"] as? Int ?? 8
                let level = sd["dv_level"] as? Int ?? 0
                let compat = sd["dv_bl_signal_compatibility_id"] as? Int
                return .dolbyVision(profile: profile, level: level, compatibilityID: compat)
            }
            if typeStr.contains("hdr10+") || typeStr.contains("dynamic hdr plus") {
                return .hdr10Plus
            }
        }

        let tag = (codecTag ?? "").lowercased()
        if tag == "dvh1" || tag == "dvhe" || tag == "dav1" || binaryDolbyVisionHint {
            return .dolbyVision(profile: tag == "dav1" ? 10 : 8, level: 0, compatibilityID: 1)
        }

        let trc = (colorTransfer ?? "").lowercased()
        if trc.contains("smpte2084") || trc.contains("pq") {
            return .hdr10
        }
        if trc.contains("arib-std-b67") || trc.contains("hlg") {
            return .hlg
        }
        return .sdr
    }

    private nonisolated static func parseFraction(_ raw: String?) -> Double? {
        guard let raw, !raw.isEmpty else { return nil }
        let parts = raw.split(separator: "/")
        if parts.count == 2,
           let num = Double(parts[0]),
           let den = Double(parts[1]),
           den > 0 {
            let val = num / den
            return (val.isFinite && val > 0 && val < 240) ? val : nil
        }
        if let val = Double(raw), val.isFinite, val > 0, val < 240 {
            return val
        }
        return nil
    }

    private nonisolated static func inferBitDepth(pixFmt: String?) -> Int {
        guard let pixFmt = pixFmt?.lowercased() else { return 8 }
        if pixFmt.contains("12") { return 12 }
        if pixFmt.contains("10") || pixFmt.contains("p010") { return 10 }
        return 8
    }

    private nonisolated static func buildMetadataFromBinaryHints(
        url: URL,
        ext: String,
        fileSizeBytes: Int64?,
        hints: BinarySignatureHints
    ) -> MediaTechnicalMetadata {
        let container = hints.detectedContainer ?? ContainerFormat.infer(fromExtension: ext)
        var vTracks: [MediaTrackInfo] = []
        var aTracks: [MediaTrackInfo] = []

        if let vCodec = hints.detectedVideoCodec {
            vTracks.append(MediaTrackInfo(
                streamIndex: 0,
                kind: .video,
                codecName: vCodec.rawValue,
                codecTag: vCodec == .av2 ? "av02" : nil,
                language: nil,
                title: vCodec.fullLabel,
                width: hints.width,
                height: hints.height,
                frameRate: nil,
                bitDepth: 10,
                sampleRate: nil,
                channels: nil,
                bitrate: nil,
                isDefault: true,
                isForced: false,
                videoCodec: vCodec,
                audioCodec: nil,
                hdrFormat: hints.detectedDolbyVision ? .dolbyVision(profile: 8, level: 0, compatibilityID: 1) : .sdr,
                colorPrimaries: nil,
                colorTransfer: nil
            ))
        }

        var durationSeconds: TimeInterval = 0
        if hints.detectedAC4SyncFrames {
            // Compute exact AC-4 duration from sync frame count (2048 samples @ 48 kHz per frame)
            if let data = try? Data(contentsOf: url, options: .mappedIfSafe),
               let frameCount = try? AC4FrameParser.countFrames(in: data) {
                durationSeconds = Double(frameCount) * (2048.0 / 48000.0)
            }
            aTracks.append(MediaTrackInfo(
                streamIndex: vTracks.count,
                kind: .audio,
                codecName: "ac4",
                codecTag: "ac-4",
                language: nil,
                title: "Dolby AC-4 Immersive",
                width: nil,
                height: nil,
                frameRate: nil,
                bitDepth: nil,
                sampleRate: 48000,
                channels: 2,
                bitrate: nil,
                isDefault: true,
                isForced: false,
                videoCodec: nil,
                audioCodec: .ac4Atmos,
                hdrFormat: nil,
                colorPrimaries: nil,
                colorTransfer: nil
            ))
        } else if let aCodec = hints.detectedAudioCodec {
            aTracks.append(MediaTrackInfo(
                streamIndex: vTracks.count,
                kind: .audio,
                codecName: aCodec.rawValue,
                codecTag: nil,
                language: nil,
                title: aCodec.displayLabel,
                width: nil,
                height: nil,
                frameRate: nil,
                bitDepth: nil,
                sampleRate: 48000,
                channels: 2,
                bitrate: nil,
                isDefault: true,
                isForced: false,
                videoCodec: nil,
                audioCodec: aCodec,
                hdrFormat: nil,
                colorPrimaries: nil,
                colorTransfer: nil
            ))
        }

        return MediaTechnicalMetadata(
            container: container,
            durationSeconds: durationSeconds,
            fileSizeBytes: fileSizeBytes,
            overallBitrate: nil,
            videoTracks: vTracks,
            audioTracks: aTracks,
            subtitleTracks: [],
            chapters: [],
            detectedByBinarySignature: true
        )
    }

    private static func probeWithAVFoundation(
        url: URL,
        ext: String,
        fileSizeBytes: Int64?
    ) async -> MediaTechnicalMetadata? {
        let asset = AVURLAsset(url: url)
        guard let durationCM = try? await asset.load(.duration),
              let tracks = try? await asset.load(.tracks) else {
            return nil
        }

        let duration = CMTimeGetSeconds(durationCM)
        var vTracks: [MediaTrackInfo] = []
        var aTracks: [MediaTrackInfo] = []

        for (idx, track) in tracks.enumerated() {
            if track.mediaType == .video {
                let size = (try? await track.load(.naturalSize)) ?? .zero
                let fps = (try? await track.load(.nominalFrameRate)) ?? 0
                let mediaCharacteristics = (try? await track.load(.mediaCharacteristics)) ?? []
                let hasHDR = mediaCharacteristics.contains(.containsHDRVideo)
                let formats = (try? await track.load(.formatDescriptions)) ?? []
                var codec: VideoCodecType = .unknown
                var hdr: HDRDynamicRange = hasHDR ? .hdr10 : .sdr

                if let desc = formats.first {
                    let subType = CMFormatDescriptionGetMediaSubType(desc)
                    switch subType {
                    case kCMVideoCodecType_H264: codec = .avc
                    case kCMVideoCodecType_HEVC: codec = .hevc
                    case kCMVideoCodecType_DolbyVisionHEVC:
                        codec = .hevc
                        hdr = .dolbyVision(profile: 8, level: 0, compatibilityID: 4)
                    case kCMVideoCodecType_AV1: codec = .av1
                    case kCMVideoCodecType_VP9: codec = .vp9
                    default: break
                    }
                }

                vTracks.append(MediaTrackInfo(
                    streamIndex: idx,
                    kind: .video,
                    codecName: codec.rawValue,
                    codecTag: nil,
                    language: nil,
                    title: nil,
                    width: Int(abs(size.width)),
                    height: Int(abs(size.height)),
                    frameRate: fps > 0 ? Double(fps) : nil,
                    bitDepth: hasHDR ? 10 : 8,
                    sampleRate: nil,
                    channels: nil,
                    bitrate: nil,
                    isDefault: idx == 0,
                    isForced: false,
                    videoCodec: codec,
                    audioCodec: nil,
                    hdrFormat: hdr,
                    colorPrimaries: nil,
                    colorTransfer: nil
                ))
            } else if track.mediaType == .audio {
                let formats = (try? await track.load(.formatDescriptions)) ?? []
                var aCodec: AudioCodecType = .aac
                var sampleRate = 48000
                var channels = 2
                if let desc = formats.first {
                    let subType = CMFormatDescriptionGetMediaSubType(desc)
                    if subType == kAudioFormatEnhancedAC3 { aCodec = .eac3Atmos }
                    else if subType == kAudioFormatAC3 { aCodec = .ac3 }
                    else if subType == kAudioFormatAppleLossless { aCodec = .alac }
                    else if subType == kAudioFormatFLAC { aCodec = .flac }
                    else if subType == kAudioFormatMPEGLayer3 { aCodec = .mp3 }
                    if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                        sampleRate = Int(asbd.mSampleRate)
                        channels = Int(asbd.mChannelsPerFrame)
                    }
                }

                aTracks.append(MediaTrackInfo(
                    streamIndex: idx,
                    kind: .audio,
                    codecName: aCodec.rawValue,
                    codecTag: nil,
                    language: nil,
                    title: nil,
                    width: nil,
                    height: nil,
                    frameRate: nil,
                    bitDepth: nil,
                    sampleRate: sampleRate,
                    channels: channels,
                    bitrate: nil,
                    isDefault: aTracks.isEmpty,
                    isForced: false,
                    videoCodec: nil,
                    audioCodec: aCodec,
                    hdrFormat: nil,
                    colorPrimaries: nil,
                    colorTransfer: nil
                ))
            }
        }

        return MediaTechnicalMetadata(
            container: ContainerFormat.infer(fromExtension: ext),
            durationSeconds: duration.isFinite ? max(0, duration) : 0,
            fileSizeBytes: fileSizeBytes,
            overallBitrate: nil,
            videoTracks: vTracks,
            audioTracks: aTracks,
            subtitleTracks: [],
            chapters: [],
            detectedByBinarySignature: false
        )
    }

    private nonisolated static func fileSize(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return nil }
        return Int64(size)
    }
}
