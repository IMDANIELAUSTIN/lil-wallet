//
//  MeshDiagnosticsView.swift
//  Salt
//
//  Developer diagnostics screen surfacing real-time `OrchardMesh` telemetry:
//  route selection reasons, exclusion reasons, per-transport p50/p95 latency &
//  EWMA reliability, mailbox & encrypted delivery ledger counts, and ACK totals.
//

import SwiftUI
import OrchardMesh

struct MeshDiagnosticsView: View {
    @EnvironmentObject private var appearance: Appearance

    @State private var mesh = SaltMeshCoordinator.shared
    @State private var snapshot: MeshDiagnosticsSnapshot?
    @State private var simulatedDecision: TransportScoringEngine.RouteDecision?

    var body: some View {
        let appFont = appearance.getAppFont()

        List {
            if let current = snapshot {
                Section("Live Network Summary") {
                    metricRow("Namespace", value: current.appNamespace, appFont: appFont)
                    metricRow("Participation Mode", value: current.participationMode.title, appFont: appFont)
                    metricRow("Connected Nearby Peers", value: "\(current.connectedPeerCount)", appFont: appFont)
                    metricRow("Live Nostr Relays", value: "\(current.liveNostrRelayCount)", appFont: appFont)
                    metricRow("Relayed Packets", value: "\(current.relayedPacketsTotal)", appFont: appFont)
                    metricRow("Authenticated ACKs", value: "\(current.confirmedAckCount)", appFont: appFont)
                    metricRow("Mailbox (Own / Relayed)", value: "\(current.mailboxOwnCount) / \(current.mailboxRelayedCount)", appFont: appFont)
                }

                Section("Durable OMDS1 Delivery Ledger") {
                    metricRow("Queued / Sending", value: "\(current.ledgerCounts.queued) / \(current.ledgerCounts.sending)", appFont: appFont)
                    metricRow("Sent / Delivered", value: "\(current.ledgerCounts.sent) / \(current.ledgerCounts.delivered)", appFont: appFont)
                    metricRow("Delayed / Failed", value: "\(current.ledgerCounts.delayed) / \(current.ledgerCounts.failed)", appFont: appFont)
                    metricRow("Retryable Inbound Queue", value: "\(current.ledgerCounts.retryableInbound)", appFont: appFont)
                }

                Section("Transport Performance Profiles") {
                    ForEach(current.transportProfiles, id: \.kind) { profile in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(profile.kind.displayName)
                                    .font(.system(.subheadline, design: appFont).weight(.semibold))
                                Spacer()
                                Text(String(format: "%.0f%% rel", profile.ewmaReliability * 100))
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Text(String(
                                format: "p50: %.0f ms · p95: %.0f ms · hops: %.1f · battery: %.0f%%",
                                profile.medianLatencyMs,
                                profile.p95LatencyMs,
                                profile.averageHopCount,
                                profile.batteryImpact * 100
                            ))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section("Route Evaluation & Exclusion Reasons") {
                    Button {
                        simulatedDecision = mesh.runDiagnosticRouteSimulation()
                        Task { self.snapshot = await mesh.captureDiagnosticsSnapshot() }
                    } label: {
                        Label("Run Live Route Evaluation", systemImage: "play.circle.fill")
                            .font(.system(.subheadline, design: appFont).weight(.semibold))
                    }

                    if let decision = simulatedDecision ?? current.recentRouteDecisions.first {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Primary: \(decision.primary?.displayName ?? "None (Queued)")")
                                .font(.system(.subheadline, design: appFont).weight(.semibold))
                            Text(decision.summaryReason)
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(.secondary)

                            ForEach(decision.rankedScores) { card in
                                Text(String(
                                    format: "✓ %@ — score %.2f (p50 %.0fms)",
                                    card.transport.displayName,
                                    card.totalScore,
                                    card.medianLatencyMs
                                ))
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.green)
                            }

                            ForEach(decision.excludedReasons.sorted(by: { $0.key.rawValue < $1.key.rawValue }), id: \.key) { kind, reason in
                                Text("✕ \(kind.displayName): \(reason)")
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } else {
                ProgressView("Capturing OrchardMesh telemetry…")
            }
        }
        .navigationTitle("Mesh Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { snapshot = await mesh.captureDiagnosticsSnapshot() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .task {
            snapshot = await mesh.captureDiagnosticsSnapshot()
        }
    }

    @ViewBuilder
    private func metricRow(_ title: String, value: String, appFont: Font.Design) -> some View {
        HStack {
            Text(title)
                .font(.system(.body, design: appFont))
            Spacer()
            Text(value)
                .font(.system(.subheadline, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }
}
