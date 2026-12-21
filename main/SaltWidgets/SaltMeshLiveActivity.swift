import ActivityKit
import OrchardMesh
import SwiftUI
import WidgetKit

/// iOS 26+ Live Activity rendering Salt's opt-in Extended Mesh Mode on the Lock Screen
/// and Dynamic Island. Keeping an active Live Activity while Extended Mesh Mode is enabled
/// grants foreground-equivalent Core Bluetooth background privileges on iOS 26+.
struct SaltMeshLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MeshLiveActivityAttributes.self) { context in
            lockScreenBanner(context: context)
                .activityBackgroundTint(Color.black.opacity(0.88))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let hasPeers = context.state.connectedPeers > 0
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .foregroundStyle(hasPeers ? Color.green : Color.orange)
                        Text(context.attributes.appDisplayName)
                            .font(.subheadline.weight(.semibold))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.sessionStartedAt, style: .timer)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 14) {
                        metricPill(label: "Peers", value: "\(context.state.connectedPeers)", icon: "person.2.wave.2")
                        metricPill(label: "Relayed", value: "\(context.state.relayedPackets)", icon: "arrow.triangle.2.circlepath")
                        Spacer(minLength: 4)
                        Text(context.state.activeTransportsSummary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .foregroundStyle(hasPeers ? Color.green : Color.orange)
            } compactTrailing: {
                Text("\(context.state.connectedPeers)")
                    .font(.caption.monospacedDigit().weight(.semibold))
            } minimal: {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .foregroundStyle(hasPeers ? Color.green : Color.orange)
            }
        }
    }

    @ViewBuilder
    private func lockScreenBanner(context: ActivityViewContext<MeshLiveActivityAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("\(context.attributes.appDisplayName) Extended Mesh", systemImage: "dot.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(context.attributes.sessionStartedAt, style: .timer)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
            }

            HStack(spacing: 16) {
                metricPill(label: "Peers", value: "\(context.state.connectedPeers)", icon: "person.2.wave.2")
                metricPill(label: "Relayed", value: "\(context.state.relayedPackets)", icon: "arrow.triangle.2.circlepath")
                Spacer()
                Text(context.state.modeTitle)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.14), in: Capsule())
                    .foregroundStyle(.white)
            }

            HStack {
                Text(context.state.activeTransportsSummary)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
                Spacer()
                if context.state.isInternetBridgeActive {
                    Text("Bridge On")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func metricPill(label: String, value: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(.green)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}
