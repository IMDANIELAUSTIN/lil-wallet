//
//  MediaTranscodeSheet.swift
//  Salt
//
//  Interactive on-device hardware & software encoder/transcoder/archiver UI
//  supporting MP4, MOV, MKV, WebM, AVC (HW), HEVC 10-bit HDR (HW), AV1 (SVT-AV1),
//  VP9, VVC (VVenC), Lossless Archival Remux, and optional AV2 (AVM).
//

import SwiftUI

struct MediaTranscodeSheet: View {
    let sourceURL: URL
    let sourceTitle: String
    let sourceDuration: TimeInterval
    let sourceMetadata: MediaTechnicalMetadata?

    @EnvironmentObject var transcodeManager: MediaTranscodeManager
    @EnvironmentObject var appearance: Appearance
    @Environment(\.dismiss) private var dismiss

    @State private var container: TranscodeTargetContainer = .mp4
    @State private var videoCodec: TranscodeTargetVideoCodec = .hevcHardware10Bit
    @State private var audioCodec: TranscodeTargetAudioCodec = .copy
    @State private var quality: TranscodeQualityPreset = .balanced
    @State private var preserveHDR: Bool = true
    @State private var saveToVault: Bool = true

    var body: some View {
        let appFont = appearance.getAppFont()

        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(sourceTitle)
                            .font(.system(.headline, design: appFont))
                            .foregroundStyle(Color.appPrimary)
                        if let meta = sourceMetadata {
                            Text(meta.compactBadges.joined(separator: " · "))
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("Source Media")
                }

                Section {
                    Picker("Video Codec", selection: $videoCodec) {
                        ForEach(TranscodeTargetVideoCodec.allCases) { codec in
                            Text(codec.isAvailableOnThisBuild ? codec.rawValue : "\(codec.rawValue) (Not Compiled)")
                                .tag(codec)
                        }
                    }
                    .onChange(of: videoCodec) { _, newCodec in
                        container = newCodec.recommendedContainer
                        if container == .webm && audioCodec != .copy && audioCodec != .opus {
                            audioCodec = .opus
                        }
                    }

                    Picker("Container", selection: $container) {
                        ForEach(TranscodeTargetContainer.allCases) { c in
                            Text(c.rawValue).tag(c)
                        }
                    }

                    Picker("Audio", selection: $audioCodec) {
                        ForEach(TranscodeTargetAudioCodec.allCases) { a in
                            Text(a.rawValue).tag(a)
                        }
                    }

                    if videoCodec != .losslessCopy {
                        Picker("Quality", selection: $quality) {
                            ForEach(TranscodeQualityPreset.allCases) { q in
                                Text(q.rawValue).tag(q)
                            }
                        }
                        Toggle("Preserve 10-bit HDR / Color Metadata", isOn: $preserveHDR)
                    }

                    Toggle("Save Output to Archive Vault", isOn: $saveToVault)
                } header: {
                    Text("On-Device Encode Target")
                } footer: {
                    Text(encoderFootnote)
                        .font(.system(.caption, design: appFont))
                }

                Section {
                    Button {
                        let req = TranscodeRequest(
                            sourceURL: sourceURL,
                            sourceTitle: sourceTitle,
                            sourceDuration: sourceDuration,
                            container: container,
                            videoCodec: videoCodec,
                            audioCodec: audioCodec,
                            quality: quality,
                            preserveHDRMetadata: preserveHDR,
                            saveToArchiveVault: saveToVault
                        )
                        transcodeManager.startTranscode(req)
                    } label: {
                        HStack {
                            Spacer()
                            Image(systemName: videoCodec == .losslessCopy ? "archivebox.fill" : "cpu")
                            Text(videoCodec == .losslessCopy ? "Start Lossless Archive Remux" : "Start On-Device Encode")
                                .font(.system(.headline, design: appFont))
                            Spacer()
                        }
                    }
                    .disabled(!videoCodec.isAvailableOnThisBuild)
                }

                if !transcodeManager.jobs.isEmpty {
                    Section {
                        ForEach(transcodeManager.jobs) { job in
                            TranscodeJobRow(job: job) {
                                transcodeManager.cancelJob(job.id)
                            }
                        }
                    } header: {
                        HStack {
                            Text("Encoding Queue")
                            Spacer()
                            if transcodeManager.jobs.contains(where: { !$0.status.isActive }) {
                                Button("Clear Finished") {
                                    transcodeManager.removeFinishedJobs()
                                }
                                .font(.caption)
                                .textCase(nil)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Encode & Archive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(.body, design: appFont).weight(.semibold))
                }
            }
        }
        .fontDesign(appFont)
    }

    private var encoderFootnote: String {
        switch videoCodec {
        case .losslessCopy:
            return "Zero re-encoding: remuxes streams losslessly while preserving dynamic HDR and spatial-audio metadata, chapters, and original quality."
        case .avcHardware, .hevcHardware10Bit:
            return "Uses Apple Silicon VideoToolbox hardware encoding for maximum speed and low battery impact."
        case .av1SVT:
            return "Encodes on-device using SVT-AV1 (10-bit capable) on Apple Silicon performance cores with thermal-aware throttling."
        case .vp9:
            return "Encodes on-device using libvpx-vp9 with multi-row threading."
        case .vvc:
            return "Encodes next-gen H.266 / VVC on-device using Fraunhofer VVenC with ARM64 SIMD."
        case .av2Experimental:
            return videoCodec.isAvailableOnThisBuild
                ? "Experimental AOMedia AVM v1.0.0 software encoder enabled."
                : "AV2 encoder is in standby. Run `./Scripts/build-avm-ios.sh --enable` to compile AOMedia's experimental AVM library."
        }
    }
}

struct TranscodeJobRow: View {
    let job: TranscodeJob
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(job.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                statusBadge
            }

            Text(job.presetSummary)
                .font(.caption)
                .foregroundStyle(.secondary)

            if job.status == .running {
                ProgressView(value: job.progress)
                HStack {
                    Text("\(Int(job.progress * 100))%")
                    if job.fps > 0 {
                        Text("· \(Int(job.fps)) fps")
                    }
                    if job.speed > 0 {
                        Text(String(format: "· %.2fx", job.speed))
                    }
                    Spacer()
                    Button("Cancel", role: .destructive, action: onCancel)
                        .font(.caption.weight(.semibold))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            } else if case .failed(let message) = job.status {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch job.status {
        case .queued:
            Text("Queued").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
        case .running:
            Text("Encoding").font(.caption2.weight(.semibold)).foregroundStyle(.blue)
        case .completed:
            Label("Archived", systemImage: "checkmark.circle.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.green)
        case .cancelled:
            Text("Cancelled").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
        case .failed:
            Text("Failed").font(.caption2.weight(.semibold)).foregroundStyle(.red)
        }
    }
}
