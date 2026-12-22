//
//  MeshNetworkSettingsView.swift
//  Salt
//
//  Opt-in controls for Salt's shared cross-app `OrchardMesh` networking layer:
//  participation modes (including iOS 26+ Extended Live Activity), independent
//  Bluetooth relaying vs internet gateway bridging toggles, 9-mode routing policy,
//  revocable blind wake ID management, and link to Mesh Diagnostics.
//

import SwiftUI
import OrchardMesh

struct MeshNetworkSettingsView: View {
    @EnvironmentObject private var appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var mesh = SaltMeshCoordinator.shared
    @State private var isRotatingWake = false

    var body: some View {
        let appFont = appearance.getAppFont()

        Form {
            Section {
                Picker("Participation Mode", selection: Binding(
                    get: { mesh.participationMode },
                    set: { mesh.setParticipationMode($0) }
                )) {
                    ForEach(MeshParticipationMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.icon)
                            .tag(mode)
                    }
                }
                .font(.system(.body, design: appFont))

                VStack(alignment: .leading, spacing: 6) {
                    Text(mesh.participationMode.subtitle)
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)

                    if mesh.participationMode == .extendedLiveActivity {
                        Label(
                            mesh.isLiveActivityRunning
                                ? "Live Activity Active — Extended iOS 26+ Bluetooth privileges enabled"
                                : "Enable Live Activities in iOS Settings for extended background Bluetooth mesh.",
                            systemImage: mesh.isLiveActivityRunning ? "checkmark.circle.fill" : "info.circle"
                        )
                        .font(.system(.caption2, design: appFont).weight(.semibold))
                        .foregroundStyle(
                            mesh.isLiveActivityRunning
                                ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                                : SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast)
                        )
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("Cross-App Bluetooth Mesh (Opt-In)")
            } footer: {
                Text("Participation defaults to Disabled. When opted in, Salt shares the OrchardMesh BLE wire protocol with nearby Salt and Orchard devices while keeping identities, keys, and wallets strictly isolated.")
            }

            Section {
                Toggle("Relay Nearby Bluetooth Packets", isOn: Binding(
                    get: { mesh.consentPolicy.allowBluetoothRelaying },
                    set: { mesh.setAllowBluetoothRelaying($0) }
                ))
                .font(.system(.body, design: appFont))
                .disabled(mesh.participationMode == .disabled)

                Toggle("Internet Gateway Bridging", isOn: Binding(
                    get: { mesh.consentPolicy.allowInternetGatewayBridging },
                    set: { mesh.setAllowInternetGatewayBridging($0) }
                ))
                .font(.system(.body, design: appFont))
                .disabled(mesh.participationMode == .disabled || mesh.participationMode == .offlineOnly)

                Toggle("Zero-Knowledge Blind Push Wakes", isOn: Binding(
                    get: { mesh.consentPolicy.allowBlindWakeNotifications },
                    set: { mesh.setAllowBlindWakeNotifications($0) }
                ))
                .font(.system(.body, design: appFont))
            } header: {
                Text("Independent Consent Controls")
            } footer: {
                Text("Bluetooth relaying and internet gateway bridging are strictly independent. Helping nearby Bluetooth devices never turns your iPhone into an internet gateway for strangers unless you separately opt into Internet Gateway Bridging.")
            }

            Section {
                Picker("Default Route Policy", selection: Binding(
                    get: { mesh.routingPolicy },
                    set: { mesh.setRoutingPolicy($0) }
                )) {
                    ForEach(ContactTransport.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
                .font(.system(.body, design: appFont))

                Text(mesh.routingPolicy.detail)
                    .font(.system(.caption, design: appFont))
                    .foregroundStyle(.secondary)
            } header: {
                Text("Adaptive Router Policy (9 Modes)")
            }

            Section {
                HStack {
                    Text("Mesh Node ID")
                        .font(.system(.body, design: appFont))
                    Spacer()
                    Text(mesh.localMeshNodeID.isEmpty ? "Initializing…" : String(mesh.localMeshNodeID.prefix(16)) + "…")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Text("Blind Wake ID")
                        .font(.system(.body, design: appFont))
                    Spacer()
                    Text(mesh.wakeIDHex.isEmpty ? "—" : String(mesh.wakeIDHex.prefix(12)) + "…")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Button {
                    isRotatingWake = true
                    Task {
                        await mesh.rotateAndRevokeWakeID()
                        isRotatingWake = false
                    }
                } label: {
                    Label(
                        isRotatingWake ? "Rotating Wake Handle…" : "Rotate & Revoke Blind Wake ID",
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                    .font(.system(.body, design: appFont))
                }
                .disabled(isRotatingWake)
            } header: {
                Text("Isolated Identity & Blind Wake Handle")
            } footer: {
                Text("Salt Mesh uses an isolated Ed25519/X25519 keypair stored separately from your Bitcoin, Ethereum, and Cashu wallet seeds. Blind wake pushes carry zero message bodies or contact metadata.")
            }

            Section {
                NavigationLink {
                    MeshDiagnosticsView()
                        .environmentObject(appearance)
                } label: {
                    HStack {
                        Label("Developer Mesh Diagnostics", systemImage: "stethoscope")
                            .font(.system(.body, design: appFont))
                        Spacer()
                        Text("\(mesh.connectedPeerCount) peers")
                            .font(.system(.caption, design: appFont).weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Observability")
            }
        }
        .navigationTitle("Mesh & Resilient Networking")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await mesh.bootstrapIfNeeded()
        }
    }
}
