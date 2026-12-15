//
//  SaltQRScannerView.swift
//  Salt
//
//  Universal live QR camera scanner for iPhone & iPad transfers, paired with Orchard's corner brackets.
//

import SwiftUI
#if os(iOS)
import UIKit
@preconcurrency import AVFoundation

enum ScannerCameraState: Equatable, Sendable {
    case ready
    case permissionRequired
    case unavailable
    case failed(String)
}

/// Four L-shaped corner brackets — copied 1:1 from Orchard's WalletView.
struct ScannerCornerBrackets: Shape {
    var armLength: CGFloat = 28
    var cornerRadius: CGFloat = 28

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = min(cornerRadius, min(rect.width, rect.height) / 2)
        let arm = max(0, min(armLength, min(rect.width, rect.height) / 2 - r))

        // Top-leading
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + r + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addRelativeArc(
            center: CGPoint(x: rect.minX + r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(180),
            delta: .degrees(90)
        )
        path.addLine(to: CGPoint(x: rect.minX + r + arm, y: rect.minY))

        // Top-trailing
        path.move(to: CGPoint(x: rect.maxX - r - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addRelativeArc(
            center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(270),
            delta: .degrees(90)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + r + arm))

        // Bottom-trailing
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - r - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addRelativeArc(
            center: CGPoint(x: rect.maxX - r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(0),
            delta: .degrees(90)
        )
        path.addLine(to: CGPoint(x: rect.maxX - r - arm, y: rect.maxY))

        // Bottom-leading
        path.move(to: CGPoint(x: rect.minX + r + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addRelativeArc(
            center: CGPoint(x: rect.minX + r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(90),
            delta: .degrees(90)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r - arm))

        return path
    }
}

struct SaltQRScannerView: UIViewControllerRepresentable {
    var isPaused: Bool = false
    var onDecodedPayload: @MainActor (String) -> Void
    var onCameraStateChange: @MainActor (ScannerCameraState) -> Void = { _ in }

    func makeUIViewController(context: Context) -> ScannerViewController {
        let controller = ScannerViewController()
        controller.onDecodedPayload = onDecodedPayload
        controller.onCameraStateChange = onCameraStateChange
        controller.setScanningPaused(isPaused)
        return controller
    }

    func updateUIViewController(_ uiViewController: ScannerViewController, context: Context) {
        uiViewController.onDecodedPayload = onDecodedPayload
        uiViewController.onCameraStateChange = onCameraStateChange
        uiViewController.setScanningPaused(isPaused)
    }

    @MainActor
    final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onDecodedPayload: (@MainActor (String) -> Void)?
        var onCameraStateChange: (@MainActor (ScannerCameraState) -> Void)?

        private let captureSession = AVCaptureSession()
        private let metadataOutput = AVCaptureMetadataOutput()
        private let sessionQueue = DispatchQueue(label: "com.salt.qr.scanner")
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var isConfigured = false
        private var isPaused = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            checkAuthorizationAndSetup()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            previewLayer?.frame = view.bounds
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            if isConfigured && !isPaused {
                startSessionIfNeeded()
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            stopSessionIfNeeded()
        }

        func setScanningPaused(_ paused: Bool) {
            guard isPaused != paused else { return }
            isPaused = paused
            guard isConfigured else { return }
            if paused {
                stopSessionIfNeeded()
            } else {
                startSessionIfNeeded()
            }
        }

        private func checkAuthorizationAndSetup() {
            guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil else {
                onCameraStateChange?(.unavailable)
                return
            }

            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                configureCamera()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if granted {
                            self.configureCamera()
                        } else {
                            self.onCameraStateChange?(.permissionRequired)
                        }
                    }
                }
            case .denied, .restricted:
                onCameraStateChange?(.permissionRequired)
            @unknown default:
                onCameraStateChange?(.unavailable)
            }
        }

        private func configureCamera() {
            guard !isConfigured else { return }
            guard let videoDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                onCameraStateChange?(.unavailable)
                return
            }

            do {
                let videoInput = try AVCaptureDeviceInput(device: videoDevice)
                captureSession.beginConfiguration()
                if captureSession.canAddInput(videoInput) {
                    captureSession.addInput(videoInput)
                }
                if captureSession.canAddOutput(metadataOutput) {
                    captureSession.addOutput(metadataOutput)
                    metadataOutput.setMetadataObjectsDelegate(self, queue: .main)
                    if metadataOutput.availableMetadataObjectTypes.contains(.qr) {
                        metadataOutput.metadataObjectTypes = [.qr]
                    }
                }
                captureSession.commitConfiguration()

                let layer = AVCaptureVideoPreviewLayer(session: captureSession)
                layer.frame = view.bounds
                layer.videoGravity = .resizeAspectFill
                view.layer.insertSublayer(layer, at: 0)
                previewLayer = layer
                isConfigured = true
                onCameraStateChange?(.ready)

                if !isPaused {
                    startSessionIfNeeded()
                }
            } catch {
                captureSession.commitConfiguration()
                onCameraStateChange?(.failed(error.localizedDescription))
            }
        }

        private func startSessionIfNeeded() {
            let session = captureSession
            sessionQueue.async {
                if !session.isRunning {
                    session.startRunning()
                }
            }
        }

        private func stopSessionIfNeeded() {
            let session = captureSession
            sessionQueue.async {
                if session.isRunning {
                    session.stopRunning()
                }
            }
        }

        nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let readableObject = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  readableObject.type == .qr,
                  let payload = readableObject.stringValue,
                  !payload.isEmpty else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self, !self.isPaused else { return }
                self.onDecodedPayload?(payload)
            }
        }
    }
}
#endif
