//
//  MediaEngineSettingsView.swift
//  Salt
//
//  Diagnostics and configuration screen for Salt's Apple Silicon VideoToolbox
//  hardware decoders, FFmpeg 9.0.2 LGPL v3.0 build, Dolby DAA SDK drop-in slot,
//  AV2 (AVM) adapter, and Media Vault storage management.
//

import SwiftUI
import SaltMediaCore

struct MediaEngineSettingsView: View {
    @EnvironmentObject var archiveStore: MediaArchiveStore
    @EnvironmentObject var mediaPlayer: MediaPlayerManager
    @EnvironmentObject var appearance: Appearance

    private let hwReport = HardwareCodecCapabilityReport.probeCurrentDevice()

    var body: some View {
        let appFont = appearance.getAppFont()

        Form {
            Section {
                capabilityRow("AVC (H.264)", supported: hwReport.h264Hardware, fallback: "VideoToolbox HW")
                capabilityRow("HEVC (H.265)", supported: hwReport.hevcHardware, fallback: "VideoToolbox HW")
                capabilityRow("Dynamic HDR HEVC", supported: hwReport.dolbyVisionHEVCHardware, fallback: "VideoToolbox + EDR")
                capabilityRow("VP9", supported: hwReport.vp9Hardware, fallback: "ARM64 NEON libvpx")
                capabilityRow("AV1", supported: hwReport.av1Hardware, fallback: "ARM64 NEON dav1d")
                capabilityRow("VVC (H.266)", supported: hwReport.vvcHardware, fallback: "FFmpeg 9 ARM64 NEON + VVenC")
                capabilityRow("AV2 (AOMedia)", supported: AVMRuntimeRegistrar.isAVMCompiled, fallback: "Pluggable Standby Adapter")
            } header: {
                Text("Apple Silicon Codec Capabilities")
            } footer: {
                Text("Hardware codecs decode directly on Apple Silicon's Media Engine via VideoToolbox. Unsupported silicon codecs automatically run on multi-threaded ARM64 NEON with GPU Metal/CoreVideo display compositing.")
            }

            Section {
                LabeledContent("FFmpeg Core", value: SaltMediaEngineInfo.ffmpegVersion)
                LabeledContent("License", value: "LGPL v3.0 (Dynamic XCFrameworks)")
                LabeledContent("AV2 Adapter", value: AVMRuntimeRegistrar.isAVMCompiled ? "AVM v1.0.0 Active" : "Pluggable Standby")
                Toggle("Always Prefer FFmpeg Engine", isOn: $mediaPlayer.preferFFmpegEngine)
                NavigationLink("FFmpeg Legal, Licenses & Relinking") {
                    FFmpegLegalView()
                        .environmentObject(appearance)
                }
            } header: {
                Text("FFmpeg 9 Engine")
            }

            Section {
                LabeledContent("Dynamic HDR", value: "System-managed playback")
                LabeledContent("Spatial Audio", value: "System-managed playback")
            } header: {
                Text("HDR & Spatial Audio")
            } footer: {
                Text("Playback is provided by Apple system frameworks and depends on the media format, device, and connected output route.")
            }

            Section {
                LabeledContent("Vault Items", value: "\(archiveStore.records.count)")
                LabeledContent("Archived Copies", value: "\(archiveStore.archivedCount)")
                LabeledContent("On-Device Storage", value: archiveStore.formattedTotalStorage)
                Button("Clear Non-Archived Cache", role: .destructive) {
                    archiveStore.clearNonArchivedCache()
                }
            } header: {
                Text("Media Archive Vault")
            }

            let codecs = SaltMediaEngineInfo.availableFFmpegCodecs
            if !codecs.isEmpty {
                Section("Compiled FFmpeg Codecs") {
                    ForEach(codecs, id: \.self) { entry in
                        Text(entry)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Media Engine & Codecs")
        .navigationBarTitleDisplayMode(.inline)
        .fontDesign(appFont)
    }

    private func capabilityRow(_ title: String, supported: Bool, fallback: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(supported ? "Hardware HW" : fallback)
                .font(.caption.weight(.semibold))
                .foregroundStyle(supported ? .green : .secondary)
        }
    }
}
