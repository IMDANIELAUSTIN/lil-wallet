//
//  WalletSegmentedControl.swift
//  Salt
//
//  1:1 port of Orchard's WalletTab and WalletSegmentedControl.
//

import SwiftUI

/// The three primary wallet actions surfaced beneath the Home balance header.
enum WalletTab: String, CaseIterable, Identifiable, Codable, Sendable {
    case pay = "Pay"
    case qrCode = "qrcode"
    case receive = "Receive"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .pay:
            return "qrcode.viewfinder"
        case .qrCode:
            return "qrcode"
        case .receive:
            return "bitcoinsign.arrow.trianglehead.counterclockwise.rotate.90"
        }
    }
}

struct WalletSegmentedControl: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selectedTab: WalletTab
    var onSelect: (WalletTab) -> Void

    @Namespace private var tabNamespace

    var body: some View {
        HStack(spacing: 10) {
            ForEach(WalletTab.allCases) { tab in
                let isSelected = selectedTab == tab

                Button {
                    OrchardMotion.perform(.selection, animation: .spring(duration: 0.3, bounce: 0)) {
                        selectedTab = tab
                    }
                    onSelect(tab)
                } label: {
                    Group {
                        if tab == .qrCode {
                            Image(systemName: "qrcode")
                                .font(.system(size: 20, weight: .semibold))
                        } else {
                            Text(tab.rawValue)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(textColor(for: isSelected))
                    .padding(.vertical, 20)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .contentShape(Capsule(style: .continuous))
                    .background {
                        ZStack {
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04))

                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.20) : Color.white)
                                    .shadow(
                                        color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.08),
                                        radius: 3,
                                        x: 0,
                                        y: 1
                                    )
                                    .matchedGeometryEffect(id: "activeWalletTabIndicator", in: tabNamespace)
                            }
                        }
                    }
                    .clipShape(Capsule(style: .continuous))
                    .glassEffect(.clear.interactive(), in: Capsule(style: .continuous))
                }
                .buttonStyle(TactileButtonStyle(isStatic: false, haptic: nil))
                .accessibilityLabel(tab == .qrCode ? "Receive by QR code" : tab.rawValue)
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0), value: selectedTab)
    }

    private func textColor(for isSelected: Bool) -> Color {
        let base = colorScheme == .dark ? OrchardDesign.Colors.offWhite : OrchardDesign.Colors.buttonSymbol
        if isSelected {
            return base
        } else {
            return base.opacity(colorScheme == .dark ? 0.65 : 0.55)
        }
    }
}
