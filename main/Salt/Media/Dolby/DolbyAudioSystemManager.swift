//
//  DolbyAudioSystemManager.swift
//  Salt
//
//  Monitors iOS AVAudioSession output routes and spatial audio capabilities
//  per Dolby DAAPlay specifications so Dolby AC-4 virtualization dynamically
//  switches between Headphones, Built-in Speakers, and non-virtualized fallback.
//

import Foundation
import AVFoundation
import Combine

@MainActor
final class DolbyAudioSystemManager: ObservableObject {
    static let shared = DolbyAudioSystemManager()

    @Published private(set) var endpoint: DolbyAudioEndpoint = .builtInSpeakers
    @Published private(set) var headphonesConnected: Bool = false
    @Published private(set) var outputPortName: String = ""
    @Published private(set) var outputPortType: AVAudioSession.Port = .builtInSpeaker
    @Published private(set) var isOSSpatialAudioEnabled: Bool = false
    @Published private(set) var isEndpointSupportedForBinaural: Bool = true

    private var routeObserver: NSObjectProtocol?
    private var spatialObserver: NSObjectProtocol?

    private init() {
        refreshCurrentRoute()
        installObservers()
    }

    private func installObservers() {
        let nc = NotificationCenter.default
        routeObserver = nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshCurrentRoute()
            }
        }

        spatialObserver = nc.addObserver(
            forName: AVAudioSession.spatialPlaybackCapabilitiesChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshCurrentRoute()
            }
        }
    }

    func refreshCurrentRoute() {
        let route = AVAudioSession.sharedInstance().currentRoute
        guard let primaryOutput = route.outputs.first else {
            endpoint = .builtInSpeakers
            headphonesConnected = false
            isEndpointSupportedForBinaural = true
            return
        }

        outputPortName = primaryOutput.portName
        outputPortType = primaryOutput.portType
        isOSSpatialAudioEnabled = primaryOutput.isSpatialAudioEnabled

        let headphonePorts: Set<AVAudioSession.Port> = [
            .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio
        ]
        let isHeadphones = headphonePorts.contains(primaryOutput.portType)
        let isBuiltInSpeaker = primaryOutput.portType == .builtInSpeaker
        let channelCount = primaryOutput.channels?.count ?? 2
        let isStereo = channelCount <= 2

        headphonesConnected = isHeadphones

        if isHeadphones && isStereo {
            endpoint = .headphones
            isEndpointSupportedForBinaural = true
        } else if isBuiltInSpeaker {
            endpoint = .builtInSpeakers
            isEndpointSupportedForBinaural = true
        } else {
            // AirPlay / HDMI / multi-channel external receivers should not receive double-virtualized binaural stereo
            endpoint = .unsupportedExternal
            isEndpointSupportedForBinaural = false
        }
    }
}
