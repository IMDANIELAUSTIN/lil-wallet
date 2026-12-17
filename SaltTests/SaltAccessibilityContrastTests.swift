//
//  SaltAccessibilityContrastTests.swift
//  SaltTests
//
//  Verifies WCAG 2.1 contrast compliance across every AppColor theme,
//  Light/Dark mode, Standard vs. Increase Contrast, and semantic status tokens.
//

import SwiftUI
import Testing
@testable import Salt

@Suite("Salt Accessibility Contrast")
struct SaltAccessibilityContrastTests {

    @Test("All AppColor prominent buttons meet WCAG AA standard and AAA under Increase Contrast")
    func prominentButtonsMeetWCAG() {
        let schemes: [ColorScheme] = [.light, .dark]
        let contrasts: [ColorSchemeContrast] = [.standard, .increased]

        for appColor in AppColor.allCases {
            for scheme in schemes {
                for contrast in contrasts {
                    let fill = SaltAccessiblePalette.prominentFillRGB(
                        for: appColor,
                        scheme: scheme,
                        contrast: contrast
                    )
                    let ink = SaltAccessiblePalette.onProminentFillRGB(
                        for: appColor,
                        scheme: scheme,
                        contrast: contrast
                    )
                    let ratio = SaltContrastCalculator.contrastRatio(between: ink, and: fill)
                    let required = contrast == .increased ? 7.0 : 4.5
                    #expect(
                        ratio >= required,
                        "\(appColor.rawValue) (\(scheme), \(contrast)) failed WCAG: \(ratio) < \(required)"
                    )
                }
            }
        }
    }

    @Test("Monochrome Light and Dark buttons never collide")
    func monochromeButtonsHaveHighContrast() {
        let lightRatio = SaltContrastCalculator.contrastRatio(
            between: SaltAccessiblePalette.onProminentFillRGB(for: .monochrome, scheme: .light, contrast: .standard),
            and: SaltAccessiblePalette.prominentFillRGB(for: .monochrome, scheme: .light, contrast: .standard)
        )
        let darkRatio = SaltContrastCalculator.contrastRatio(
            between: SaltAccessiblePalette.onProminentFillRGB(for: .monochrome, scheme: .dark, contrast: .standard),
            and: SaltAccessiblePalette.prominentFillRGB(for: .monochrome, scheme: .dark, contrast: .standard)
        )
        #expect(lightRatio > 15.0)
        #expect(darkRatio > 15.0)
    }

    @Test("All AppColor accessible accent text meets WCAG AA/AAA on Light and Dark cards")
    func accentTextMeetsWCAG() {
        let lightSurfaces = [
            SaltRGBColor(hex: 0xFFFFFF),
            SaltRGBColor(hex: 0xF2F2F7)
        ]
        let darkSurfaces = [
            SaltRGBColor(hex: 0x000000),
            SaltRGBColor(hex: 0x1C1C1E)
        ]

        for appColor in AppColor.allCases {
            for contrast in [ColorSchemeContrast.standard, .increased] {
                let required = contrast == .increased ? 7.0 : 4.5
                let lightText = SaltAccessiblePalette.accessibleAccentTextRGB(
                    for: appColor,
                    scheme: .light,
                    contrast: contrast
                )
                for surface in lightSurfaces {
                    let ratio = SaltContrastCalculator.contrastRatio(between: lightText, and: surface)
                    #expect(ratio >= required, "\(appColor.rawValue) light accent text failed: \(ratio)")
                }

                let darkText = SaltAccessiblePalette.accessibleAccentTextRGB(
                    for: appColor,
                    scheme: .dark,
                    contrast: contrast
                )
                for surface in darkSurfaces {
                    let ratio = SaltContrastCalculator.contrastRatio(between: darkText, and: surface)
                    #expect(ratio >= required, "\(appColor.rawValue) dark accent text failed: \(ratio)")
                }
            }
        }
    }

    @Test("Semantic status text colors meet WCAG AA/AAA on Light and Dark surfaces")
    func semanticStatusTextMeetsWCAG() {
        let lightCard = SaltRGBColor(hex: 0xF2F2F7)
        let darkCard = SaltRGBColor(hex: 0x1C1C1E)

        for contrast in [ColorSchemeContrast.standard, .increased] {
            let required = contrast == .increased ? 7.0 : 4.5

            let lightStatuses = [
                SaltAccessiblePalette.positiveTextRGB(scheme: .light, contrast: contrast),
                SaltAccessiblePalette.negativeTextRGB(scheme: .light, contrast: contrast),
                SaltAccessiblePalette.warningTextRGB(scheme: .light, contrast: contrast),
                SaltAccessiblePalette.infoTextRGB(scheme: .light, contrast: contrast)
            ]
            for color in lightStatuses {
                #expect(SaltContrastCalculator.contrastRatio(between: color, and: lightCard) >= required)
            }

            let darkStatuses = [
                SaltAccessiblePalette.positiveTextRGB(scheme: .dark, contrast: contrast),
                SaltAccessiblePalette.negativeTextRGB(scheme: .dark, contrast: contrast),
                SaltAccessiblePalette.warningTextRGB(scheme: .dark, contrast: contrast),
                SaltAccessiblePalette.infoTextRGB(scheme: .dark, contrast: contrast)
            ]
            for color in darkStatuses {
                #expect(SaltContrastCalculator.contrastRatio(between: color, and: darkCard) >= required)
            }
        }
    }
}
