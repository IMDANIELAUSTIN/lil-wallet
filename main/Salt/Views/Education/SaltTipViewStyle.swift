//
//  SaltTipViewStyle.swift
//  Salt
//
//  Custom TipViewStyle matching Apple's TipKit Figma Community design:
//  leading icon/symbol, bold title + secondary body, top-right circular close button,
//  and side-by-side full-capsule action pills with WCAG AA/AAA contrast.
//

import SwiftUI
import TipKit

struct SaltTipViewStyle: TipViewStyle {
    var appColor: AppColor = .blue
    var appFont: Font.Design = .rounded
    var isInlineCard: Bool = false
    var onClose: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        let content = VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .top, spacing: 12) {
                if let image = configuration.image {
                    image
                        .font(.system(size: 32, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(
                            SaltAccessiblePalette.accessibleAccentText(
                                for: appColor == .monochrome ? .blue : appColor,
                                scheme: colorScheme,
                                contrast: colorSchemeContrast
                            )
                        )
                        .frame(width: 44, height: 50, alignment: .center)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 4) {
                    configuration.title?
                        .font(.system(.headline, design: appFont).weight(.semibold))
                        .foregroundStyle(Color.appPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    configuration.message?
                        .font(.system(.subheadline, design: appFont))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 6)
            .padding(.trailing, 34)

            if !configuration.actions.isEmpty {
                HStack(spacing: 12) {
                    ForEach(Array(configuration.actions.enumerated()), id: \.element.id) { index, action in
                        tipActionButton(action: action, isPrimary: index == 0)
                    }
                }
            }
        }
        .padding(.top, 22)
        .padding(.bottom, 16)
        .padding(.horizontal, 16)
        .overlay(alignment: .topTrailing) {
            Button {
                configuration.tip.invalidate(reason: .tipClosed)
                onClose?()
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            reduceTransparency || colorSchemeContrast == .increased
                                ? Color(uiColor: .tertiarySystemFill)
                                : Color(uiColor: .secondarySystemFill)
                        )
                        .frame(width: 30, height: 30)
                        .overlay {
                            if colorSchemeContrast == .increased {
                                Circle()
                                    .strokeBorder(
                                        SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                                        lineWidth: 1
                                    )
                            }
                        }

                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            .padding(.trailing, 8)
            .accessibilityLabel("Dismiss tip")
        }

        if isInlineCard {
            content
                .saltAdaptiveMaterial(
                    .regularMaterial,
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous),
                    fallbackFill: Color(uiColor: .secondarySystemGroupedBackground)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.08), radius: 12, y: 4)
        } else {
            content
                .frame(minWidth: 280, maxWidth: 320)
        }
    }

    @ViewBuilder
    private func tipActionButton(action: Tips.Action, isPrimary: Bool) -> some View {
        let accentOption: AppColor = (appColor == .monochrome) ? .blue : appColor
        let accentInk = SaltAccessiblePalette.accessibleAccentText(
            for: accentOption,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )
        let accentTint = SaltAccessiblePalette.prominentFill(
            for: accentOption,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )

        let primaryFill: Color = (reduceTransparency || colorSchemeContrast == .increased)
            ? accentTint.opacity(colorScheme == .dark ? 0.24 : 0.14)
            : accentTint.opacity(colorScheme == .dark ? 0.20 : 0.12)

        let secondaryFill: Color = (reduceTransparency || colorSchemeContrast == .increased)
            ? Color(uiColor: .tertiarySystemGroupedBackground)
            : Color(uiColor: .tertiarySystemFill)

        Button {
            action.handler()
        } label: {
            action.label()
                .font(.system(.body, design: appFont).weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(isPrimary ? accentInk : Color.appPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 12)
                .background(isPrimary ? primaryFill : secondaryFill, in: Capsule(style: .continuous))
                .overlay {
                    if colorSchemeContrast == .increased {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isPrimary ? accentInk.opacity(0.65) : SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                                lineWidth: 1.15
                            )
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(TactileButtonStyle(isStatic: false, scale: 0.97, haptic: .selection))
    }
}
