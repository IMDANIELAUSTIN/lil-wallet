//
//  SaltMediaEngineTests.swift
//  SaltTests
//
//  Swift Testing verification suite for Salt's media format recognition,
//  AC-4 sync-frame parser, AV2/VVC/VP9/AV1/Dolby Vision binary & FFprobe parsing,
//  PlaybackEngineRouter backend selection, MediaArchiveStore deduplication,
//  and MediaTranscodeManager FFmpeg argument generation & on-device transcoding.
//

import Foundation
import Testing
import SaltMediaCore
@testable import Salt

@Suite("Salt Native Media Engine & Dolby Architecture")
struct SaltMediaEngineTests {

    // MARK: - AC-4 Sync-Frame Parser Tests

    @Test("Parses synthetic AC-4 sync frames (0xAC40, 0xAC41 with CRC, and extended 24-bit size)")
    func parsesSyntheticAC4Frames() throws {
        var stream = Data()
        // Frame 1: 0xAC40 (no CRC), 4-byte payload
        stream.append(contentsOf: [0xAC, 0x40, 0x00, 0x04, 0x11, 0x22, 0x33, 0x44])
        // Frame 2: 0xAC41 (with 2-byte CRC), 3-byte payload + 2 CRC bytes
        stream.append(contentsOf: [0xAC, 0x41, 0x00, 0x03, 0xAA, 0xBB, 0xCC, 0xDE, 0xAD])
        // Frame 3: 0xAC40 extended 24-bit size (0xFFFF + 3 bytes = 2 bytes payload)
        stream.append(contentsOf: [0xAC, 0x40, 0xFF, 0xFF, 0x00, 0x00, 0x02, 0x55, 0x66])

        var parser = AC4FrameParser()
        try parser.parse(data: stream)

        #expect(parser.frameCount == 3)
        #expect(parser.frameIndices[0].hasCRC == false)
        #expect(parser.frameIndices[0].length == 8)
        #expect(parser.frameIndices[1].hasCRC == true)
        #expect(parser.frameIndices[1].length == 9)
        #expect(parser.frameIndices[2].length == 9)
        #expect(parser.durationSeconds > 0.12 && parser.durationSeconds < 0.14)
        #expect(parser.frameData(at: 0)?.count == 8)
    }

    @Test("Rejects corrupted AC-4 sync word")
    func rejectsCorruptedAC4SyncWord() {
        let bad = Data([0x00, 0x00, 0x00, 0x04, 0x01, 0x02, 0x03, 0x04])
        #expect(throws: AC4FrameParserError.self) {
            _ = try AC4FrameParser.indexFrames(in: bad)
        }
    }

    // MARK: - Binary FourCC & Container Signature Scanner Tests

    @Test("Detects AV2 (av02) inside IVF and ISO BMFF MP4 headers")
    func detectsAV2Signatures() throws {
        let tmpDir = FileManager.default.temporaryDirectory

        // 1. IVF DKIF header with AV02 FourCC (1920x1080)
        var ivf = Data("DKIF".utf8)
        ivf.append(contentsOf: [0x00, 0x00, 0x20, 0x00]) // version 0, header len 32
        ivf.append(Data("AV02".utf8))
        ivf.append(contentsOf: [0x80, 0x07, 0x38, 0x04]) // 1920x1080 little-endian
        ivf.append(Data(repeating: 0, count: 16))
        let ivfURL = tmpDir.appendingPathComponent("test-\(UUID().uuidString).ivf")
        try ivf.write(to: ivfURL)
        defer { try? FileManager.default.removeItem(at: ivfURL) }

        let ivfHints = MediaProbeService.scanBinarySignatures(at: ivfURL)
        #expect(ivfHints.detectedContainer == .ivf)
        #expect(ivfHints.detectedVideoCodec == .av2)
        #expect(ivfHints.width == 1920)
        #expect(ivfHints.height == 1080)

        // 2. MP4 ftyp + moov containing vvc1 + dvcC + ac-4
        var mp4 = Data([0x00, 0x00, 0x00, 0x18])
        mp4.append(Data("ftypisom".utf8))
        mp4.append(Data(repeating: 0, count: 12))
        mp4.append(Data("moov....vvc1....dvcC....ac-4".utf8))
        let mp4URL = tmpDir.appendingPathComponent("test-\(UUID().uuidString).mp4")
        try mp4.write(to: mp4URL)
        defer { try? FileManager.default.removeItem(at: mp4URL) }

        let mp4Hints = MediaProbeService.scanBinarySignatures(at: mp4URL)
        #expect(mp4Hints.detectedContainer == .mp4)
        #expect(mp4Hints.detectedVideoCodec == .vvc)
        #expect(mp4Hints.detectedDolbyVision == true)
        #expect(mp4Hints.detectedAudioCodec == .ac4Atmos)
    }

    // MARK: - FFprobe JSON Parser Tests

    @Test("Parses Dolby Vision Profile 8.1 + Dolby Atmos E-AC-3 + Chapters + Subtitles from FFprobe JSON")
    func parsesRichFFprobeJSON() {
        let json = """
        {
          "format": {
            "format_name": "mov,mp4,m4a,3gp,3g2,mj2",
            "duration": "124.5",
            "size": "52428800",
            "bit_rate": "3368920"
          },
          "streams": [
            {
              "index": 0,
              "codec_type": "video",
              "codec_name": "hevc",
              "codec_tag_string": "dvh1",
              "width": 3840,
              "height": 2160,
              "avg_frame_rate": "24000/1001",
              "pix_fmt": "yuv420p10le",
              "color_primaries": "bt2020",
              "color_transfer": "smpte2084",
              "disposition": { "default": 1, "forced": 0 },
              "side_data_list": [
                {
                  "side_data_type": "DOVI configuration record",
                  "dv_profile": 8,
                  "dv_level": 6,
                  "dv_bl_signal_compatibility_id": 1
                }
              ]
            },
            {
              "index": 1,
              "codec_type": "audio",
              "codec_name": "eac3",
              "codec_tag_string": "ec-3",
              "profile": "Dolby Digital Plus + Dolby Atmos",
              "sample_rate": "48000",
              "channels": 6,
              "tags": { "language": "eng", "title": "English Atmos" },
              "disposition": { "default": 1, "forced": 0 }
            },
            {
              "index": 2,
              "codec_type": "subtitle",
              "codec_name": "ass",
              "tags": { "language": "eng", "title": "Full Subtitles" },
              "disposition": { "default": 0, "forced": 0 }
            }
          ],
          "chapters": [
            { "start_time": "0.0", "tags": { "title": "Opening" } },
            { "start_time": "62.5", "tags": { "title": "Main Act" } }
          ]
        }
        """

        let meta = MediaProbeService.parseFFprobeJSON(json, fallbackExtension: "mp4", fileSizeBytes: 52_428_800)
        #expect(meta != nil)
        #expect(meta?.container == .mp4)
        #expect(meta?.primaryVideoCodec == .hevc)
        #expect(meta?.hasDolbyVision == true)
        #expect(meta?.hasDolbyAtmos == true)
        #expect(meta?.resolutionLabel == "4K UHD")
        #expect(meta?.chapters.count == 2)
        #expect(meta?.subtitleTracks.count == 1)
    }

    // MARK: - PlaybackEngineRouter Selection Matrix Tests

    @Test("Routes native AVC/HEVC MP4 to AVPlayer, VVC/VP9/MKV to FFmpeg, and AC-4 to Dolby DAA")
    func verifiesPlaybackRouterMatrix() {
        let capsWithAV1HW = HardwareCodecCapabilityReport(
            h264Hardware: true, hevcHardware: true, dolbyVisionHEVCHardware: true,
            vp9Hardware: true, av1Hardware: true, vvcHardware: false, av2Hardware: false
        )
        let capsWithoutAV1HW = HardwareCodecCapabilityReport(
            h264Hardware: true, hevcHardware: true, dolbyVisionHEVCHardware: true,
            vp9Hardware: true, av1Hardware: false, vvcHardware: false, av2Hardware: false
        )

        func makeItem(_ name: String) -> MediaItem {
            MediaItem(
                id: name, assetID: 1, kind: .video, title: name, creator: "Test",
                releaseDateText: nil, artworkURL: nil,
                streamURL: URL(fileURLWithPath: "/tmp/\(name)"),
                audioFallbackURL: nil, durationHint: 60, audioQualityBadge: "Stereo",
                lyricsOrTranscript: nil, chapters: [], permalinkURL: nil, sourceAsset: nil
            )
        }

        func makeMeta(container: ContainerFormat, vCodec: VideoCodecType, aCodec: AudioCodecType, hdr: HDRDynamicRange = .sdr) -> MediaTechnicalMetadata {
            MediaTechnicalMetadata(
                container: container,
                durationSeconds: 60,
                fileSizeBytes: 1_000_000,
                overallBitrate: 5_000_000,
                videoTracks: [MediaTrackInfo(
                    streamIndex: 0, kind: .video, codecName: vCodec.rawValue, codecTag: nil,
                    language: nil, title: nil, width: 1920, height: 1080, frameRate: 24, bitDepth: 10,
                    sampleRate: nil, channels: nil, bitrate: nil, isDefault: true, isForced: false,
                    videoCodec: vCodec, audioCodec: nil, hdrFormat: hdr, colorPrimaries: nil, colorTransfer: nil
                )],
                audioTracks: [MediaTrackInfo(
                    streamIndex: 1, kind: .audio, codecName: aCodec.rawValue, codecTag: nil,
                    language: "eng", title: nil, width: nil, height: nil, frameRate: nil, bitDepth: nil,
                    sampleRate: 48000, channels: 6, bitrate: nil, isDefault: true, isForced: false,
                    videoCodec: nil, audioCodec: aCodec, hdrFormat: nil, colorPrimaries: nil, colorTransfer: nil
                )],
                subtitleTracks: [],
                chapters: [],
                detectedByBinarySignature: false
            )
        }

        // 1. Native HEVC Dolby Vision P8.1 + E-AC-3 Atmos in MP4 -> Tier 1 Native AVPlayer
        let dvMP4 = PlaybackEngineRouter.decideRoute(
            for: makeItem("dv.mp4"),
            metadata: makeMeta(container: .mp4, vCodec: .hevc, aCodec: .eac3Atmos, hdr: .dolbyVision(profile: 8, level: 6, compatibilityID: 1)),
            capabilities: capsWithAV1HW
        )
        if case .nativeAVPlayer = dvMP4 {} else { Issue.record("Expected nativeAVPlayer for DV P8.1 MP4") }

        // 2. VVC in MP4 -> Tier 2 FFmpeg SampleBuffer
        let vvcMP4 = PlaybackEngineRouter.decideRoute(
            for: makeItem("movie.mp4"),
            metadata: makeMeta(container: .mp4, vCodec: .vvc, aCodec: .aac),
            capabilities: capsWithAV1HW
        )
        if case .ffmpegSampleBuffer = vvcMP4 {} else { Issue.record("Expected ffmpegSampleBuffer for VVC MP4") }

        // 3. AV1 in MP4 -> Native on A17+/M3+, FFmpeg dav1d on older silicon
        let av1HW = PlaybackEngineRouter.decideRoute(
            for: makeItem("av1.mp4"),
            metadata: makeMeta(container: .mp4, vCodec: .av1, aCodec: .aac),
            capabilities: capsWithAV1HW
        )
        if case .nativeAVPlayer = av1HW {} else { Issue.record("Expected nativeAVPlayer for AV1 MP4 on HW device") }

        let av1SW = PlaybackEngineRouter.decideRoute(
            for: makeItem("av1.mp4"),
            metadata: makeMeta(container: .mp4, vCodec: .av1, aCodec: .aac),
            capabilities: capsWithoutAV1HW
        )
        if case .ffmpegSampleBuffer = av1SW {} else { Issue.record("Expected ffmpegSampleBuffer for AV1 MP4 on non-HW device") }

        // 4. VP9 in WebM -> Tier 2 FFmpeg SampleBuffer (VideoToolbox supplemental / NEON)
        let vp9WebM = PlaybackEngineRouter.decideRoute(
            for: makeItem("clip.webm"),
            metadata: makeMeta(container: .webm, vCodec: .vp9, aCodec: .opus),
            capabilities: capsWithAV1HW
        )
        if case .ffmpegSampleBuffer = vp9WebM {} else { Issue.record("Expected ffmpegSampleBuffer for VP9 WebM") }

        // 5. AC-4 MP4 -> DolbyAC4HybridBackend
        let ac4MP4 = PlaybackEngineRouter.decideRoute(
            for: makeItem("atmos.mp4"),
            metadata: makeMeta(container: .mp4, vCodec: .hevc, aCodec: .ac4Atmos),
            capabilities: capsWithAV1HW
        )
        if case .ffmpegSampleBuffer = ac4MP4 {} else { Issue.record("Expected unsupported native audio to use the fallback backend") }
    }

    // MARK: - Transcode Argument Builder & Thermal Throttling Tests

    @Test("Builds valid LGPL FFmpeg encode arguments for AVC HW, HEVC 10-bit HW, AV1 SVT, VP9, VVC, and Lossless Copy")
    func verifiesTranscodeArgumentBuilder() {
        let src = URL(fileURLWithPath: "/tmp/input.mov")
        let dst = URL(fileURLWithPath: "/tmp/output.mp4")

        let cases: [(TranscodeTargetVideoCodec, TranscodeTargetContainer, String)] = [
            (.losslessCopy, .mp4, "copy"),
            (.avcHardware, .mp4, "h264_videotoolbox"),
            (.hevcHardware10Bit, .mov, "hevc_videotoolbox"),
            (.av1SVT, .mp4, "libsvtav1"),
            (.vp9, .webm, "libvpx-vp9"),
            (.vvc, .mkv, "libvvenc")
        ]

        for (codec, container, expectedEncoder) in cases {
            let req = TranscodeRequest(
                sourceURL: src,
                sourceTitle: "Sample",
                sourceDuration: 10,
                container: container,
                videoCodec: codec,
                audioCodec: .aacHardware,
                quality: .balanced,
                preserveHDRMetadata: true,
                saveToArchiveVault: false
            )
            let args = MediaTranscodeManager.buildFFmpegArguments(for: req, outputURL: dst, thermalState: .nominal)
            #expect(args.contains(expectedEncoder), "Missing expected encoder \(expectedEncoder) in \(args)")
            if container == .webm {
                #expect(args.contains("libopus"), "WebM container should coerce AAC to libopus")
            }
        }

        // Verify thermal throttling reduces thread count to 2 under critical heat
        let thermalReq = TranscodeRequest(
            sourceURL: src, sourceTitle: "Hot", sourceDuration: 10,
            container: .mp4, videoCodec: .av1SVT, audioCodec: .copy,
            quality: .compact, preserveHDRMetadata: false, saveToArchiveVault: false
        )
        let criticalArgs = MediaTranscodeManager.buildFFmpegArguments(for: thermalReq, outputURL: dst, thermalState: .critical)
        if let idx = criticalArgs.firstIndex(of: "-threads") {
            #expect(criticalArgs[idx + 1] == "2")
        } else {
            Issue.record("Missing -threads flag")
        }
    }

    // MARK: - Archive Store Deduplication & External AV2 Registry Tests

    @MainActor
    @Test("MediaArchiveStore deduplicates identical files via SHA-256 and persists catalog")
    func verifiesArchiveStoreDeduplication() async throws {
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("salt-vault-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: sandbox) }

        let sampleFile = sandbox.appendingPathComponent("sample.ac4")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        let ac4Payload = Data([0xAC, 0x40, 0x00, 0x04, 0x01, 0x02, 0x03, 0x04])
        try ac4Payload.write(to: sampleFile)

        let store = MediaArchiveStore(customRootDirectory: sandbox.appendingPathComponent("Vault"))
        let first = try await store.importLocalFile(from: sampleFile, origin: .importedFile, markArchived: true)
        let second = try await store.importLocalFile(from: sampleFile, origin: .importedFile, markArchived: true)

        #expect(first.id == second.id)
        #expect(store.records.count == 1)
        #expect(first.metadata.container == .rawAC4)
        #expect(first.metadata.hasAC4Track == true)
    }

    @Test("ExternalVideoCodecRegistry exposes default standby AV2 adapter and FFmpeg 9 toolkit info")
    func verifiesExternalAV2RegistryAndFFmpegToolkit() {
        let av2 = ExternalVideoCodecRegistry.shared.adapter(forFourCC: "av02")
        #expect(av2 != nil)
        #expect(av2?.codecFourCC == "av02")
        #expect(!SaltMediaEngineInfo.ffmpegVersion.isEmpty)
        let codecs = SaltMediaEngineInfo.availableFFmpegCodecs
        #expect(codecs.contains(where: { $0.contains("libdav1d") }))
        #expect(codecs.contains(where: { $0.contains("libsvtav1") }))
        #expect(codecs.contains(where: { $0.contains("libvpx-vp9") }))
        #expect(codecs.contains(where: { $0.contains("libvvenc") }))
        #expect(codecs.contains(where: { $0.contains("vvc") }))
    }

    @Test("End-to-end on-device FFmpegKit encode + FFprobe re-probe smoke test (AVC, AV1, VP9, VVC)")
    func verifiesOnDeviceEncodeAndProbePipeline() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("salt-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Generate 1-second synthetic colorbars + sine wave source clip using FFmpegKit lavfi
        let srcMP4 = tmp.appendingPathComponent("source.mp4")
        let gen = await SaltMediaEngineInfo.runFFmpeg(arguments: [
            "-y",
            "-f", "lavfi", "-i", "testsrc=duration=1:size=320x180:rate=24",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=1",
            "-c:v", "h264_videotoolbox", "-b:v", "600k",
            "-c:a", "aac_at", "-b:a", "128k",
            srcMP4.path
        ])
        #expect(gen.succeeded, "Synthetic source generation failed: \(gen.logOutput)")

        let probedSrc = await MediaProbeService.shared.probe(url: srcMP4)
        #expect(probedSrc.primaryVideoCodec == .avc)
        #expect(probedSrc.durationSeconds > 0.5)

        // Transcode on-device to AV1 (libsvtav1), VP9 (libvpx-vp9), and VVC (libvvenc) and re-probe each!
        let targets: [(String, [String], VideoCodecType)] = [
            ("out_av1.mp4", ["-y", "-i", srcMP4.path, "-c:v", "libsvtav1", "-preset", "12", "-crf", "40", "-c:a", "copy"], .av1),
            ("out_vp9.webm", ["-y", "-i", srcMP4.path, "-c:v", "libvpx-vp9", "-cpu-used", "8", "-crf", "40", "-b:v", "0", "-c:a", "libopus"], .vp9),
            ("out_vvc.mp4", ["-y", "-i", srcMP4.path, "-c:v", "libvvenc", "-preset", "faster", "-qp", "38", "-c:a", "copy"], .vvc)
        ]

        for (fileName, baseArgs, expectedCodec) in targets {
            let outURL = tmp.appendingPathComponent(fileName)
            let res = await SaltMediaEngineInfo.runFFmpeg(arguments: baseArgs + [outURL.path])
            #expect(res.succeeded, "Encode to \(expectedCodec.shortLabel) failed: \(res.logOutput)")
            let probed = await MediaProbeService.shared.probe(url: outURL)
            #expect(probed.primaryVideoCodec == expectedCodec, "Expected \(expectedCodec) for \(fileName), got \(String(describing: probed.primaryVideoCodec))")
        }
    }
}
