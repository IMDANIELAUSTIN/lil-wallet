//
//  VideoPlayerLayerView.swift
//  Salt
//
//  Unified video canvas supporting both Tier 1 AVPlayerLayer and Tier 2
//  AVSampleBufferDisplayLayer (VideoToolbox zero-copy / Metal HDR / Dolby Vision),
//  with Picture-in-Picture for BOTH backends, subtitle overlay, aspect ratio modes,
//  and pro fullscreen controls.
//

import SwiftUI
import AVFoundation
import AVKit
#if canImport(UIKit)
import UIKit
#endif

// MARK: - AVPlayerLayer Host

final class PlayerLayerHostView: UIView {
    override class var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        playerLayer.backgroundColor = UIColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        playerLayer.backgroundColor = UIColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspect
    }
}

struct VideoPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    var onAttachPiPController: ((AVPictureInPictureController?) -> Void)?

    final class Coordinator: NSObject, AVPictureInPictureControllerDelegate {
        var pipController: AVPictureInPictureController?
        weak var attachedLayer: AVPlayerLayer?

        func attachPiPIfPossible(to playerLayer: AVPlayerLayer, callback: ((AVPictureInPictureController?) -> Void)?) {
            guard attachedLayer !== playerLayer else { return }
            attachedLayer = playerLayer

            if AVPictureInPictureController.isPictureInPictureSupported() {
                let controller = AVPictureInPictureController(playerLayer: playerLayer)
                controller?.delegate = self
                controller?.canStartPictureInPictureAutomaticallyFromInline = true
                pipController = controller
                callback?(controller)
            } else {
                pipController = nil
                callback?(nil)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerLayerHostView {
        let view = PlayerLayerHostView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        context.coordinator.attachPiPIfPossible(to: view.playerLayer, callback: onAttachPiPController)
        return view
    }

    func updateUIView(_ uiView: PlayerLayerHostView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        if uiView.playerLayer.videoGravity != videoGravity {
            uiView.playerLayer.videoGravity = videoGravity
        }
        context.coordinator.attachPiPIfPossible(to: uiView.playerLayer, callback: onAttachPiPController)
    }

    static func dismantleUIView(_ uiView: PlayerLayerHostView, coordinator: Coordinator) {
        if coordinator.pipController?.isPictureInPictureActive != true {
            uiView.playerLayer.player = nil
        }
    }
}

// MARK: - AVSampleBufferDisplayLayer Host (Tier 2 FFmpeg / VideoToolbox / HDR / Dolby Vision)

final class SampleBufferHostView: UIView {
    weak var displayLayer: AVSampleBufferDisplayLayer?

    func attach(layer targetLayer: AVSampleBufferDisplayLayer, gravity: AVLayerVideoGravity) {
        if displayLayer !== targetLayer {
            displayLayer?.removeFromSuperlayer()
            targetLayer.removeFromSuperlayer()
            targetLayer.frame = bounds
            targetLayer.videoGravity = gravity
            layer.addSublayer(targetLayer)
            displayLayer = targetLayer
        } else {
            targetLayer.videoGravity = gravity
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer?.frame = bounds
        CATransaction.commit()
    }
}

private struct SendableVoidClosure: @unchecked Sendable {
    let call: () -> Void
}

struct SampleBufferVideoLayerView: UIViewRepresentable {
    let displayLayer: AVSampleBufferDisplayLayer
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    weak var playerManager: MediaPlayerManager?
    var onAttachPiPController: ((AVPictureInPictureController?) -> Void)?

    @MainActor
    final class Coordinator: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
        var pipController: AVPictureInPictureController?
        weak var attachedLayer: AVSampleBufferDisplayLayer?
        weak var playerManager: MediaPlayerManager?

        func attachPiPIfPossible(to layer: AVSampleBufferDisplayLayer, callback: ((AVPictureInPictureController?) -> Void)?) {
            guard attachedLayer !== layer else { return }
            attachedLayer = layer

            if AVPictureInPictureController.isPictureInPictureSupported() {
                let source = AVPictureInPictureController.ContentSource(
                    sampleBufferDisplayLayer: layer,
                    playbackDelegate: self
                )
                let controller = AVPictureInPictureController(contentSource: source)
                controller.delegate = self
                controller.canStartPictureInPictureAutomaticallyFromInline = true
                pipController = controller
                callback?(controller)
            } else {
                pipController = nil
                callback?(nil)
            }
        }

        nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {
            Task { @MainActor [weak self] in
                if playing { self?.playerManager?.play() } else { self?.playerManager?.pause() }
            }
        }

        nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
            CMTimeRange(start: .zero, duration: CMTime(seconds: 3600, preferredTimescale: 600))
        }

        nonisolated func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
            false
        }

        nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

        nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
            let delta = CMTimeGetSeconds(skipInterval)
            let completion = SendableVoidClosure(call: completionHandler)
            Task { @MainActor [weak self] in
                if delta >= 0 { self?.playerManager?.skipForward(delta) }
                else { self?.playerManager?.skipBackward(-delta) }
                completion.call()
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        let c = Coordinator()
        c.playerManager = playerManager
        return c
    }

    func makeUIView(context: Context) -> SampleBufferHostView {
        let view = SampleBufferHostView()
        view.backgroundColor = .clear
        view.attach(layer: displayLayer, gravity: videoGravity)
        context.coordinator.playerManager = playerManager
        context.coordinator.attachPiPIfPossible(to: displayLayer, callback: onAttachPiPController)
        return view
    }

    func updateUIView(_ uiView: SampleBufferHostView, context: Context) {
        uiView.attach(layer: displayLayer, gravity: videoGravity)
        context.coordinator.playerManager = playerManager
        context.coordinator.attachPiPIfPossible(to: displayLayer, callback: onAttachPiPController)
    }
}

// MARK: - Unified Video Canvas View (Tier 1 + Tier 2 + Subtitles)

struct UnifiedVideoCanvasView: View {
    @ObservedObject var playerManager: MediaPlayerManager

    private var videoGravity: AVLayerVideoGravity {
        switch playerManager.aspectMode {
        case .fit: return .resizeAspect
        case .fill, .sixteenByNine, .cinemaWide: return .resizeAspectFill
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            switch playerManager.activeVideoSurface {
            case .avPlayer(let avPlayer):
                VideoPlayerLayerView(
                    player: avPlayer,
                    videoGravity: videoGravity,
                    onAttachPiPController: { controller in
                        playerManager.pipController = controller
                    }
                )
            case .sampleBufferLayer(let sbLayer):
                SampleBufferVideoLayerView(
                    displayLayer: sbLayer,
                    videoGravity: videoGravity,
                    playerManager: playerManager,
                    onAttachPiPController: { controller in
                        playerManager.pipController = controller
                    }
                )
            case .none:
                Color.clear
            }

            if let subtitleText = playerManager.activeSubtitleCue, !subtitleText.isEmpty {
                Text(subtitleText)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Fullscreen Landscape Video Player (Unified Tier 1 & Tier 2)

struct FullscreenVideoPlayerView: View {
    @ObservedObject var playerManager: MediaPlayerManager
    @Environment(\.dismiss) private var dismiss
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        Group {
            if case .avPlayer(let avPlayer) = playerManager.activeVideoSurface {
                NativeFullscreenAVPlayerController(player: avPlayer)
                    .ignoresSafeArea()
            } else {
                ZStack {
                    Color.black.ignoresSafeArea()

                    UnifiedVideoCanvasView(playerManager: playerManager)
                        .ignoresSafeArea()
                        .onTapGesture {
                            toggleControls()
                        }

                    if showControls {
                        VStack {
                            HStack(spacing: 12) {
                                Button {
                                    dismiss()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 36, height: 36)
                                        .background(.ultraThinMaterial, in: Circle())
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playerManager.currentItem?.title ?? "")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text("\(playerManager.telemetry.videoDecoderLabel) · \(playerManager.telemetry.hdrActiveLabel)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.78))
                                        .lineLimit(1)
                                }

                                Spacer()

                                Button {
                                    playerManager.cycleAspectMode()
                                } label: {
                                    Text(playerManager.aspectMode.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(.ultraThinMaterial, in: Capsule())
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, 18)

                            Spacer()

                            HStack(spacing: 42) {
                                Button { playerManager.skipBackward(15) } label: {
                                    Image(systemName: "gobackward.15")
                                        .font(.system(size: 28, weight: .semibold))
                                        .foregroundStyle(.white)
                                }

                                Button { playerManager.togglePlayPause() } label: {
                                    Image(systemName: playerManager.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 40, weight: .bold))
                                        .foregroundStyle(.white)
                                }

                                Button { playerManager.skipForward(30) } label: {
                                    Image(systemName: "goforward.30")
                                        .font(.system(size: 28, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                            }

                            Spacer()

                            VStack(spacing: 6) {
                                CapsuleScrubber(
                                    progress: playerManager.progress,
                                    onScrubBegan: { playerManager.beginScrubbing(at: $0) },
                                    onScrubChanged: { playerManager.updateScrubbing(to: $0) },
                                    onScrubEnded: { playerManager.endScrubbing(at: $0) }
                                )
                                HStack {
                                    Text(PlayerTimeFormatter.formatElapsed(playerManager.displayedTime))
                                    Spacer()
                                    Text(PlayerTimeFormatter.formatRemaining(playerManager.remainingTime, forceLongFormat: true))
                                }
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.85))
                            }
                            .padding(.horizontal, 24)
                            .padding(.bottom, 26)
                        }
                        .background(
                            LinearGradient(
                                colors: [.black.opacity(0.55), .clear, .black.opacity(0.65)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                        )
                        .transition(.opacity)
                    }
                }
                .preferredColorScheme(.dark)
            }
        }
    }

    private func toggleControls() {
        hideTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            showControls.toggle()
        }
        if showControls {
            hideTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    showControls = false
                }
            }
        }
    }
}

private struct NativeFullscreenAVPlayerController: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = false
        controller.showsPlaybackControls = true
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }
}
