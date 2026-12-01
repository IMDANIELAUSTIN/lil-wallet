//
//  FFmpegSampleBufferBackend.swift
//  Salt
//
//  Tier 2 Real-Time FFmpeg + VideoToolbox + AVSampleBufferDisplayLayer +
//  AVSampleBufferAudioRenderer + AVSampleBufferRenderSynchronizer engine,
//  plus DolbyAC4HybridBackend combining video playback with DolbyAC4AudioEngine.
//

import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import SaltMediaCore

// MARK: - Tier 2: Real-Time FFmpeg + VideoToolbox SampleBuffer Backend

private struct SampleBufferRendererBox: @unchecked Sendable {
    let video: AVSampleBufferVideoRenderer
    let audio: AVSampleBufferAudioRenderer
}

@MainActor
final class FFmpegSampleBufferBackend: MediaPlaybackBackend {
    var engineKind: DecodeEngineKind {
        isUsingHardwareVideo ? .ffmpegVideoToolboxHW : .ffmpegSoftwareNEON
    }

    let displayLayer: AVSampleBufferDisplayLayer = {
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.preventsDisplaySleepDuringVideoPlayback = true
        return layer
    }()

    var videoSurface: ActiveVideoOutputSurface {
        .sampleBufferLayer(displayLayer)
    }

    var callbacks: PlaybackBackendCallbacks?

    private let audioRenderer = AVSampleBufferAudioRenderer()
    private let synchronizer = AVSampleBufferRenderSynchronizer()
    private let demuxQueue = DispatchQueue(label: "com.astndsgn.salt.ffmpeg.demux", qos: .userInitiated)
    private let dvProcessor = DolbyVisionMetadataProcessor()

    private nonisolated(unsafe) var demuxer: SaltFFmpegDemuxDecoder?
    private nonisolated(unsafe) var isStopped: Bool = true
    private nonisolated(unsafe) var isPausedState: Bool = true
    private nonisolated(unsafe) var externalVideoSession: (any ExternalVideoDecoderSession)?

    private var timeObserver: Any?
    private var currentRate: Float = 1.0
    private var currentMetadata: MediaTechnicalMetadata?
    private var isUsingHardwareVideo: Bool = false
    private var audioTracks: [MediaTrackInfo] = []
    private var subtitleTracks: [MediaTrackInfo] = []
    private var activeAudioStreamIndex: Int = -1
    private var activeSubtitleStreamIndex: Int = -1
    private var subtitleClearTask: Task<Void, Never>?
    private var hasAudioRendererAttached: Bool = false
    private var ac4FrameConsumer: (@Sendable (Data) -> Void)?

    init(ac4FrameConsumer: (@Sendable (Data) -> Void)? = nil) {
        self.ac4FrameConsumer = ac4FrameConsumer
        synchronizer.addRenderer(displayLayer.sampleBufferRenderer)
        if ac4FrameConsumer == nil {
            synchronizer.addRenderer(audioRenderer)
            hasAudioRendererAttached = true
        }
        setupTimeObserver()
    }

    private func setupTimeObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = synchronizer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            let secs = CMTimeGetSeconds(cmTime)
            guard secs.isFinite else { return }
            Task { @MainActor [weak self] in
                self?.callbacks?.onTimeChanged(max(0, secs))
            }
        }
    }

    func load(item: MediaItem, metadata: MediaTechnicalMetadata?, rate: Float, volume: Float) async {
        stop()
        currentRate = rate
        currentMetadata = metadata
        audioRenderer.volume = min(max(volume, 0), 1)
        callbacks?.onPlayingStateChanged(false, true)

        let urlString = item.streamURL.isFileURL ? item.streamURL.path : item.streamURL.absoluteString
        let enableEAC3Passthrough = (ac4FrameConsumer == nil)

        let openResult: Result<SaltFFmpegMediaSummary, Error> = await withCheckedContinuation { cont in
            demuxQueue.async { [weak self] in
                guard let self else { return }
                let dec = SaltFFmpegDemuxDecoder()
                do {
                    try dec.open(
                        withURLString: urlString,
                        preferHardwareDecode: true,
                        enableEAC3Passthrough: enableEAC3Passthrough
                    )
                    if let summary = dec.summary {
                        self.demuxer = dec
                        self.isStopped = false
                        self.isPausedState = false
                        cont.resume(returning: .success(summary))
                    } else {
                        cont.resume(returning: .failure(NSError(
                            domain: "com.astndsgn.salt.ffmpeg",
                            code: -1,
                            userInfo: [NSLocalizedDescriptionKey: "FFmpeg failed to open media."]
                        )))
                    }
                } catch {
                    cont.resume(returning: .failure(error))
                }
            }
        }

        switch openResult {
        case .failure(let err):
            callbacks?.onPlayingStateChanged(false, false)
            callbacks?.onError(err.localizedDescription, false)
            return

        case .success(let summary):
            isUsingHardwareVideo = summary.isUsingHardwareVideoDecode
            activeAudioStreamIndex = summary.activeAudioStreamIndex
            activeSubtitleStreamIndex = summary.activeSubtitleStreamIndex

            // Handle AV2 external adapter path (Option A default standby / Option B AVM)
            if summary.requiresExternalVideoDecoder {
                let adapter = ExternalVideoCodecRegistry.shared.adapter(forFourCC: "av02")
                if let adapter, adapter.isDecoderAvailable,
                   let vTrack = summary.tracks.first(where: { $0.kind == .video }) {
                    do {
                        self.externalVideoSession = try adapter.makeDecoderSession(
                            width: vTrack.width,
                            height: vTrack.height,
                            extradata: vTrack.extradata
                        )
                    } catch {
                        callbacks?.onPlayingStateChanged(false, false)
                        callbacks?.onError(error.localizedDescription, false)
                        return
                    }
                } else {
                    callbacks?.onPlayingStateChanged(false, false)
                    callbacks?.onError(
                        "AV2 bitstream recognized and archived. Pluggable AV2 adapter is in standby mode — run Scripts/build-avm-ios.sh --enable to activate experimental software AV2 decoding.",
                        false
                    )
                    return
                }
            }

            let convertedTracks = Self.convertTracks(summary.tracks)
            audioTracks = convertedTracks.filter { $0.kind == .audio }
            subtitleTracks = convertedTracks.filter { $0.kind == .subtitle }

            if summary.durationSeconds > 0 {
                callbacks?.onDurationChanged(summary.durationSeconds)
            }
            callbacks?.onTracksUpdated(audioTracks, subtitleTracks, activeAudioStreamIndex, activeSubtitleStreamIndex)

            let primaryVideo = convertedTracks.first(where: { $0.kind == .video })
            let primaryAudio = convertedTracks.first(where: { $0.kind == .audio })
            let telemetry = PlaybackTelemetry(
                activeBackendName: summary.isUsingHardwareVideoDecode ? "FFmpeg + VideoToolbox" : "FFmpeg ARM64 NEON",
                decodeEngine: summary.requiresExternalVideoDecoder ? .externalAVM : (summary.isUsingHardwareVideoDecode ? .ffmpegVideoToolboxHW : .ffmpegSoftwareNEON),
                videoDecoderLabel: summary.activeVideoDecoderName,
                isHardwareVideoDecode: summary.isUsingHardwareVideoDecode,
                currentFPS: primaryVideo?.frameRate ?? 0,
                droppedFrames: 0,
                videoBitrateKbps: Double(summary.bitrate) / 1000.0,
                audioDecoderLabel: primaryAudio?.audioCodec?.displayLabel ?? primaryAudio?.codecName.uppercased() ?? "PCM",
                audioSampleRateHz: primaryAudio?.sampleRate ?? 48000,
                audioChannels: primaryAudio?.channels ?? 2,
                hdrActiveLabel: primaryVideo?.hdrFormat?.badgeLabel ?? metadata?.hdrDynamicRange.badgeLabel ?? "SDR",
                dolbyVisionRPUActive: primaryVideo?.hdrFormat?.isDolbyVision ?? false,
                dolbyAtmosActive: primaryAudio?.audioCodec?.isDolbyAtmos ?? false
            )
            callbacks?.onTelemetryUpdated(telemetry)

            synchronizer.setRate(rate, time: .zero)
            callbacks?.onPlayingStateChanged(true, false)
            startDecodePump(hdrRange: primaryVideo?.hdrFormat ?? metadata?.hdrDynamicRange ?? .sdr)
        }
    }

    private func startDecodePump(hdrRange: HDRDynamicRange) {
        let renderers = SampleBufferRendererBox(
            video: displayLayer.sampleBufferRenderer,
            audio: audioRenderer
        )
        let hasAudio = hasAudioRendererAttached
        let ac4Callback = ac4FrameConsumer
        let dvProc = dvProcessor

        demuxQueue.async { [weak self] in
            guard let self else { return }
            while !self.isStopped {
                if self.isPausedState {
                    Thread.sleep(forTimeInterval: 0.015)
                    continue
                }

                // Pace packet decoding to match display/audio backpressure (~1.5s ahead max)
                if !renderers.video.isReadyForMoreMediaData && (!hasAudio || !renderers.audio.isReadyForMoreMediaData) {
                    Thread.sleep(forTimeInterval: 0.008)
                    continue
                }

                guard let dec = self.demuxer else { break }
                var readErr: NSError?
                let output = dec.readNextOutputWithError(&readErr)

                switch output.kind {
                case .videoFrame:
                    if let pb = output.pixelBuffer {
                        dvProc.enrichPixelBuffer(pb, hdrRange: hdrRange)
                        if let sampleBuffer = Self.makeVideoSampleBuffer(
                            pixelBuffer: pb,
                            ptsSeconds: output.ptsSeconds,
                            durationSeconds: output.durationSeconds
                        ) {
                            renderers.video.enqueue(sampleBuffer)
                        }
                    }

                case .externalVideoPacket:
                    if let pkt = output.externalPacketData,
                       let buffers = try? self.externalVideoSession?.decodePacket(pkt, ptsSeconds: output.ptsSeconds) {
                        for pb in buffers {
                            dvProc.enrichPixelBuffer(pb, hdrRange: hdrRange)
                            if let sb = Self.makeVideoSampleBuffer(
                                pixelBuffer: pb,
                                ptsSeconds: output.ptsSeconds,
                                durationSeconds: output.durationSeconds
                            ) {
                                renderers.video.enqueue(sb)
                            }
                        }
                    }

                case .audioPCM:
                    if hasAudio, let data = output.audioData, output.audioFrameCount > 0 {
                        if let sb = Self.makePCMAudioSampleBuffer(
                            data: data,
                            sampleRate: Double(output.audioSampleRate),
                            channels: Int(output.audioChannelCount),
                            frameCount: Int(output.audioFrameCount),
                            ptsSeconds: output.ptsSeconds
                        ) {
                            renderers.audio.enqueue(sb)
                        }
                    }

                case .audioCompressedEAC3:
                    if hasAudio, let data = output.audioData {
                        if let sb = Self.makeCompressedAudioSampleBuffer(
                            data: data,
                            formatID: kAudioFormatEnhancedAC3,
                            sampleRate: Double(output.audioSampleRate),
                            channels: Int(output.audioChannelCount),
                            ptsSeconds: output.ptsSeconds,
                            durationSeconds: output.durationSeconds
                        ) {
                            renderers.audio.enqueue(sb)
                        }
                    }

                case .audioCompressedAC4:
                    if let data = output.audioData {
                        ac4Callback?(data)
                    }

                case .subtitleCue:
                    let text = output.subtitleText
                    let dur = max(1.0, output.durationSeconds)
                    Task { @MainActor [weak self] in
                        self?.presentSubtitleCue(text, duration: dur)
                    }

                case .EOF:
                    Task { @MainActor [weak self] in
                        self?.callbacks?.onEnded()
                    }
                    return

                case .none:
                    break
                @unknown default:
                    break
                }
            }
        }
    }

    private func presentSubtitleCue(_ text: String?, duration: TimeInterval) {
        subtitleClearTask?.cancel()
        callbacks?.onSubtitleChanged(text)
        guard text != nil else { return }
        subtitleClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.callbacks?.onSubtitleChanged(nil)
        }
    }

    func play(atRate rate: Float) {
        currentRate = rate
        isPausedState = false
        synchronizer.rate = rate
        callbacks?.onPlayingStateChanged(true, false)
    }

    func pause() {
        isPausedState = true
        synchronizer.rate = 0
        callbacks?.onPlayingStateChanged(false, false)
    }

    func seek(to seconds: TimeInterval) {
        let clamped = max(0, seconds)
        let targetTime = CMTime(seconds: clamped, preferredTimescale: 600)
        let wasPlaying = !isPausedState

        isPausedState = true
        synchronizer.rate = 0
        displayLayer.sampleBufferRenderer.flush()
        if hasAudioRendererAttached {
            audioRenderer.flush()
        }
        callbacks?.onSubtitleChanged(nil)

        demuxQueue.async { [weak self] in
            guard let self, let dec = self.demuxer else { return }
            try? dec.seek(toSeconds: clamped)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.synchronizer.setRate(wasPlaying ? self.currentRate : 0, time: targetTime)
                self.isPausedState = !wasPlaying
            }
        }
    }

    func setRate(_ rate: Float) {
        currentRate = rate
        if !isPausedState {
            synchronizer.rate = rate
        }
    }

    func setVolume(_ volume: Float) {
        audioRenderer.volume = min(max(volume, 0), 1)
    }

    func selectAudioTrack(streamIndex: Int) {
        activeAudioStreamIndex = streamIndex
        let currentPos = CMTimeGetSeconds(synchronizer.currentTime())
        demuxQueue.async { [weak self] in
            guard let self, let dec = self.demuxer else { return }
            try? dec.selectAudioStreamIndex(streamIndex)
            if currentPos.isFinite {
                try? dec.seek(toSeconds: max(0, currentPos))
            }
        }
        if hasAudioRendererAttached {
            audioRenderer.flush()
        }
        callbacks?.onTracksUpdated(audioTracks, subtitleTracks, activeAudioStreamIndex, activeSubtitleStreamIndex)
    }

    func selectSubtitleTrack(streamIndex: Int?) {
        let target = streamIndex ?? -1
        activeSubtitleStreamIndex = target
        callbacks?.onSubtitleChanged(nil)
        demuxQueue.async { [weak self] in
            guard let self, let dec = self.demuxer else { return }
            try? dec.selectSubtitleStreamIndex(target)
        }
        callbacks?.onTracksUpdated(audioTracks, subtitleTracks, activeAudioStreamIndex, activeSubtitleStreamIndex)
    }

    func stop() {
        isStopped = true
        isPausedState = true
        subtitleClearTask?.cancel()
        synchronizer.rate = 0
        displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true)
        if hasAudioRendererAttached {
            audioRenderer.flush()
        }
        demuxQueue.sync {
            externalVideoSession?.close()
            externalVideoSession = nil
            demuxer?.close()
            demuxer = nil
        }
    }

    // MARK: - CMSampleBuffer Builders

    private nonisolated static func makeVideoSampleBuffer(
        pixelBuffer: CVPixelBuffer,
        ptsSeconds: Double,
        durationSeconds: Double
    ) -> CMSampleBuffer? {
        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        ) == noErr, let formatDesc else {
            return nil
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(seconds: max(1.0 / 120.0, durationSeconds), preferredTimescale: 90_000),
            presentationTimeStamp: CMTime(seconds: max(0, ptsSeconds), preferredTimescale: 90_000),
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr else {
            return nil
        }
        return sampleBuffer
    }

    private nonisolated static func makePCMAudioSampleBuffer(
        data: Data,
        sampleRate: Double,
        channels: Int,
        frameCount: Int,
        ptsSeconds: Double
    ) -> CMSampleBuffer? {
        let bytesPerFrame = UInt32(channels * MemoryLayout<Float>.size)
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )

        var formatDesc: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        ) == noErr, let formatDesc else {
            return nil
        }

        var blockBuffer: CMBlockBuffer?
        let status = data.withUnsafeBytes { rawBuf -> OSStatus in
            var bb: CMBlockBuffer?
            let createStatus = CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: rawBuf.count,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: rawBuf.count,
                flags: 0,
                blockBufferOut: &bb
            )
            guard createStatus == kCMBlockBufferNoErr, let bb else { return createStatus }
            let replaceStatus = CMBlockBufferReplaceDataBytes(
                with: rawBuf.baseAddress!,
                blockBuffer: bb,
                offsetIntoDestination: 0,
                dataLength: rawBuf.count
            )
            blockBuffer = bb
            return replaceStatus
        }

        guard status == kCMBlockBufferNoErr, let blockBuffer else { return nil }

        var sampleBuffer: CMSampleBuffer?
        let pts = CMTime(seconds: max(0, ptsSeconds), preferredTimescale: CMTimeScale(sampleRate))
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: frameCount,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        ) == noErr else {
            return nil
        }
        return sampleBuffer
    }

    private nonisolated static func makeCompressedAudioSampleBuffer(
        data: Data,
        formatID: AudioFormatID,
        sampleRate: Double,
        channels: Int,
        ptsSeconds: Double,
        durationSeconds: Double
    ) -> CMSampleBuffer? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: formatID,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 1536,
            mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 0,
            mReserved: 0
        )

        var formatDesc: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        ) == noErr, let formatDesc else {
            return nil
        }

        var blockBuffer: CMBlockBuffer?
        let status = data.withUnsafeBytes { rawBuf -> OSStatus in
            var bb: CMBlockBuffer?
            let s1 = CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: rawBuf.count,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: rawBuf.count,
                flags: 0,
                blockBufferOut: &bb
            )
            guard s1 == kCMBlockBufferNoErr, let bb else { return s1 }
            let s2 = CMBlockBufferReplaceDataBytes(
                with: rawBuf.baseAddress!,
                blockBuffer: bb,
                offsetIntoDestination: 0,
                dataLength: rawBuf.count
            )
            blockBuffer = bb
            return s2
        }
        guard status == kCMBlockBufferNoErr, let blockBuffer else { return nil }

        var packetDesc = AudioStreamPacketDescription(
            mStartOffset: 0,
            mVariableFramesInPacket: 0,
            mDataByteSize: UInt32(data.count)
        )
        var sampleBuffer: CMSampleBuffer?
        let pts = CMTime(seconds: max(0, ptsSeconds), preferredTimescale: CMTimeScale(max(48_000, Int(sampleRate))))
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: 1,
            presentationTimeStamp: pts,
            packetDescriptions: &packetDesc,
            sampleBufferOut: &sampleBuffer
        ) == noErr else {
            return nil
        }
        return sampleBuffer
    }

    private static func convertTracks(_ raw: [SaltFFmpegTrackSummary]) -> [MediaTrackInfo] {
        raw.map { t in
            let kind: MediaTrackKind = {
                switch t.kind {
                case .video: return .video
                case .audio: return .audio
                case .subtitle: return .subtitle
                default: return .other
                }
            }()
            let hdr: HDRDynamicRange? = {
                guard kind == .video else { return nil }
                if t.hasDolbyVision {
                    return .dolbyVision(
                        profile: t.dolbyVisionProfile,
                        level: t.dolbyVisionLevel,
                        compatibilityID: t.dolbyVisionCompatibilityID > 0 ? t.dolbyVisionCompatibilityID : nil
                    )
                }
                if t.isHDR10 { return .hdr10 }
                if t.isHLG { return .hlg }
                return .sdr
            }()

            return MediaTrackInfo(
                streamIndex: t.streamIndex,
                kind: kind,
                codecName: t.codecName,
                codecTag: t.codecTagString.isEmpty ? nil : t.codecTagString,
                language: t.language,
                title: t.title,
                width: t.width > 0 ? t.width : nil,
                height: t.height > 0 ? t.height : nil,
                frameRate: t.frameRate > 0 ? t.frameRate : nil,
                bitDepth: t.bitDepth > 0 ? t.bitDepth : nil,
                sampleRate: t.sampleRate > 0 ? t.sampleRate : nil,
                channels: t.channels > 0 ? t.channels : nil,
                bitrate: t.bitrate > 0 ? t.bitrate : nil,
                isDefault: t.isDefault,
                isForced: t.isForced,
                videoCodec: kind == .video ? VideoCodecType.parse(codecName: t.codecName, codecTag: t.codecTagString) : nil,
                audioCodec: kind == .audio ? AudioCodecType.parse(codecName: t.codecName, codecTag: t.codecTagString, isAtmosHint: t.isDolbyAtmosCandidate) : nil,
                hdrFormat: hdr,
                colorPrimaries: t.colorPrimaries,
                colorTransfer: t.colorTransfer
            )
        }
    }
}

// MARK: - Dolby AC-4 Hybrid Backend (DAAPlay + Video Sync)

@MainActor
final class DolbyAC4HybridBackend: MediaPlaybackBackend {
    let engineKind: DecodeEngineKind = .dolbyDAAHybrid
    var callbacks: PlaybackBackendCallbacks?

    let daaEngine: DolbyAC4AudioEngine
    private let useFFmpegVideo: Bool
    private var mutedAVPlayer: AVPlayer?
    private var ffmpegVideoBackend: FFmpegSampleBufferBackend?
    private var progressTimer: Timer?
    private var isStandaloneAudioOnly: Bool = false

    var videoSurface: ActiveVideoOutputSurface {
        if let ff = ffmpegVideoBackend {
            return ff.videoSurface
        }
        if let av = mutedAVPlayer {
            return .avPlayer(av)
        }
        return .none
    }

    init(daaEngine: DolbyAC4AudioEngine, useFFmpegVideo: Bool) {
        self.daaEngine = daaEngine
        self.useFFmpegVideo = useFFmpegVideo
    }

    func load(item: MediaItem, metadata: MediaTechnicalMetadata?, rate: Float, volume: Float) async {
        stop()

        let isRawAC4File = item.streamURL.pathExtension.lowercased() == "ac4"
        isStandaloneAudioOnly = isRawAC4File && item.ac4SidecarURL == nil

        daaEngine.onEnded = { [weak self] in
            self?.callbacks?.onEnded()
        }
        daaEngine.onRouteResyncNeeded = { [weak self] time in
            self?.realignVideo(to: time)
        }

        // Case 1: Standalone .ac4 file OR paired video + .ac4 sidecar (like DAAPlay ChannelCheck)
        if let ac4URL = item.ac4SidecarURL ?? (isRawAC4File ? item.streamURL : nil) {
            let opened = (try? daaEngine.openAC4File(url: ac4URL)) ?? false
            if !isStandaloneAudioOnly {
                setupMutedVideo(for: item)
            }
            if daaEngine.duration > 0 {
                callbacks?.onDurationChanged(daaEngine.duration)
            }
            if !opened {
                // SDK not yet dropped in: if video has an alternate native track, surface clear notice
                callbacks?.onPlayingStateChanged(false, false)
                callbacks?.onError(daaEngine.status.statusMessage, false)
                return
            }
            daaEngine.setVolume(volume)
            play(atRate: rate)
        } else {
            // Case 2: MP4/MKV containing embedded AC-4 track -> demux raw frames via SaltFFmpegDemuxDecoder!
            let opened = (try? daaEngine.openRawAC4Stream(durationSeconds: metadata?.durationSeconds ?? 0)) ?? false
            if !opened {
                callbacks?.onPlayingStateChanged(false, false)
                callbacks?.onError(daaEngine.status.statusMessage, false)
                return
            }
            let engineRef = daaEngine
            let ff = FFmpegSampleBufferBackend(ac4FrameConsumer: { rawAC4Data in
                Task { @MainActor in
                    engineRef.enqueueRawAC4Frame(rawAC4Data)
                }
            })
            ff.callbacks = callbacks
            self.ffmpegVideoBackend = ff
            await ff.load(item: item, metadata: metadata, rate: rate, volume: 0)
            daaEngine.setVolume(volume)
            _ = daaEngine.play()
        }

        let telemetry = PlaybackTelemetry(
            activeBackendName: "Dolby DAAPlay (AC-4 Binaural)",
            decodeEngine: .dolbyDAAHybrid,
            videoDecoderLabel: isStandaloneAudioOnly ? "Audio Only" : (useFFmpegVideo ? "FFmpeg + VideoToolbox" : "AVPlayer (Muted Sync)"),
            isHardwareVideoDecode: !isStandaloneAudioOnly,
            audioDecoderLabel: "Dolby AC-4 (DAA \(daaEngine.status.daaVersion))",
            audioSampleRateHz: 48000,
            audioChannels: 2,
            hdrActiveLabel: metadata?.hdrDynamicRange.badgeLabel ?? "SDR",
            dolbyVisionRPUActive: metadata?.hasDolbyVision ?? false,
            dolbyAtmosActive: true
        )
        callbacks?.onTelemetryUpdated(telemetry)
        startProgressTimer()
    }

    private func setupMutedVideo(for item: MediaItem) {
        let av = AVPlayer(url: item.streamURL)
        av.isMuted = true
        // Disable OS spatialization on companion AVPlayer per Dolby DAAPlay spec
        av.currentItem?.allowedAudioSpatializationFormats = AVAudioSpatializationFormats(rawValue: 0)
        mutedAVPlayer = av
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.callbacks?.onTimeChanged(self.daaEngine.currentTime)
            }
        }
    }

    func play(atRate rate: Float) {
        let latency = daaEngine.outputPresentationLatency
        let isStart = daaEngine.play()
        callbacks?.onPlayingStateChanged(true, false)

        if let av = mutedAVPlayer {
            if isStart {
                av.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + latency) {
                        av.play()
                    }
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + latency) {
                    av.play()
                }
            }
        } else {
            ffmpegVideoBackend?.play(atRate: rate)
        }
    }

    func pause() {
        let latency = daaEngine.outputPresentationLatency
        daaEngine.pause()
        callbacks?.onPlayingStateChanged(false, false)
        if let av = mutedAVPlayer {
            DispatchQueue.main.asyncAfter(deadline: .now() + latency) {
                av.pause()
            }
        } else {
            ffmpegVideoBackend?.pause()
        }
    }

    func seek(to seconds: TimeInterval) {
        let wasPlaying = daaEngine.isPlaying
        let snapped = daaEngine.seek(to: seconds)
        daaEngine.pause()
        mutedAVPlayer?.pause()

        if let av = mutedAVPlayer {
            let cm = CMTime(seconds: snapped, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
            av.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor [weak self] in
                    if wasPlaying {
                        self?.play(atRate: 1.0)
                    }
                }
            }
        } else {
            ffmpegVideoBackend?.seek(to: snapped)
            if wasPlaying {
                _ = daaEngine.play()
            }
        }
    }

    private func realignVideo(to time: TimeInterval) {
        let latency = daaEngine.outputPresentationLatency
        DispatchQueue.main.asyncAfter(deadline: .now() + latency) { [weak self] in
            guard let self else { return }
            self.mutedAVPlayer?.pause()
            let cm = CMTime(seconds: time, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
            self.mutedAVPlayer?.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func setRate(_ rate: Float) {
        // DAA AC-4 binaural playback locks to 1.0x reference clock
        ffmpegVideoBackend?.setRate(1.0)
    }

    func setVolume(_ volume: Float) {
        daaEngine.setVolume(volume)
    }

    func selectAudioTrack(streamIndex: Int) {
        ffmpegVideoBackend?.selectAudioTrack(streamIndex: streamIndex)
    }

    func selectSubtitleTrack(streamIndex: Int?) {
        ffmpegVideoBackend?.selectSubtitleTrack(streamIndex: streamIndex)
    }

    func stop() {
        progressTimer?.invalidate()
        progressTimer = nil
        daaEngine.stopAndReset()
        mutedAVPlayer?.pause()
        mutedAVPlayer?.replaceCurrentItem(with: nil)
        mutedAVPlayer = nil
        ffmpegVideoBackend?.stop()
        ffmpegVideoBackend = nil
    }
}
