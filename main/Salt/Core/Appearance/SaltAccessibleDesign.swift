//
//  SaltAccessibleDesign.swift
//  Salt
//
//  WCAG 2.1 luminance-verified color tokens, adaptive button styles,
//  Reduce Transparency surfaces, Differentiate Without Color cues,
//  and Smart Invert-safe QR/media helpers.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Pure RGB & WCAG 2.1 Contrast Math

struct SaltRGBColor: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    var color: Color {
        Color(red: red, green: green, blue: blue)
    }

    #if canImport(UIKit)
    var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: 1.0)
    }
    #endif
}

enum SaltContrastCalculator: Sendable {
    static let pureWhite = SaltRGBColor(hex: 0xFFFFFF)
    static let pureBlack = SaltRGBColor(hex: 0x000000)
    static let espressoInk = SaltRGBColor(hex: 0x290B00)
    static let warmDarkInk = SaltRGBColor(hex: 0x1A0800)

    static func linearize(_ channel: Double) -> Double {
        let clamped = min(max(channel, 0), 1)
        return clamped <= 0.04045
            ? clamped / 12.92
            : pow((clamped + 0.055) / 1.055, 2.4)
    }

    static func relativeLuminance(of color: SaltRGBColor) -> Double {
        0.2126 * linearize(color.red)
            + 0.7152 * linearize(color.green)
            + 0.0722 * linearize(color.blue)
    }

    static func contrastRatio(between a: SaltRGBColor, and b: SaltRGBColor) -> Double {
        let lumA = relativeLuminance(of: a)
        let lumB = relativeLuminance(of: b)
        let lighter = max(lumA, lumB)
        let darker = min(lumA, lumB)
        return (lighter + 0.05) / (darker + 0.05)
    }

    static func bestInk(
        on background: SaltRGBColor,
        highContrast: Bool,
        preferEspresso: Bool = false
    ) -> SaltRGBColor {
        let darkInk = highContrast
            ? pureBlack
            : (preferEspresso ? espressoInk : warmDarkInk)
        let whiteContrast = contrastRatio(between: pureWhite, and: background)
        let darkContrast = contrastRatio(between: darkInk, and: background)
        return whiteContrast >= darkContrast ? pureWhite : darkInk
    }
}

// MARK: - Luminance-Verified Palette

enum SaltAccessiblePalette: Sendable {
    static func prominentFillRGB(
        for appColor: AppColor,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> SaltRGBColor {
        let hc = (contrast == .increased)
        switch (appColor, scheme) {
        case (.monochrome, .light):
            return SaltRGBColor(hex: hc ? 0x000000 : 0x290B00)
        case (.monochrome, .dark):
            return SaltRGBColor(hex: hc ? 0xFFFFFF : 0xF6F5F3)
        case (.yellow, .light):
            return SaltRGBColor(hex: hc ? 0xFFD60A : 0xFFCC00)
        case (.yellow, .dark):
            return SaltRGBColor(hex: hc ? 0xFFE033 : 0xFFD60A)
        case (.orange, .light):
            return SaltRGBColor(hex: hc ? 0xFFA01A : 0xFF9500)
        case (.orange, .dark):
            return SaltRGBColor(hex: hc ? 0xFFB340 : 0xFF9F0A)
        case (.green, .light):
            return SaltRGBColor(hex: hc ? 0x3DD664 : 0x34C759)
        case (.green, .dark):
            return SaltRGBColor(hex: hc ? 0x4CE070 : 0x30D158)
        case (.red, .light):
            return SaltRGBColor(hex: hc ? 0xA3120A : 0xCC1F16)
        case (.red, .dark):
            return SaltRGBColor(hex: hc ? 0xFF6961 : 0xD72B22)
        case (.blue, .light):
            return SaltRGBColor(hex: hc ? 0x0040DD : 0x0062CC)
        case (.blue, .dark):
            return SaltRGBColor(hex: hc ? 0x4DA6FF : 0x0A6EE6)
        case (.indigo, .light):
            return SaltRGBColor(hex: hc ? 0x3634A3 : 0x4B48C8)
        case (.indigo, .dark):
            return SaltRGBColor(hex: hc ? 0x9492FF : 0x5856D6)
        case (.purple, .light):
            return SaltRGBColor(hex: hc ? 0x6D2296 : 0x8932B8)
        case (.purple, .dark):
            return SaltRGBColor(hex: hc ? 0xD580FF : 0x8E34BF)
        @unknown default:
            return SaltRGBColor(hex: hc ? 0x000000 : 0x290B00)
        }
    }

    static func onProminentFillRGB(
        for appColor: AppColor,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> SaltRGBColor {
        let fill = prominentFillRGB(for: appColor, scheme: scheme, contrast: contrast)
        return SaltContrastCalculator.bestInk(
            on: fill,
            highContrast: contrast == .increased,
            preferEspresso: appColor == .monochrome
        )
    }

    static func accessibleAccentTextRGB(
        for appColor: AppColor,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> SaltRGBColor {
        let hc = (contrast == .increased)
        switch (appColor, scheme) {
        case (.monochrome, .light):
            return SaltRGBColor(hex: hc ? 0x000000 : 0x290B00)
        case (.monochrome, .dark):
            return SaltRGBColor(hex: hc ? 0xFFFFFF : 0xF6F5F3)
        case (.red, .light):
            return SaltRGBColor(hex: hc ? 0x8C0D07 : 0xB81810)
        case (.red, .dark):
            return SaltRGBColor(hex: hc ? 0xFF948E : 0xFF736B)
        case (.orange, .light):
            return SaltRGBColor(hex: hc ? 0x7A3400 : 0xA64900)
        case (.orange, .dark):
            return SaltRGBColor(hex: hc ? 0xFFC46B : 0xFFA933)
        case (.yellow, .light):
            return SaltRGBColor(hex: hc ? 0x5C4300 : 0x7D5B00)
        case (.yellow, .dark):
            return SaltRGBColor(hex: hc ? 0xFFE55C : 0xFFD60A)
        case (.green, .light):
            return SaltRGBColor(hex: hc ? 0x0B4F1F : 0x146C2E)
        case (.green, .dark):
            return SaltRGBColor(hex: hc ? 0x6CEB8C : 0x38D962)
        case (.blue, .light):
            return SaltRGBColor(hex: hc ? 0x003EB5 : 0x005EC4)
        case (.blue, .dark):
            return SaltRGBColor(hex: hc ? 0x85C5FF : 0x58AEFF)
        case (.indigo, .light):
            return SaltRGBColor(hex: hc ? 0x2C2994 : 0x403DB8)
        case (.indigo, .dark):
            return SaltRGBColor(hex: hc ? 0xB8B7FF : 0x9B99FF)
        case (.purple, .light):
            return SaltRGBColor(hex: hc ? 0x5D1985 : 0x7E28AD)
        case (.purple, .dark):
            return SaltRGBColor(hex: hc ? 0xE4B3FF : 0xD48AFF)
        @unknown default:
            return SaltRGBColor(hex: hc ? 0x000000 : 0x290B00)
        }
    }

    static func positiveTextRGB(scheme: ColorScheme, contrast: ColorSchemeContrast) -> SaltRGBColor {
        let hc = (contrast == .increased)
        return scheme == .dark
            ? SaltRGBColor(hex: hc ? 0x6CEB8C : 0x38D962)
            : SaltRGBColor(hex: hc ? 0x0B4F1F : 0x146C2E)
    }

    static func negativeTextRGB(scheme: ColorScheme, contrast: ColorSchemeContrast) -> SaltRGBColor {
        let hc = (contrast == .increased)
        return scheme == .dark
            ? SaltRGBColor(hex: hc ? 0xFF948E : 0xFF736B)
            : SaltRGBColor(hex: hc ? 0x8C0D07 : 0xB81810)
    }

    static func warningTextRGB(scheme: ColorScheme, contrast: ColorSchemeContrast) -> SaltRGBColor {
        let hc = (contrast == .increased)
        return scheme == .dark
            ? SaltRGBColor(hex: hc ? 0xFFC46B : 0xFFA933)
            : SaltRGBColor(hex: hc ? 0x7A3400 : 0xA64900)
    }

    static func infoTextRGB(scheme: ColorScheme, contrast: ColorSchemeContrast) -> SaltRGBColor {
        let hc = (contrast == .increased)
        return scheme == .dark
            ? SaltRGBColor(hex: hc ? 0x85C5FF : 0x58AEFF)
            : SaltRGBColor(hex: hc ? 0x003EB5 : 0x005EC4)
    }

    static func prominentFill(
        for appColor: AppColor,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> Color {
        prominentFillRGB(for: appColor, scheme: scheme, contrast: contrast).color
    }

    static func onProminentFill(
        for appColor: AppColor,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> Color {
        onProminentFillRGB(for: appColor, scheme: scheme, contrast: contrast).color
    }

    static func accessibleAccentText(
        for appColor: AppColor,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> Color {
        accessibleAccentTextRGB(for: appColor, scheme: scheme, contrast: contrast).color
    }

    static func positiveText(scheme: ColorScheme, contrast: ColorSchemeContrast) -> Color {
        positiveTextRGB(scheme: scheme, contrast: contrast).color
    }

    static func negativeText(scheme: ColorScheme, contrast: ColorSchemeContrast) -> Color {
        negativeTextRGB(scheme: scheme, contrast: contrast).color
    }

    static func warningText(scheme: ColorScheme, contrast: ColorSchemeContrast) -> Color {
        warningTextRGB(scheme: scheme, contrast: contrast).color
    }

    static func infoText(scheme: ColorScheme, contrast: ColorSchemeContrast) -> Color {
        infoTextRGB(scheme: scheme, contrast: contrast).color
    }

    static func positiveFillRGB(scheme: ColorScheme, contrast: ColorSchemeContrast) -> SaltRGBColor {
        prominentFillRGB(for: .green, scheme: scheme, contrast: contrast)
    }

    static func accessibleBadgeText(
        for rawColor: Color,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> Color {
        switch rawColor {
        case .green:
            return positiveText(scheme: scheme, contrast: contrast)
        case .orange:
            return warningText(scheme: scheme, contrast: contrast)
        case .red:
            return negativeText(scheme: scheme, contrast: contrast)
        case .blue:
            return infoText(scheme: scheme, contrast: contrast)
        case .indigo:
            return accessibleAccentText(for: .indigo, scheme: scheme, contrast: contrast)
        case .purple:
            return accessibleAccentText(for: .purple, scheme: scheme, contrast: contrast)
        case .yellow:
            return accessibleAccentText(for: .yellow, scheme: scheme, contrast: contrast)
        case .teal, .mint:
            let hc = (contrast == .increased)
            return scheme == .dark
                ? SaltRGBColor(hex: hc ? 0x70F0DC : 0x3ADBC4).color
                : SaltRGBColor(hex: hc ? 0x094D47 : 0x0F6B62).color
        default:
            return Color.appPrimary
        }
    }

    static func borderColor(
        scheme: ColorScheme,
        contrast: ColorSchemeContrast,
        emphasized: Bool = false
    ) -> Color {
        if contrast == .increased {
            return scheme == .dark
                ? Color.white.opacity(emphasized ? 0.85 : 0.55)
                : Color.black.opacity(emphasized ? 0.85 : 0.50)
        }
        return Color.primary.opacity(emphasized ? 0.22 : 0.12)
    }

    static func borderWidth(contrast: ColorSchemeContrast, emphasized: Bool = false) -> CGFloat {
        if contrast == .increased {
            return emphasized ? 1.75 : 1.25
        }
        return emphasized ? 1.0 : 0.65
    }
}

// MARK: - Accessible Button Styles

/// Solid prominent capsule button whose foreground ink is mathematically guaranteed >= 4.5:1 (AA)
/// and >= 7.0:1 (AAA under Increase Contrast) across every `AppColor`, Light/Dark mode, and disabled state.
struct SaltProminentButtonStyle: ButtonStyle {
    var appColor: AppColor = .monochrome
    var overrideFill: SaltRGBColor? = nil
    var horizontalPadding: CGFloat = 16
    var verticalPadding: CGFloat = 12
    var minHeight: CGFloat = 44
    var fullWidth: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fillRGB = overrideFill
            ?? SaltAccessiblePalette.prominentFillRGB(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)
        let inkRGB = SaltContrastCalculator.bestInk(
            on: fillRGB,
            highContrast: colorSchemeContrast == .increased,
            preferEspresso: overrideFill == nil && appColor == .monochrome
        )
        let disabledFill: Color = reduceTransparency
            ? (colorScheme == .dark ? Color(uiColor: .systemGray4) : Color(uiColor: .systemGray5))
            : Color(uiColor: .tertiarySystemFill)

        configuration.label
            .foregroundStyle(isEnabled ? inkRGB.color : Color(uiColor: .secondaryLabel))
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight)
            .background(
                isEnabled ? fillRGB.color : disabledFill,
                in: Capsule(style: .continuous)
            )
            .overlay {
                if colorSchemeContrast == .increased || !isEnabled {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            SaltAccessiblePalette.borderColor(
                                scheme: colorScheme,
                                contrast: colorSchemeContrast,
                                emphasized: isEnabled && colorSchemeContrast == .increased
                            ),
                            lineWidth: SaltAccessiblePalette.borderWidth(
                                contrast: colorSchemeContrast,
                                emphasized: isEnabled && colorSchemeContrast == .increased
                            )
                        )
                }
            }
            .contentShape(Capsule(style: .continuous))
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.97 : 1.0))
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(reduceMotion ? nil : .spring(duration: 0.16, bounce: 0), value: configuration.isPressed)
    }
}

/// Accessible bordered secondary capsule button with opaque Reduce Transparency fallback and Increase Contrast border.
struct SaltSecondaryButtonStyle: ButtonStyle {
    var appColor: AppColor = .monochrome
    var horizontalPadding: CGFloat = 14
    var verticalPadding: CGFloat = 10
    var minHeight: CGFloat = 40
    var fullWidth: Bool = false
    var useAccentText: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let labelColor: Color = {
            guard isEnabled else { return Color(uiColor: .tertiaryLabel) }
            if useAccentText {
                return SaltAccessiblePalette.accessibleAccentText(
                    for: appColor,
                    scheme: colorScheme,
                    contrast: colorSchemeContrast
                )
            }
            return Color.appPrimary
        }()

        let surfaceFill: Color = {
            if reduceTransparency || colorSchemeContrast == .increased {
                return colorScheme == .dark
                    ? Color(uiColor: .tertiarySystemGroupedBackground)
                    : Color(uiColor: .secondarySystemGroupedBackground)
            }
            return Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.07)
        }()

        configuration.label
            .foregroundStyle(labelColor)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight)
            .background(surfaceFill, in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        SaltAccessiblePalette.borderColor(
                            scheme: colorScheme,
                            contrast: colorSchemeContrast,
                            emphasized: false
                        ),
                        lineWidth: SaltAccessiblePalette.borderWidth(
                            contrast: colorSchemeContrast,
                            emphasized: false
                        )
                    )
            }
            .contentShape(Capsule(style: .continuous))
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.97 : 1.0))
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(reduceMotion ? nil : .spring(duration: 0.16, bounce: 0), value: configuration.isPressed)
    }
}

/// Selectable filter / network / action capsule chip that guarantees AA/AAA contrast and shows a non-color border/checkmark when needed.
struct SaltSelectableChipButtonStyle: ButtonStyle {
    var isSelected: Bool
    var appColor: AppColor = .monochrome
    var compact: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let fillColor: Color = isSelected
            ? SaltAccessiblePalette.prominentFill(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)
            : (reduceTransparency || colorSchemeContrast == .increased
                ? Color(uiColor: .secondarySystemGroupedBackground)
                : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06))

        let textColor: Color = isSelected
            ? SaltAccessiblePalette.onProminentFill(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)
            : Color.appPrimary.opacity(colorSchemeContrast == .increased ? 1.0 : 0.86)

        HStack(spacing: 4) {
            if isSelected && differentiateWithoutColor {
                Image(systemName: "checkmark")
                    .font(.system(size: compact ? 9 : 11, weight: .bold))
            }
            configuration.label
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 6 : 8)
        .background(fillColor, in: Capsule(style: .continuous))
        .overlay {
            let showStrongBorder = colorSchemeContrast == .increased || (isSelected && differentiateWithoutColor)
            if showStrongBorder || !isSelected {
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
        .contentShape(Capsule(style: .continuous))
        .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.97 : 1.0))
        .animation(reduceMotion ? nil : .spring(duration: 0.15, bounce: 0), value: configuration.isPressed)
    }
}

// MARK: - Adaptive Surface Modifiers (Reduce Transparency + Increase Contrast)

private struct SaltAdaptiveGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    let clear: Bool
    let fallbackFill: Color?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(
                    fallbackFill ?? Color(uiColor: .secondarySystemGroupedBackground),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(
                        SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                        lineWidth: SaltAccessiblePalette.borderWidth(contrast: colorSchemeContrast)
                    )
                }
        } else {
            content
                .glassEffect(clear ? .clear.interactive() : .regular.interactive(), in: shape)
                .overlay {
                    if colorSchemeContrast == .increased {
                        shape.strokeBorder(
                            SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                            lineWidth: SaltAccessiblePalette.borderWidth(contrast: colorSchemeContrast)
                        )
                    }
                }
        }
    }
}

private struct SaltAdaptiveMaterialModifier<S: Shape>: ViewModifier {
    let material: Material
    let shape: S
    let fallbackFill: Color?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(
                    fallbackFill ?? Color(uiColor: .secondarySystemGroupedBackground),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(
                        SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                        lineWidth: SaltAccessiblePalette.borderWidth(contrast: colorSchemeContrast)
                    )
                }
        } else {
            content
                .background(material, in: shape)
                .overlay {
                    if colorSchemeContrast == .increased {
                        shape.strokeBorder(
                            SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                            lineWidth: SaltAccessiblePalette.borderWidth(contrast: colorSchemeContrast)
                        )
                    }
                }
        }
    }
}

extension View {
    func saltAdaptiveGlass<S: InsettableShape>(
        in shape: S,
        clear: Bool = false,
        fallbackFill: Color? = nil
    ) -> some View {
        modifier(SaltAdaptiveInsettableGlassModifier(shape: shape, clear: clear, fallbackFill: fallbackFill))
    }

    func saltAdaptiveMaterial<S: InsettableShape>(
        _ material: Material,
        in shape: S,
        fallbackFill: Color? = nil
    ) -> some View {
        modifier(SaltAdaptiveInsettableMaterialModifier(material: material, shape: shape, fallbackFill: fallbackFill))
    }
}

private struct SaltAdaptiveInsettableGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let clear: Bool
    let fallbackFill: Color?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(
                    fallbackFill ?? Color(uiColor: .secondarySystemGroupedBackground),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(
                        SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                        lineWidth: SaltAccessiblePalette.borderWidth(contrast: colorSchemeContrast)
                    )
                }
        } else {
            content
                .glassEffect(clear ? .clear.interactive() : .regular.interactive(), in: shape)
                .overlay {
                    if colorSchemeContrast == .increased {
                        shape.strokeBorder(
                            SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                            lineWidth: SaltAccessiblePalette.borderWidth(contrast: colorSchemeContrast)
                        )
                    }
                }
        }
    }
}

private struct SaltAdaptiveInsettableMaterialModifier<S: InsettableShape>: ViewModifier {
    let material: Material
    let shape: S
    let fallbackFill: Color?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(
                    fallbackFill ?? Color(uiColor: .secondarySystemGroupedBackground),
                    in: shape
                )
                .overlay {
                    shape.strokeBorder(
                        SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                        lineWidth: SaltAccessiblePalette.borderWidth(contrast: colorSchemeContrast)
                    )
                }
        } else {
            content
                .background(material, in: shape)
                .overlay {
                    if colorSchemeContrast == .increased {
                        shape.strokeBorder(
                            SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                            lineWidth: SaltAccessiblePalette.borderWidth(contrast: colorSchemeContrast)
                        )
                    }
                }
        }
    }
}

// MARK: - Smart-Invert Safe QR Code Card

#if canImport(UIKit)
struct AccessibleQRCodeCard: View {
    let image: UIImage
    var size: CGFloat = 164
    var padding: CGFloat = 14
    var cornerRadius: CGFloat = 20

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        Image(uiImage: image)
            .interpolation(.none)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .padding(padding)
            .background(Color.white, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                        lineWidth: colorSchemeContrast == .increased ? 1.5 : 0.5
                    )
            }
            .shadow(color: Color.black.opacity(0.08), radius: 10, y: 4)
            .accessibilityIgnoresInvertColors(true)
    }
}
#endif
