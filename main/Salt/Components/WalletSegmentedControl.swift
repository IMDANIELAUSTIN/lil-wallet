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
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selectedTab: WalletTab
    var onSelect: (WalletTab) -> Void

    @Namespace private var tabNamespace

    var body: some View {
        HStack(spacing: 10) {
            ForEach(WalletTab.allCases) { tab in
                let isSelected = selectedTab == tab

                Button {
                    if reduceMotion {
                        selectedTab = tab
                    } else {
                        OrchardMotion.perform(.selection, animation: .spring(duration: 0.3, bounce: 0)) {
                            selectedTab = tab
                        }
                    }
                    onSelect(tab)
                } label: {
                    VStack(spacing: 3) {
                        if tab == .qrCode {
                            Image(systemName: "qrcode")
                                .font(.system(size: 20, weight: .semibold))
                        } else {
                            Text(tab.rawValue)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                        }

                        if isSelected && differentiateWithoutColor {
                            Capsule(style: .continuous)
                                .fill(textColor(for: true))
                                .frame(width: 18, height: 2.5)
                        }
                    }
                    .foregroundStyle(textColor(for: isSelected))
                    .padding(.vertical, isSelected && differentiateWithoutColor ? 17 : 20)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .contentShape(Capsule(style: .continuous))
                    .background {
                        ZStack {
                            Capsule(style: .continuous)
                                .fill(unselectedFill)

                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(selectedFill)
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
                    .overlay {
                        if colorSchemeContrast == .increased || (isSelected && differentiateWithoutColor) || reduceTransparency {
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    SaltAccessiblePalette.borderColor(
                                        scheme: colorScheme,
                                        contrast: colorSchemeContrast,
                                        emphasized: isSelected && (colorSchemeContrast == .increased || differentiateWithoutColor)
                                    ),
                                    lineWidth: SaltAccessiblePalette.borderWidth(
                                        contrast: colorSchemeContrast,
                                        emphasized: isSelected && (colorSchemeContrast == .increased || differentiateWithoutColor)
                                    )
                                )
                        }
                    }
                    .clipShape(Capsule(style: .continuous))
                    .modifier(OptionalGlassCapsuleModifier(useGlass: !reduceTransparency))
                }
                .buttonStyle(TactileButtonStyle(isStatic: false, haptic: nil))
                .accessibilityLabel(tab == .qrCode ? "Receive by QR code" : tab.rawValue)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0), value: selectedTab)
    }

    private var unselectedFill: Color {
        if reduceTransparency || colorSchemeContrast == .increased {
            return colorScheme == .dark
                ? Color(uiColor: .secondarySystemGroupedBackground)
                : Color(uiColor: .secondarySystemGroupedBackground)
        }
        return Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04)
    }

    private var selectedFill: Color {
        if reduceTransparency || colorSchemeContrast == .increased {
            return colorScheme == .dark
                ? Color(uiColor: .tertiarySystemGroupedBackground)
                : Color.white
        }
        return colorScheme == .dark ? Color.white.opacity(0.20) : Color.white
    }

    private func textColor(for isSelected: Bool) -> Color {
        let base = colorScheme == .dark ? OrchardDesign.Colors.offWhite : OrchardDesign.Colors.buttonSymbol
        if isSelected || colorSchemeContrast == .increased {
            return base
        } else {
            return base.opacity(colorScheme == .dark ? 0.80 : 0.78)
        }
    }
}

private struct OptionalGlassCapsuleModifier: ViewModifier {
    let useGlass: Bool

    func body(content: Content) -> some View {
        if useGlass {
            content.glassEffect(.clear.interactive(), in: Capsule(style: .continuous))
        } else {
            content
        }
    }
}
