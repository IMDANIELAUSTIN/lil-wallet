//
//  DolbyAC4AudioEngine.swift
//  Salt
//
//  Dolby Audio for Applications (DAA) + AVAudioEngine low-latency binaural
//  playback engine ported from DolbyLaboratories/DAAPlay and extended to support
//  both standalone .ac4 files (sync frames) and raw AC-4 frames demuxed from MP4/MKV.
//

import Foundation
import AVFoundation
import Combine

/// Dedicated thread-safe audio scheduling core executing strictly on a `.userInteractive`
/// serial DispatchQueue (zero MainActor blocking, matching Dolby DAAPlay's architecture).
private final class DAASchedulerCore: @unchecked Sendable {
    static let sampleRate: Double = 48_000.0
    static let samplesPerBlock: Int = 256
    static let targetBufferSeconds: TimeInterval = 0.045
    static let twoFiftySixSamplesSeconds: TimeInterval = Double(samplesPerBlock) / sampleRate

    let queue = DispatchQueue(label: "com.astndsgn.salt.daa.decoder", qos: .userInteractive)
    let engine = AVAudioEngine()
    let playerNode = AVAudioPlayerNode()
    let decoder = SaltDAADecoder()

    /// Explicitly tagged binaural format per Dolby DAAPlay guidance so iOS disables
    /// redundant OS Spatial Audio virtualization on top of Dolby's binaural output.
    let binauralFormat: AVAudioFormat = {
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_Binaural)!
        return AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channelLayout: layout)
    }()

    var parser = AC4FrameParser()
    var rawFrameQueue: [Data] = []
    var usesRawFrameMode: Bool = false
    var currentFrameIndex: Int = 0
    var scheduledTime: TimeInterval = 0
    var renderTimeEpoch: TimeInterval = 0
    var renderTimeEpochAdjustment: TimeInterval = 0
    var priorLastRenderTime: TimeInterval?
    var forceResync: Bool = false
    var interruptPlayingBuffer: Bool = false
    var isEngineConfigured: Bool = false
    var isSchedulingActive: Bool = false
    var timer: DispatchSourceTimer?

    var onProgressUpdate: (@Sendable (TimeInterval, Int) -> Void)?
    var onPlaybackEnded: (@Sendable () -> Void)?

    func configureAndStartEngine() throws {
        if !isEngineConfigured {
            engine.attach(playerNode)
            // Explicit player -> mainMixerNode -> outputNode binaural connection is mandatory
            // per Dolby DAAPlay docs to tag output PCM as binaural and suppress double virtualization.
            engine.connect(playerNode, to: engine.mainMixerNode, format: binauralFormat)
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: binauralFormat)
            isEngineConfigured = true
        }
        engine.prepare()

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? session.setSupportsMultichannelContent(false)
        try? session.setPreferredIOBufferDuration(0.005)
        try? session.setActive(true)

        if !engine.isRunning {
            try engine.start()
        }
    }

    func startTimer() {
        timer?.cancel()
        let source = DispatchSource.makeTimerSource(queue: queue)
        let intervalNS = Int(Self.twoFiftySixSamplesSeconds * 1_000_000_000.0)
        source.schedule(deadline: .now(), repeating: .nanoseconds(intervalNS))
        source.setEventHandler { [weak self] in
            self?.schedulingCallback()
        }
        source.resume()
        timer = source
    }

    private func schedulingCallback() {
        if priorLastRenderTime == nil {
            renderTimeEpoch = -2.0 * AVAudioSession.sharedInstance().ioBufferDuration
        } else if renderTimeEpochAdjustment != 0 {
            renderTimeEpoch += renderTimeEpochAdjustment
            renderTimeEpochAdjustment = 0
        }

        guard isSchedulingActive else { return }

        guard let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
              playerTime.sampleRate > 0 else {
            return
        }

        let currentRenderTime = TimeInterval(playerTime.sampleTime) / playerTime.sampleRate
        var estimatedBuffered = scheduledTime - (currentRenderTime - renderTimeEpoch)

        if forceResync {
            renderTimeEpoch = currentRenderTime - scheduledTime
            forceResync = false
        }

        // Detect audio-route discontinuity jumps and re-anchor renderTimeEpoch
        if let prior = priorLastRenderTime,
           (currentRenderTime - prior) > (8.0 * Self.twoFiftySixSamplesSeconds) {
            renderTimeEpoch = currentRenderTime - scheduledTime
            priorLastRenderTime = currentRenderTime
            return
        }
        priorLastRenderTime = currentRenderTime

        while estimatedBuffered < Self.targetBufferSeconds {
            let didSchedule = scheduleNextAudioBlock()
            if !didSchedule { break }
            estimatedBuffered = scheduledTime - (currentRenderTime - renderTimeEpoch)
        }

        let currentProgress = usesRawFrameMode
            ? scheduledTime
            : Double(currentFrameIndex) * AC4FrameParser.secondsPerFrame
        onProgressUpdate?(currentProgress, Int(decoder.latencyInSamples))
    }

    private func scheduleNextAudioBlock() -> Bool {
        if decoder.isReadyToDecode() {
            let nextFrame: Data?
            if usesRawFrameMode {
                guard !rawFrameQueue.isEmpty else { return false }
                nextFrame = rawFrameQueue.removeFirst()
            } else {
                guard currentFrameIndex < parser.frameCount else { return false }
                nextFrame = parser.frameData(at: currentFrameIndex)
                currentFrameIndex += 1
            }

            guard let frameBytes = nextFrame,
                  decoder.decodeFrameData(frameBytes, timestamp: 0) else {
                return false
            }
        }

        guard let decodedBlock = decoder.nextBlock() else {
            return false
        }

        let blockBuffer = decodedBlock.buffer
        if blockBuffer.frameLength > 0 {
            guard let outputBuffer = AVAudioPCMBuffer(
                pcmFormat: binauralFormat,
                frameCapacity: blockBuffer.frameLength
            ),
            let converter = AVAudioConverter(from: blockBuffer.format, to: binauralFormat) else {
                return false
            }

            do {
                try converter.convert(to: outputBuffer, from: blockBuffer)
            } catch {
                return false
            }

            var options: AVAudioPlayerNodeBufferOptions = []
            if interruptPlayingBuffer {
                options.insert(.interrupts)
                interruptPlayingBuffer = false
            }

            let isFinalFrame = !usesRawFrameMode && currentFrameIndex >= parser.frameCount && decoder.isReadyToDecode()
            if isFinalFrame {
                playerNode.scheduleBuffer(outputBuffer, at: nil, options: options, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    guard let core = self else { return }
                    core.queue.async {
                        core.isSchedulingActive = false
                        core.playerNode.pause()
                    }
                    core.onPlaybackEnded?()
                }
            } else {
                playerNode.scheduleBuffer(outputBuffer, at: nil, options: options)
            }

            scheduledTime += Double(blockBuffer.frameLength) / Self.sampleRate
        }
        return true
    }

    func stopAndReset() {
        timer?.cancel()
        timer = nil
        queue.sync {
            isSchedulingActive = false
            rawFrameQueue.removeAll()
            currentFrameIndex = 0
            scheduledTime = 0
            priorLastRenderTime = nil
            renderTimeEpoch = 0
            renderTimeEpochAdjustment = 0
            forceResync = false
            interruptPlayingBuffer = false
        }
        if playerNode.isPlaying {
            playerNode.stop()
        }
        if engine.isRunning {
            engine.stop()
        }
        decoder.end()
    }
}

@MainActor
final class DolbyAC4AudioEngine: ObservableObject {
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var status: DolbyDAAStatus = .standby
    @Published var isVirtualized: Bool = true {
        didSet { applyDecoderSettings() }
    }
    @Published var dialogEnhancementDB: Int = 0 {
        didSet { applyDecoderSettings() }
    }

    var onEnded: (@MainActor () -> Void)?
    var onRouteResyncNeeded: (@MainActor (TimeInterval) -> Void)?

    private let core = DAASchedulerCore()
    private let audioSystem = DolbyAudioSystemManager.shared
    private var routeCancellable: AnyCancellable?

    var outputPresentationLatency: TimeInterval {
        core.engine.isRunning ? core.engine.mainMixerNode.outputPresentationLatency : 0
    }

    init() {
        core.onProgressUpdate = { [weak self] progress, latency in
            let engine = self
            Task { @MainActor in
                guard let engine else { return }
                engine.currentTime = progress
                if engine.status.latencySamples != latency {
                    engine.refreshSDKStatus(active: engine.status.isActiveForCurrentItem)
                }
            }
        }
        core.onPlaybackEnded = { [weak self] in
            let engine = self
            Task { @MainActor in
                guard let engine else { return }
                engine.isPlaying = false
                engine.onEnded?()
            }
        }

        refreshSDKStatus(active: false)
        routeCancellable = audioSystem.$endpoint
            .dropFirst()
            .sink { [weak self] endpoint in
                self?.handleEndpointChanged(endpoint)
            }
    }

    // MARK: - Open Standalone .ac4 File (Simple Transport)

    func openAC4File(url: URL) throws -> Bool {
        stopAndReset()

        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var parsed = AC4FrameParser()
        try parsed.parse(data: data)

        self.duration = parsed.durationSeconds

        guard SaltDAADecoder.isSDKIntegrated else {
            refreshSDKStatus(active: false)
            return false
        }

        let isHeadphone = audioSystem.endpoint == .headphones
        let virtualize = isVirtualized && audioSystem.isEndpointSupportedForBinaural
        guard core.decoder.createDecoder(for: .ac4Simple, isHeadphone: isHeadphone, isVirtualized: virtualize) else {
            refreshSDKStatus(active: false)
            return false
        }

        core.decoder.setDialogEnhancementDB(Int32(dialogEnhancementDB))
        core.decoder.setOutputReferenceLevelLKFS(-16)

        core.queue.sync {
            core.usesRawFrameMode = false
            core.parser = parsed
            core.currentFrameIndex = 0
            core.scheduledTime = 0
            core.priorLastRenderTime = nil
            core.rawFrameQueue.removeAll()
        }

        try core.configureAndStartEngine()
        core.startTimer()
        refreshSDKStatus(active: true)
        return true
    }

    // MARK: - Open Raw AC-4 Mode (Demuxed from MP4 / MKV via SaltFFmpegDemuxDecoder)

    func openRawAC4Stream(durationSeconds: TimeInterval) throws -> Bool {
        stopAndReset()
        self.duration = durationSeconds

        guard SaltDAADecoder.isSDKIntegrated else {
            refreshSDKStatus(active: false)
            return false
        }

        let isHeadphone = audioSystem.endpoint == .headphones
        let virtualize = isVirtualized && audioSystem.isEndpointSupportedForBinaural
        guard core.decoder.createDecoder(for: .ac4Raw, isHeadphone: isHeadphone, isVirtualized: virtualize) else {
            refreshSDKStatus(active: false)
            return false
        }

        core.decoder.setDialogEnhancementDB(Int32(dialogEnhancementDB))
        core.decoder.setOutputReferenceLevelLKFS(-16)

        core.queue.sync {
            core.usesRawFrameMode = true
            core.rawFrameQueue.removeAll()
            core.currentFrameIndex = 0
            core.scheduledTime = 0
            core.priorLastRenderTime = nil
        }

        try core.configureAndStartEngine()
        core.startTimer()
        refreshSDKStatus(active: true)
        return true
    }

    func enqueueRawAC4Frame(_ frameData: Data) {
        core.queue.async { [core] in
            core.rawFrameQueue.append(frameData)
        }
    }

    // MARK: - Transport Controls

    func play() -> Bool {
        guard SaltDAADecoder.isSDKIntegrated, core.engine.isRunning else { return false }
        var isStartOfStream = false
        core.queue.sync {
            if !core.usesRawFrameMode && core.currentFrameIndex >= core.parser.frameCount && core.parser.frameCount > 0 {
                core.currentFrameIndex = 0
                core.scheduledTime = 0
            }
            isStartOfStream = core.currentFrameIndex == 0
            core.playerNode.play()
            core.isSchedulingActive = true
        }
        isPlaying = true
        return isStartOfStream
    }

    func pause() {
        core.queue.sync {
            core.isSchedulingActive = false
            core.playerNode.pause()
        }
        isPlaying = false
    }

    func setVolume(_ value: Float) {
        core.playerNode.volume = min(max(value, 0), 1)
    }

    @discardableResult
    func seek(to seconds: TimeInterval) -> TimeInterval {
        var snappedTime = seconds
        core.queue.sync {
            if core.usesRawFrameMode {
                core.rawFrameQueue.removeAll()
                core.interruptPlayingBuffer = true
                return
            }
            let targetFrame = max(0, min(Int(seconds / AC4FrameParser.secondsPerFrame), max(0, core.parser.frameCount - 1)))
            snappedTime = Double(targetFrame) * AC4FrameParser.secondsPerFrame
            let wasActive = core.isSchedulingActive
            core.isSchedulingActive = false
            core.playerNode.pause()
            core.renderTimeEpochAdjustment -= Double(targetFrame - core.currentFrameIndex) * AC4FrameParser.secondsPerFrame
            core.currentFrameIndex = targetFrame
            core.scheduledTime = snappedTime
            core.interruptPlayingBuffer = true
            if wasActive {
                core.playerNode.play()
                core.isSchedulingActive = true
            }
        }
        currentTime = snappedTime
        return snappedTime
    }

    func stopAndReset() {
        core.stopAndReset()
        isPlaying = false
        currentTime = 0
        refreshSDKStatus(active: false)
    }

    // MARK: - Endpoint & Decoder Settings

    private func handleEndpointChanged(_ endpoint: DolbyAudioEndpoint) {
        let isHeadphone = (endpoint == .headphones)
        let allowVirtualizer = isVirtualized && audioSystem.isEndpointSupportedForBinaural

        core.queue.async { [core] in
            core.decoder.setHeadphoneEndpoint(isHeadphone)
            core.decoder.setVirtualizerEnabled(allowVirtualizer)
            if core.priorLastRenderTime != nil {
                core.forceResync = true
            }
        }

        if isPlaying {
            onRouteResyncNeeded?(currentTime)
        }
    }

    private func applyDecoderSettings() {
        let virtualize = isVirtualized && audioSystem.isEndpointSupportedForBinaural
        let gain = Int32(dialogEnhancementDB)
        core.queue.async { [core] in
            core.decoder.setVirtualizerEnabled(virtualize)
            core.decoder.setDialogEnhancementDB(gain)
        }
    }

    private func refreshSDKStatus(active: Bool) {
        let integrated = SaltDAADecoder.isSDKIntegrated
        status = DolbyDAAStatus(
            isSDKInstalled: integrated,
            daaVersion: core.decoder.daaVersion,
            apiVersion: core.decoder.daaAPIVersion,
            coreDecoderVersion: core.decoder.coreDecoderVersion,
            latencySamples: Int(core.decoder.latencyInSamples),
            isActiveForCurrentItem: integrated && active,
            statusMessage: integrated
                ? "Dolby Audio for Applications (DAA) active · ORL -16 LKFS · Binaural output."
                : "Dolby AC-4 stream recognized. Drop licensed DAA SDK files into Vendor/DolbyDAA/ and run Scripts/setup-dolby-daa.sh to activate on-device decoding."
        )
    }
}
