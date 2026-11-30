//
//  PlaybackBackend.swift
//  Salt
//
//  Unified backend abstraction, Tier 1 native AVPlayer backend, and intelligent
//  codec/container/hardware-capability PlaybackEngineRouter.
//

import Foundation
import AVFoundation
import AVKit
import SaltMediaCore

// MARK: - Playback Backend Protocol

enum ActiveVideoOutputSurface {
    case avPlayer(AVPlayer)
    case sampleBufferLayer(AVSampleBufferDisplayLayer)
    case none
}

@MainActor
struct PlaybackBackendCallbacks {
    var onTimeChanged: (TimeInterval) -> Void
    var onDurationChanged: (TimeInterval) -> Void
    var onPlayingStateChanged: (Bool, Bool) -> Void // (isPlaying, isBuffering)
    var onError: (String, Bool) -> Void             // (message, canFailoverToFFmpeg)
    var onEnded: () -> Void
    var onSubtitleChanged: (String?) -> Void
    var onTelemetryUpdated: (PlaybackTelemetry) -> Void
    var onTracksUpdated: ([MediaTrackInfo], [MediaTrackInfo], Int, Int) -> Void // (audio, subs, activeAudio, activeSub)
}

@MainActor
protocol MediaPlaybackBackend: AnyObject {
    var engineKind: DecodeEngineKind { get }
    var videoSurface: ActiveVideoOutputSurface { get }
    var callbacks: PlaybackBackendCallbacks? { get set }

    func load(item: MediaItem, metadata: MediaTechnicalMetadata?, rate: Float, volume: Float) async
    func play(atRate rate: Float)
    func pause()
    func seek(to seconds: TimeInterval)
    func setRate(_ rate: Float)
    func setVolume(_ volume: Float)
    func selectAudioTrack(streamIndex: Int)
    func selectSubtitleTrack(streamIndex: Int?)
    func stop()
}

// MARK: - Intelligent Playback Engine Router

enum PlaybackRouteChoice: Sendable {
    case nativeAVPlayer
    case ffmpegSampleBuffer(preferHardware: Bool)
    case dolbyAC4Hybrid(useFFmpegVideo: Bool)
}

enum PlaybackEngineRouter {
    static func decideRoute(
        for item: MediaItem,
        metadata: MediaTechnicalMetadata?,
        forceFFmpeg: Bool = false,
        capabilities: HardwareCodecCapabilityReport = .probeCurrentDevice()
    ) -> PlaybackRouteChoice {
        // 1. Dolby AC-4 (standalone .ac4, sidecar .ac4, or AC-4 track inside MP4/MKV)
        if item.ac4SidecarURL != nil
            || item.streamURL.pathExtension.lowercased() == "ac4"
            || metadata?.hasAC4Track == true {
            let needsFFmpegVideo: Bool = {
                guard let meta = metadata, let vCodec = meta.primaryVideoCodec else {
                    return !ContainerFormat.infer(fromExtension: item.streamURL.pathExtension).isAppleNativeContainer
                }
                return !isAppleAVPlayerVideoCompatible(container: meta.container, codec: vCodec, hdr: meta.hdrDynamicRange, capabilities: capabilities)
            }()
            return .dolbyAC4Hybrid(useFFmpegVideo: needsFFmpegVideo)
        }

        if forceFFmpeg {
            return .ffmpegSampleBuffer(preferHardware: true)
        }

        let ext = item.streamURL.pathExtension.lowercased()
        let container = metadata?.container ?? ContainerFormat.infer(fromExtension: ext)

        // Non-Apple containers (MKV, WebM, IVF, MPEG-TS, raw VVC/AV1/AV2/VP9) go straight to FFmpeg + VideoToolbox
        guard container.isAppleNativeContainer || container == .unknown else {
            return .ffmpegSampleBuffer(preferHardware: true)
        }

        if let meta = metadata {
            if let vCodec = meta.primaryVideoCodec {
                if !isAppleAVPlayerVideoCompatible(
                    container: container,
                    codec: vCodec,
                    hdr: meta.hdrDynamicRange,
                    capabilities: capabilities
                ) {
                    return .ffmpegSampleBuffer(preferHardware: true)
                }
            }
            if let aCodec = meta.primaryAudioCodec, !aCodec.isAppleAVPlayerNative {
                return .ffmpegSampleBuffer(preferHardware: true)
            }
            // Embedded ASS/SSA or SRT subtitles inside MP4/MKV benefit from FFmpeg subtitle decoder
            if meta.subtitleTracks.contains(where: { $0.codecName.lowercased().contains("ass") || $0.codecName.lowercased().contains("ssa") }) {
                return .ffmpegSampleBuffer(preferHardware: true)
            }
        }

        return .nativeAVPlayer
    }

    static func isAppleAVPlayerVideoCompatible(
        container: ContainerFormat,
        codec: VideoCodecType,
        hdr: HDRDynamicRange,
        capabilities: HardwareCodecCapabilityReport
    ) -> Bool {
        guard container.isAppleNativeContainer else { return false }

        // Dolby Vision Profile 7 (dual-layer Blu-ray) requires FFmpeg RPU/base extraction
        if case .dolbyVision(let profile, _, _) = hdr, profile == 7 {
            return false
        }

        switch codec {
        case .avc, .hevc, .proRes:
            return true
        case .av1:
            return capabilities.av1Hardware
        case .vp9, .vvc, .av2, .mpeg4, .unknown:
            return false
        }
    }
}

// MARK: - Tier 1: Native AVPlayer Backend (Zero-Overhead Hardware Fast Path)

@MainActor
final class NativeAVPlayerBackend: MediaPlaybackBackend {
    let engineKind: DecodeEngineKind = .nativeAVPlayer
    var callbacks: PlaybackBackendCallbacks?

    let player: AVPlayer = {
        let p = AVPlayer()
        p.allowsExternalPlayback = true
        p.usesExternalPlaybackWhileExternalScreenIsActive = true
        p.preventsDisplaySleepDuringVideoPlayback = true
        return p
    }()

    var videoSurface: ActiveVideoOutputSurface {
        .avPlayer(player)
    }

    private var timeObserver: Any?
    private var timeControlObservation: NSKeyValueObservation?
    private var itemStatusObservation: NSKeyValueObservation?
    private var itemDurationObservation: NSKeyValueObservation?
    private var endOfItemObserver: NSObjectProtocol?
    private var currentPlaybackRate: Float = 1.0
    private var currentMetadata: MediaTechnicalMetadata?

    init() {
        setupCoreObservers()
    }

    private func setupCoreObservers() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            let secs = CMTimeGetSeconds(cmTime)
            guard secs.isFinite else { return }
            Task { @MainActor [weak self] in
                self?.callbacks?.onTimeChanged(max(0, secs))
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            let status = p.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch status {
                case .playing:
                    self.callbacks?.onPlayingStateChanged(true, false)
                case .waitingToPlayAtSpecifiedRate:
                    self.callbacks?.onPlayingStateChanged(false, true)
                case .paused:
                    self.callbacks?.onPlayingStateChanged(false, false)
                @unknown default:
                    break
                }
            }
        }
    }

    func load(item: MediaItem, metadata: MediaTechnicalMetadata?, rate: Float, volume: Float) async {
        currentPlaybackRate = rate
        currentMetadata = metadata

        let playerItem = AVPlayerItem(url: item.streamURL)
        playerItem.allowedAudioSpatializationFormats = .monoStereoAndMultichannel
        observeItem(playerItem)

        player.replaceCurrentItem(with: playerItem)
        player.volume = volume
        player.playImmediately(atRate: rate)

        let telemetry = PlaybackTelemetry(
            activeBackendName: "Apple AVPlayer (Native Hardware)",
            decodeEngine: .nativeAVPlayer,
            videoDecoderLabel: metadata?.primaryVideoCodec?.fullLabel ?? "VideoToolbox Hardware",
            isHardwareVideoDecode: true,
            currentFPS: metadata?.primaryVideoTrack?.frameRate ?? 0,
            droppedFrames: 0,
            videoBitrateKbps: Double(metadata?.overallBitrate ?? 0) / 1000.0,
            audioDecoderLabel: metadata?.primaryAudioCodec?.displayLabel ?? "CoreAudio / Spatial",
            audioSampleRateHz: metadata?.primaryAudioTrack?.sampleRate ?? 48000,
            audioChannels: metadata?.primaryAudioTrack?.channels ?? 2,
            hdrActiveLabel: metadata?.hdrDynamicRange.badgeLabel ?? "SDR",
            dolbyVisionRPUActive: metadata?.hasDolbyVision ?? false,
            dolbyAtmosActive: metadata?.hasDolbyAtmos ?? false
        )
        callbacks?.onTelemetryUpdated(telemetry)
        callbacks?.onTracksUpdated(
            metadata?.audioTracks ?? [],
            metadata?.subtitleTracks ?? [],
            metadata?.primaryAudioTrack?.streamIndex ?? 0,
            -1
        )
    }

    private func observeItem(_ playerItem: AVPlayerItem) {
        itemStatusObservation?.invalidate()
        itemDurationObservation?.invalidate()
        if let endOfItemObserver {
            NotificationCenter.default.removeObserver(endOfItemObserver)
        }

        itemStatusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            let errMsg = item.error?.localizedDescription
            let dur = CMTimeGetSeconds(item.duration)
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch status {
                case .readyToPlay:
                    if dur.isFinite && dur > 0 {
                        self.callbacks?.onDurationChanged(dur)
                    }
                case .failed:
                    self.callbacks?.onPlayingStateChanged(false, false)
                    // Signal MediaPlayerManager that we can automatically retry via Tier 2 FFmpeg!
                    self.callbacks?.onError(errMsg ?? "AVPlayer failed to open media stream.", true)
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        itemDurationObservation = playerItem.observe(\.duration, options: [.new]) { [weak self] item, _ in
            let dur = CMTimeGetSeconds(item.duration)
            guard dur.isFinite && dur > 0 else { return }
            Task { @MainActor [weak self] in
                self?.callbacks?.onDurationChanged(dur)
            }
        }

        endOfItemObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.callbacks?.onEnded()
            }
        }
    }

    func play(atRate rate: Float) {
        currentPlaybackRate = rate
        player.playImmediately(atRate: rate)
    }

    func pause() {
        player.pause()
    }

    func seek(to seconds: TimeInterval) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setRate(_ rate: Float) {
        currentPlaybackRate = rate
        if player.timeControlStatus == .playing {
            player.rate = rate
        }
    }

    func setVolume(_ volume: Float) {
        player.volume = min(max(volume, 0), 1)
    }

    func selectAudioTrack(streamIndex: Int) {
        guard let item = player.currentItem else { return }
        Task {
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .audible) else { return }
            let options = group.options
            guard options.indices.contains(streamIndex) else { return }
            item.select(options[streamIndex], in: group)
        }
    }

    func selectSubtitleTrack(streamIndex: Int?) {
        guard let item = player.currentItem else { return }
        Task {
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) else { return }
            guard let idx = streamIndex, group.options.indices.contains(idx) else {
                item.select(nil, in: group)
                return
            }
            item.select(group.options[idx], in: group)
        }
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}
