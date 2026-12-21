//
//  MediaInspectorSheet.swift
//  Salt
//
//  Advanced Now Playing Inspector drawer:
//  - Audio & Subtitle Track switching
//  - Aspect Ratio & Playback Engine selection
//  - System audio route details
//  - Live Stats for Nerds (VideoToolbox HW vs ARM64 NEON, HDR metadata, Bitrate)
//

import SwiftUI

struct MediaInspectorSheet: View {
    @EnvironmentObject var playerManager: MediaPlayerManager
    @EnvironmentObject var transcodeManager: MediaTranscodeManager
    @EnvironmentObject var appearance: Appearance
    @Environment(\.dismiss) private var dismiss

    @State private var showTranscodeSheet = false

    var body: some View {
        let appFont = appearance.getAppFont()
        let telemetry = playerManager.telemetry

        NavigationStack {
            List {
                // MARK: - Audio & Subtitle Track Selection
                if !playerManager.audioTracks.isEmpty {
                    Section("Audio Tracks") {
                        ForEach(playerManager.audioTracks) { track in
                            Button {
                                OrchardMotion.HapticStyle.selection.fire()
                                playerManager.selectAudioTrack(streamIndex: track.streamIndex)
                            } label: {
                                HStack {
                                    Text(track.displayLabel)
                                        .font(.system(.body, design: appFont))
                                        .foregroundStyle(Color.appPrimary)
                                    Spacer()
                                    if playerManager.selectedAudioTrackIndex == track.streamIndex {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(appearance.getAppColor())
                                            .fontWeight(.bold)
                                    }
                                }
                            }
                        }
                    }
                }

                if !playerManager.subtitleTracks.isEmpty {
                    Section("Subtitles") {
                        Button {
                            playerManager.selectSubtitleTrack(streamIndex: nil)
                        } label: {
                            HStack {
                                Text("Off")
                                    .foregroundStyle(Color.appPrimary)
                                Spacer()
                                if playerManager.selectedSubtitleTrackIndex < 0 {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(appearance.getAppColor())
                                        .fontWeight(.bold)
                                }
                            }
                        }

                        ForEach(playerManager.subtitleTracks) { track in
                            Button {
                                OrchardMotion.HapticStyle.selection.fire()
                                playerManager.selectSubtitleTrack(streamIndex: track.streamIndex)
                            } label: {
                                HStack {
                                    Text(track.displayLabel)
                                        .foregroundStyle(Color.appPrimary)
                                    Spacer()
                                    if playerManager.selectedSubtitleTrackIndex == track.streamIndex {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(appearance.getAppColor())
                                            .fontWeight(.bold)
                                    }
                                }
                            }
                        }
                    }
                }

                // MARK: - Video Display & Engine
                Section("Video & Decoder") {
                    Picker("Aspect Ratio", selection: $playerManager.aspectMode) {
                        ForEach(VideoAspectMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    Toggle("Prefer FFmpeg Engine", isOn: $playerManager.preferFFmpegEngine)
                }

                Section("System Audio") {
                    infoRow("Output Endpoint", value: playerManager.dolbyAudioSystem.endpoint.rawValue)
                    infoRow("Audio Port", value: playerManager.dolbyAudioSystem.outputPortName.isEmpty ? "System Default" : playerManager.dolbyAudioSystem.outputPortName)
                    infoRow("OS Spatial Audio", value: playerManager.dolbyAudioSystem.isOSSpatialAudioEnabled ? "Active" : "Off")
                }

                // MARK: - Live Technical Stats for Nerds
                Section("Stats for Nerds") {
                    infoRow("Playback Backend", value: telemetry.activeBackendName)
                    infoRow("Video Decoder", value: telemetry.videoDecoderLabel)
                    infoRow("Decode Path", value: telemetry.isHardwareVideoDecode ? "Apple Silicon Hardware" : "ARM64 NEON / Software")
                    infoRow("Dynamic Range / HDR", value: telemetry.hdrActiveLabel)
                    infoRow("Dynamic HDR Metadata", value: telemetry.dolbyVisionRPUActive ? "Present" : "None")
                    infoRow("Audio Decoder", value: telemetry.audioDecoderLabel)
                    infoRow("Audio Output", value: "\(telemetry.audioSampleRateHz) Hz · \(telemetry.audioChannels)ch")
                    if telemetry.currentFPS > 0 {
                        infoRow("Frame Rate", value: String(format: "%.2f fps", telemetry.currentFPS))
                    }
                    if telemetry.videoBitrateKbps > 0 {
                        infoRow("Bitrate", value: String(format: "%.0f kbps", telemetry.videoBitrateKbps))
                    }
                }

                // MARK: - On-Device Encode / Archive Action
                if playerManager.currentItem != nil {
                    Section {
                        Button {
                            showTranscodeSheet = true
                        } label: {
                            Label("Encode / Archive This Media", systemImage: "cpu")
                                .font(.system(.body, design: appFont).weight(.semibold))
                                .foregroundStyle(appearance.getAppColor())
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Media Inspector")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(.body, design: appFont).weight(.semibold))
                }
            }
            .sheet(isPresented: $showTranscodeSheet) {
                if let item = playerManager.currentItem {
                    MediaTranscodeSheet(
                        sourceURL: item.streamURL,
                        sourceTitle: item.title,
                        sourceDuration: playerManager.effectiveDuration,
                        sourceMetadata: playerManager.activeTechnicalMetadata
                    )
                    .environmentObject(transcodeManager)
                    .environmentObject(appearance)
                }
            }
        }
        .fontDesign(appFont)
    }

    private func infoRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(Color.appPrimary)
            Spacer()
            Text(value)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}
