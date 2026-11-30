//
//  MediaPlayerManager.swift
//  Salt
//
//  Centralized @MainActor hybrid playback orchestrator routing seamlessly across:
//  - Tier 1: Apple AVPlayer (zero-overhead hardware H.264/HEVC/Dolby Vision/AV1/Atmos DD+)
//  - Tier 2: FFmpeg + VideoToolbox + AVSampleBufferDisplayLayer (VP9, VVC, dav1d AV1, MKV/WebM, ASS subs)
//  - Tier 2+DAA: DolbyAC4HybridBackend (DAAPlay + AVAudioEngine binaural AC-4)
//  Preserves seamless Liquid Glass MiniPlayer, ExpandedPlayer, Video-Off, PiP, and Fullscreen transitions.
//

import Foundation
import SwiftUI
import AVFoundation
import AVKit
import Combine
import SaltMediaCore
#if canImport(UIKit)
import UIKit
#endif

@MainActor
final class MediaPlayerManager: ObservableObject {
    // MARK: - Backends & Shared Engine Access
    private let nativeBackend = NativeAVPlayerBackend()
    private var activeBackend: any MediaPlaybackBackend
    let dolbyAC4Engine = DolbyAC4AudioEngine()
    let dolbyAudioSystem = DolbyAudioSystemManager.shared

    var player: AVPlayer {
        nativeBackend.player
    }

    var activeVideoSurface: ActiveVideoOutputSurface {
        activeBackend.videoSurface
    }

    // MARK: - Published Playback State
    @Published private(set) var currentItem: MediaItem?
    @Published private(set) var queue: [MediaItem] = []
    @Published private(set) var currentIndex: Int = 0

    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isBuffering: Bool = false
    @Published private(set) var playbackError: String?

    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0
    @Published var isScrubbing: Bool = false
    @Published var scrubTime: TimeInterval = 0

    @Published var isVideoEnabled: Bool = true
    @Published var playbackRate: Float = 1.0
    @Published var volume: Float = 0.85

    @Published private(set) var favoriteIDs: Set<String>
    @Published private(set) var ambientPalette: ArtworkPalette = .neutral
    @Published private(set) var currentArtworkImage: UIImage?

    // Pro Playback Metadata, Tracks, Subtitles & Dolby State
    @Published private(set) var activeTechnicalMetadata: MediaTechnicalMetadata?
    @Published private(set) var telemetry = PlaybackTelemetry()
    @Published private(set) var audioTracks: [MediaTrackInfo] = []
    @Published private(set) var subtitleTracks: [MediaTrackInfo] = []
    @Published private(set) var selectedAudioTrackIndex: Int = 0
    @Published private(set) var selectedSubtitleTrackIndex: Int = -1
    @Published private(set) var activeSubtitleCue: String?
    @Published var aspectMode: VideoAspectMode = .fit
    @Published var preferFFmpegEngine: Bool = false

    /// Triggers `ContentView` / `PlayerContainer` to expand into the full Now Playing view.
    @Published var expandRequestToken: UUID?
    @Published var showFullscreenVideo: Bool = false

    weak var pipController: AVPictureInPictureController?

    // MARK: - Private Coordinators & Tasks
    private let systemControls = SystemMediaCoordinator()
    private var artworkLoadTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var didFailoverCurrentItem = false

    private static let favoritesDefaultsKey = "salt_favorite_media_nft_ids"
    static let supportedRates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]

    var hasActiveItem: Bool { currentItem != nil }

    var displayedTime: TimeInterval {
        isScrubbing ? scrubTime : currentTime
    }

    var effectiveDuration: TimeInterval {
        if duration.isFinite && duration > 0 { return duration }
        return currentItem?.durationHint ?? activeTechnicalMetadata?.durationSeconds ?? 0
    }

    var progress: Double {
        let total = effectiveDuration
        guard total > 0 else { return 0 }
        return min(max(displayedTime / total, 0), 1)
    }

    var remainingTime: TimeInterval {
        let total = effectiveDuration
        guard total > 0 else { return 0 }
        return max(0, total - displayedTime)
    }

    var canStartPiP: Bool {
        guard let item = currentItem, item.kind.isVideoCapable, isVideoEnabled else { return false }
        return AVPictureInPictureController.isPictureInPictureSupported() && pipController != nil
    }

    var isShowingVideoCanvas: Bool {
        guard let item = currentItem else { return false }
        return item.kind.isVideoCapable && isVideoEnabled
    }

    // MARK: - Init

    init() {
        SaltMediaEngineInfo.registerAppleSupplementalDecoders()
        AVMRuntimeRegistrar.registerIfCompiled()

        self.activeBackend = nativeBackend
        let savedFavs = UserDefaults.standard.stringArray(forKey: Self.favoritesDefaultsKey) ?? []
        self.favoriteIDs = Set(savedFavs)
        self.volume = SystemVolumeController.shared.currentOutputVolume()

        attachCallbacks(to: nativeBackend)
        setupRemoteCommands()
    }

    private func attachCallbacks(to backend: any MediaPlaybackBackend) {
        backend.callbacks = PlaybackBackendCallbacks(
            onTimeChanged: { [weak self] seconds in
                guard let self else { return }
                if !self.isScrubbing {
                    self.currentTime = seconds
                }
                self.syncNowPlayingInfo()
            },
            onDurationChanged: { [weak self] dur in
                guard let self else { return }
                self.duration = dur
                self.syncNowPlayingInfo()
            },
            onPlayingStateChanged: { [weak self] playing, buffering in
                guard let self else { return }
                self.isPlaying = playing
                self.isBuffering = buffering
                self.syncNowPlayingInfo()
            },
            onError: { [weak self] message, canFailover in
                guard let self else { return }
                if canFailover, !self.didFailoverCurrentItem, let item = self.currentItem {
                    self.didFailoverCurrentItem = true
                    self.failoverToFFmpeg(item: item)
                } else {
                    self.isBuffering = false
                    self.isPlaying = false
                    self.playbackError = message
                }
            },
            onEnded: { [weak self] in
                self?.handleItemEnded()
            },
            onSubtitleChanged: { [weak self] cue in
                withAnimation(.easeInOut(duration: 0.14)) {
                    self?.activeSubtitleCue = cue
                }
            },
            onTelemetryUpdated: { [weak self] stats in
                self?.telemetry = stats
            },
            onTracksUpdated: { [weak self] audio, subs, activeAudio, activeSub in
                guard let self else { return }
                self.audioTracks = audio
                self.subtitleTracks = subs
                self.selectedAudioTrackIndex = activeAudio
                self.selectedSubtitleTrackIndex = activeSub
            }
        )
    }

    private func setupRemoteCommands() {
        systemControls.configure(callbacks: .init(
            onPlay: { [weak self] in self?.play() },
            onPause: { [weak self] in self?.pause() },
            onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
            onNextTrack: { [weak self] in self?.nextTrack() },
            onPreviousTrack: { [weak self] in self?.previousTrack() },
            onSkipForward: { [weak self] interval in self?.skipForward(interval) },
            onSkipBackward: { [weak self] interval in self?.skipBackward(interval) },
            onSeek: { [weak self] time in self?.seek(to: time) }
        ))
    }

    // MARK: - Loading & Hybrid Routing

    func play(
        _ item: MediaItem,
        queue newQueue: [MediaItem]? = nil,
        autoExpand: Bool = true
    ) {
        if let newQueue, !newQueue.isEmpty {
            self.queue = newQueue
            self.currentIndex = newQueue.firstIndex(of: item) ?? 0
            if !newQueue.contains(item) {
                self.queue.insert(item, at: 0)
                self.currentIndex = 0
            }
        } else if let existingIndex = self.queue.firstIndex(of: item) {
            self.currentIndex = existingIndex
        } else {
            self.queue = [item]
            self.currentIndex = 0
        }

        if currentItem?.id == item.id {
            if !isPlaying { play() }
            if autoExpand { expandRequestToken = UUID() }
            return
        }

        loadAndStart(item: item, autoExpand: autoExpand)
    }

    private func loadAndStart(item: MediaItem, autoExpand: Bool) {
        loadTask?.cancel()
        activeBackend.stop()

        currentItem = item
        playbackError = nil
        didFailoverCurrentItem = false
        currentTime = 0
        scrubTime = 0
        duration = item.durationHint ?? item.technicalMetadata?.durationSeconds ?? 0
        isVideoEnabled = item.kind.isVideoCapable
        isBuffering = true
        activeSubtitleCue = nil
        audioTracks = item.technicalMetadata?.audioTracks ?? []
        subtitleTracks = item.technicalMetadata?.subtitleTracks ?? []

        if item.kind == .song {
            playbackRate = 1.0
        }

        loadArtworkAndPalette(for: item)
        systemControls.updateRemoteCommands(for: item.kind)
        syncNowPlayingInfo()

        if autoExpand {
            expandRequestToken = UUID()
        }

        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }

            // Probe technical metadata if not already cached (e.g. direct NFT/stream URLs)
            let meta: MediaTechnicalMetadata?
            if let existing = item.technicalMetadata {
                meta = existing
            } else if item.streamURL.isFileURL {
                meta = await MediaProbeService.shared.probe(url: item.streamURL)
            } else {
                meta = nil
            }

            guard !Task.isCancelled, self.currentItem?.id == item.id else { return }
            self.activeTechnicalMetadata = meta
            if let dur = meta?.durationSeconds, dur > 0 {
                self.duration = dur
            }

            let route = PlaybackEngineRouter.decideRoute(
                for: item,
                metadata: meta,
                forceFFmpeg: self.preferFFmpegEngine
            )

            let sessionProfile: AudioSessionProfile = {
                switch route {
                case .dolbyAC4Hybrid:
                    return .dolbyAC4Binaural
                case .nativeAVPlayer, .ffmpegSampleBuffer:
                    return (meta?.hasDolbyAtmos == true) ? .dolbyAtmosMultichannel : .standard
                }
            }()
            self.systemControls.activateAudioSession(for: item.kind, profile: sessionProfile)

            let chosenBackend: any MediaPlaybackBackend
            switch route {
            case .nativeAVPlayer:
                chosenBackend = self.nativeBackend
            case .ffmpegSampleBuffer:
                chosenBackend = FFmpegSampleBufferBackend()
            case .dolbyAC4Hybrid(let useFFmpegVideo):
                chosenBackend = DolbyAC4HybridBackend(daaEngine: self.dolbyAC4Engine, useFFmpegVideo: useFFmpegVideo)
            }

            self.activeBackend = chosenBackend
            self.attachCallbacks(to: chosenBackend)
            self.objectWillChange.send()
            await chosenBackend.load(item: item, metadata: meta, rate: self.playbackRate, volume: self.volume)
        }
    }

    private func failoverToFFmpeg(item: MediaItem) {
        activeBackend.stop()
        isBuffering = true
        playbackError = nil

        let ffBackend = FFmpegSampleBufferBackend()
        activeBackend = ffBackend
        attachCallbacks(to: ffBackend)
        objectWillChange.send()

        loadTask = Task { @MainActor [weak self] in
            guard let self, self.currentItem?.id == item.id else { return }
            await ffBackend.load(item: item, metadata: self.activeTechnicalMetadata, rate: self.playbackRate, volume: self.volume)
        }
    }

    private func handleItemEnded() {
        if currentIndex + 1 < queue.count {
            nextTrack()
        } else {
            isPlaying = false
            seek(to: 0)
            pause()
        }
    }

    private func loadArtworkAndPalette(for item: MediaItem) {
        artworkLoadTask?.cancel()

        if let cachedPalette = ArtworkPaletteExtractor.shared.cachedPalette(for: item.artworkURL) {
            withAnimation(.easeInOut(duration: 0.45)) {
                self.ambientPalette = cachedPalette
            }
            self.currentArtworkImage = ArtworkPaletteExtractor.shared.cachedImage(for: item.artworkURL)
            syncNowPlayingInfo()
            return
        }

        artworkLoadTask = Task { @MainActor [weak self] in
            let (image, palette) = await ArtworkPaletteExtractor.shared.loadArtworkAndPalette(for: item.artworkURL)
            guard let self, !Task.isCancelled, self.currentItem?.id == item.id else { return }
            self.currentArtworkImage = image
            withAnimation(.easeInOut(duration: 0.5)) {
                self.ambientPalette = palette
            }
            self.syncNowPlayingInfo()
        }
    }

    // MARK: - Transport Controls

    func play() {
        guard let item = currentItem else { return }
        let profile: AudioSessionProfile = activeBackend.engineKind == .dolbyDAAHybrid ? .dolbyAC4Binaural : .standard
        systemControls.activateAudioSession(for: item.kind, profile: profile)
        activeBackend.play(atRate: playbackRate)
        isPlaying = true
        syncNowPlayingInfo()
    }

    func pause() {
        activeBackend.pause()
        isPlaying = false
        syncNowPlayingInfo()
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func seek(to seconds: TimeInterval) {
        let total = effectiveDuration
        let clamped = total > 0 ? min(max(seconds, 0), total) : max(seconds, 0)
        currentTime = clamped
        activeBackend.seek(to: clamped)
        syncNowPlayingInfo()
    }

    func beginScrubbing(at fraction: Double) {
        isScrubbing = true
        scrubTime = fraction * effectiveDuration
    }

    func updateScrubbing(to fraction: Double) {
        scrubTime = min(max(fraction, 0), 1) * effectiveDuration
    }

    func endScrubbing(at fraction: Double) {
        let target = min(max(fraction, 0), 1) * effectiveDuration
        isScrubbing = false
        seek(to: target)
    }

    func skipBackward(_ seconds: TimeInterval = 15) {
        seek(to: currentTime - seconds)
    }

    func skipForward(_ seconds: TimeInterval = 30) {
        seek(to: currentTime + seconds)
    }

    func nextTrack() {
        guard !queue.isEmpty else { return }
        let nextIdx = (currentIndex + 1) % queue.count
        currentIndex = nextIdx
        loadAndStart(item: queue[nextIdx], autoExpand: false)
    }

    func previousTrack() {
        guard !queue.isEmpty else { return }
        if currentTime > 3.0 {
            seek(to: 0)
            return
        }
        let prevIdx = currentIndex > 0 ? currentIndex - 1 : queue.count - 1
        currentIndex = prevIdx
        loadAndStart(item: queue[prevIdx], autoExpand: false)
    }

    func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        activeBackend.setRate(rate)
        syncNowPlayingInfo()
    }

    func setVolume(_ newVolume: Float) {
        let clamped = min(max(newVolume, 0), 1)
        volume = clamped
        activeBackend.setVolume(clamped)
        SystemVolumeController.shared.setSystemVolume(clamped)
    }

    // MARK: - Pro Track, Subtitle & Aspect Controls

    func selectAudioTrack(streamIndex: Int) {
        selectedAudioTrackIndex = streamIndex
        activeBackend.selectAudioTrack(streamIndex: streamIndex)
    }

    func selectSubtitleTrack(streamIndex: Int?) {
        selectedSubtitleTrackIndex = streamIndex ?? -1
        activeBackend.selectSubtitleTrack(streamIndex: streamIndex)
    }

    func cycleAspectMode() {
        let all = VideoAspectMode.allCases
        guard let idx = all.firstIndex(of: aspectMode) else { return }
        aspectMode = all[(idx + 1) % all.count]
    }

    // MARK: - Video Off / On Toggle & PiP

    func toggleVideoOutput() {
        guard let item = currentItem, item.kind.isVideoCapable else { return }
        withAnimation(.interpolatingSpring(duration: 0.35, bounce: 0, initialVelocity: 0)) {
            isVideoEnabled.toggle()
        }
    }

    func togglePictureInPicture() {
        guard let pipController else { return }
        if pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        } else {
            pipController.startPictureInPicture()
        }
    }

    // MARK: - Favorites & Queue Management

    func isFavorite(_ item: MediaItem) -> Bool {
        favoriteIDs.contains(item.id)
    }

    func toggleFavorite(for item: MediaItem) {
        if favoriteIDs.contains(item.id) {
            favoriteIDs.remove(item.id)
        } else {
            favoriteIDs.insert(item.id)
        }
        UserDefaults.standard.set(Array(favoriteIDs), forKey: Self.favoritesDefaultsKey)
    }

    func playNext(_ item: MediaItem) {
        if currentItem == nil {
            play(item, queue: [item], autoExpand: false)
            return
        }
        if let existingIdx = queue.firstIndex(of: item) {
            if existingIdx == currentIndex { return }
            queue.remove(at: existingIdx)
            if existingIdx < currentIndex { currentIndex -= 1 }
        }
        let insertIndex = min(currentIndex + 1, queue.count)
        queue.insert(item, at: insertIndex)
    }

    func addToQueue(_ item: MediaItem) {
        if currentItem == nil {
            play(item, queue: [item], autoExpand: false)
            return
        }
        guard !queue.contains(item) else { return }
        queue.append(item)
    }

    func jumpToQueueIndex(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        loadAndStart(item: queue[index], autoExpand: false)
    }

    func moveQueueItems(from source: IndexSet, to destination: Int) {
        let activeID = currentItem?.id
        queue.move(fromOffsets: source, toOffset: destination)
        if let activeID, let updatedIdx = queue.firstIndex(where: { $0.id == activeID }) {
            currentIndex = updatedIdx
        }
    }

    func removeQueueItems(at offsets: IndexSet) {
        let activeID = currentItem?.id
        let filtered = IndexSet(offsets.filter { $0 != currentIndex })
        queue.remove(atOffsets: filtered)
        if let activeID, let updatedIdx = queue.firstIndex(where: { $0.id == activeID }) {
            currentIndex = updatedIdx
        }
    }

    func stopAndDismiss() {
        loadTask?.cancel()
        activeBackend.stop()
        activeBackend = nativeBackend
        currentItem = nil
        activeTechnicalMetadata = nil
        isPlaying = false
        isBuffering = false
        currentTime = 0
        duration = 0
        activeSubtitleCue = nil
        systemControls.updateNowPlayingInfo(
            item: nil,
            artwork: nil,
            currentTime: 0,
            duration: 0,
            isPlaying: false,
            rate: 1.0
        )
    }

    private func syncNowPlayingInfo() {
        systemControls.updateNowPlayingInfo(
            item: currentItem,
            artwork: currentArtworkImage,
            currentTime: currentTime,
            duration: effectiveDuration,
            isPlaying: isPlaying,
            rate: playbackRate
        )
    }
}
