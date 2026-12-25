//
//  SaltOnboardingModels.swift
//  Salt
//
//  Data model and pure, deterministic swipe-interpolation engine driving Salt's
//  7-screen "Sal to Sovereign Finance" onboarding experience.
//

import SwiftUI

struct OnboardingFeaturePill: Identifiable, Equatable, Sendable {
    let id: String
    let symbolName: String
    let title: String
}

struct SaltCrystalPose: Equatable, Sendable {
    /// Horizontal position normalized to stage diameter (`-0.5 ... +0.5`).
    let normalizedX: CGFloat
    /// Vertical position normalized to stage diameter (`-0.5 ... +0.5`).
    let normalizedY: CGFloat
    /// Visual scale relative to the default crystal radius.
    let scale: CGFloat
    /// Rotation angle in degrees (continuous across screens, plus mode tilt on final screen).
    let rotationDegrees: Double
    /// Primary crystal facet tint interpolated smoothly across steps.
    let facetTint: SaltRGBColor
    /// Ambient shadow blur radius beneath the floating crystal.
    let shadowRadius: CGFloat
    /// Vertical offset of the ground shadow beneath the floating crystal.
    let shadowOffsetY: CGFloat
}

struct OnboardingLayerTransform: Equatable, Sendable {
    /// Horizontal parallax offset normalized to stage diameter.
    let normalizedOffsetX: CGFloat
    /// Vertical float offset normalized to stage diameter.
    let normalizedOffsetY: CGFloat
    /// Guaranteed >= 0.88 so no scene element ever pops in from scale(0).
    let scale: CGFloat
    /// Smooth fade visibility in [0.0, 1.0].
    let opacity: Double
}

struct OnboardingStepPalette: Equatable, Sendable {
    let lightBackdrop: SaltRGBColor
    let darkBackdrop: SaltRGBColor
    let lightStageSurface: SaltRGBColor
    let darkStageSurface: SaltRGBColor
    let lightAccent: SaltRGBColor
    let lightHighContrastAccent: SaltRGBColor
    let darkAccent: SaltRGBColor
    let darkHighContrastAccent: SaltRGBColor
    let lightCrystalTint: SaltRGBColor
    let darkCrystalTint: SaltRGBColor
}

enum SaltOnboardingStep: Int, CaseIterable, Identifiable, Sendable {
    case salOrigin = 0
    case bankingAndTreasuries = 1
    case equitiesAndETFs = 2
    case bitcoinAndStablecoins = 3
    case ecashAndDigitalDeeds = 4
    case securityAndRedemption = 5
    case experienceMode = 6

    var id: Int { rawValue }

    static var totalSteps: Int { allCases.count }

    var isInteractiveSetup: Bool {
        self == .securityAndRedemption || self == .experienceMode
    }

    var eyebrow: String {
        switch self {
        case .salOrigin:
            return "SAL · SALARIUM · SALARY"
        case .bankingAndTreasuries:
            return "TRADITIONAL FINANCE · STABILITY"
        case .equitiesAndETFs:
            return "TRADITIONAL FINANCE · GROWTH"
        case .bitcoinAndStablecoins:
            return "DIGITAL SOUND MONEY & DOLLARS"
        case .ecashAndDigitalDeeds:
            return "PRIVATE CASH & DIGITAL DEEDS"
        case .securityAndRedemption:
            return "OFFLINE-READY PROTECTION"
        case .experienceMode:
            return "YOUR STARTING PATH"
        }
    }

    var title: String {
        switch self {
        case .salOrigin:
            return "Why We Call It Salt"
        case .bankingAndTreasuries:
            return "Cash, Banks & Treasury Bonds"
        case .equitiesAndETFs:
            return "Stocks, ETFs & Real Ownership"
        case .bitcoinAndStablecoins:
            return "Bitcoin & Digital Dollars"
        case .ecashAndDigitalDeeds:
            return "eCash, NFC Cards & Deeds"
        case .securityAndRedemption:
            return "Security & Auto-Redemption"
        case .experienceMode:
            return "Choose Your Mode"
        }
    }

    var bodyCopy: String {
        switch self {
        case .salOrigin:
            return "In ancient Rome, salt—sal—was so essential for preserving food and life that workers received a salarium, the root of the word salary. Salt is built on that timeless rule: enduring financial value comes from real everyday utility, never speculation."
        case .bankingAndTreasuries:
            return "Checking and savings accounts protect everyday spending with consumer safeguards, while US Treasury bills and bonds lend to the government for steady, predictable yield. Together they act as calm ballast when markets swing."
        case .equitiesAndETFs:
            return "Stocks represent ownership in real companies building products and earnings. Broad index ETFs bundle hundreds of businesses into a single share, letting you participate in long-term growth without betting on one company."
        case .bitcoinAndStablecoins:
            return "Bitcoin provides a scarce 21-million-coin global settlement network secured in your phone's hardware vault. Alongside it, regulated 1:1 stablecoins (USDC and EURC) move Treasury-backed dollars worldwide 24/7 with zero gas fees."
        case .ecashAndDigitalDeeds:
            return "Cashu eCash brings physical-cash privacy to digital sats—ready to tap onto NTAG215 NFC cards or send over Bluetooth, even offline. On public ledgers like Ethereum, NFTs act as verifiable digital deeds for media and earned Academy Medals."
        case .securityAndRedemption:
            return "Salt protects every digital asset transfer with on-device authentication and keeps your received eCash safe—even without an internet connection."
        case .experienceMode:
            return "Start in Simple Mode to practice allocating simulated Universal Basic Income across Bonds, ETFs, Stocks, and Crypto, or jump into Advanced Mode for live wallets and Plaid accounts."
        }
    }

    var featurePills: [OnboardingFeaturePill] {
        switch self {
        case .salOrigin:
            return [
                OnboardingFeaturePill(id: "sal-academy", symbolName: "books.vertical.fill", title: "Free Salt Academy"),
                OnboardingFeaturePill(id: "sal-utility", symbolName: "scalemass.fill", title: "Utility Over Hype")
            ]
        case .bankingAndTreasuries:
            return [
                OnboardingFeaturePill(id: "trad-plaid", symbolName: "building.columns.fill", title: "Plaid Bank Sync"),
                OnboardingFeaturePill(id: "trad-treasury", symbolName: "shield.lefthalf.filled", title: "Treasuries (SGOV · BND)")
            ]
        case .equitiesAndETFs:
            return [
                OnboardingFeaturePill(id: "eq-etfs", symbolName: "chart.bar.fill", title: "Broad ETFs (VTI · SPY)"),
                OnboardingFeaturePill(id: "eq-stocks", symbolName: "briefcase.fill", title: "Productive Equities")
            ]
        case .bitcoinAndStablecoins:
            return [
                OnboardingFeaturePill(id: "dig-btc", symbolName: "bitcoinsign.circle.fill", title: "Secure Enclave BTC"),
                OnboardingFeaturePill(id: "dig-usdc", symbolName: "dollarsign.arrow.circlepath", title: "0-Gas Unified USDC")
            ]
        case .ecashAndDigitalDeeds:
            return [
                OnboardingFeaturePill(id: "ecash-nfc", symbolName: "wave.3.right.circle.fill", title: "NFC & Bluetooth eCash"),
                OnboardingFeaturePill(id: "deed-medals", symbolName: "medal.fill", title: "Earned Academy Medals")
            ]
        case .securityAndRedemption, .experienceMode:
            return []
        }
    }

    var accessibilitySceneSummary: String {
        switch self {
        case .salOrigin:
            return "Illustration of a minimalist Roman balance scale holding a glowing faceted Salt crystal in equilibrium with an amphora."
        case .bankingAndTreasuries:
            return "Illustration of a three-column classical Treasury portico crowned by the floating Salt crystal keystone."
        case .equitiesAndETFs:
            return "Illustration of ascending equity and index ETF bars curving upward to the floating Salt crystal."
        case .bitcoinAndStablecoins:
            return "Illustration of the Salt crystal centered inside an orbital ring with Bitcoin and digital dollar medallions."
        case .ecashAndDigitalDeeds:
            return "Illustration of a contactless NFC card embedded with the Salt crystal beside a hexagonal digital deed medal."
        case .securityAndRedemption:
            return "Illustration of a translucent Secure Enclave shield protecting the Salt crystal with an automatic sync ring."
        case .experienceMode:
            return "Illustration of a minimalist harbor compass centered on the Salt crystal pointing toward your chosen starting mode."
        }
    }

    var palette: OnboardingStepPalette {
        switch self {
        case .salOrigin:
            return OnboardingStepPalette(
                lightBackdrop: SaltRGBColor(hex: 0xFFF4CC),
                darkBackdrop: SaltRGBColor(hex: 0x211A0E),
                lightStageSurface: SaltRGBColor(hex: 0xFFFFFF),
                darkStageSurface: SaltRGBColor(hex: 0x2D2415),
                lightAccent: SaltRGBColor(hex: 0x9E470A),
                lightHighContrastAccent: SaltRGBColor(hex: 0x703000),
                darkAccent: SaltRGBColor(hex: 0xFFC078),
                darkHighContrastAccent: SaltRGBColor(hex: 0xFFD9AB),
                lightCrystalTint: SaltRGBColor(hex: 0xE68A3E),
                darkCrystalTint: SaltRGBColor(hex: 0xFFCA85)
            )
        case .bankingAndTreasuries:
            return OnboardingStepPalette(
                lightBackdrop: SaltRGBColor(hex: 0xDCE8FF),
                darkBackdrop: SaltRGBColor(hex: 0x101A2B),
                lightStageSurface: SaltRGBColor(hex: 0xFFFFFF),
                darkStageSurface: SaltRGBColor(hex: 0x192740),
                lightAccent: SaltRGBColor(hex: 0x164DB3),
                lightHighContrastAccent: SaltRGBColor(hex: 0x0B3380),
                darkAccent: SaltRGBColor(hex: 0x8DC0FF),
                darkHighContrastAccent: SaltRGBColor(hex: 0xB8D9FF),
                lightCrystalTint: SaltRGBColor(hex: 0x4A85E8),
                darkCrystalTint: SaltRGBColor(hex: 0x8DC0FF)
            )
        case .equitiesAndETFs:
            return OnboardingStepPalette(
                lightBackdrop: SaltRGBColor(hex: 0xDCF5E7),
                darkBackdrop: SaltRGBColor(hex: 0x0F231A),
                lightStageSurface: SaltRGBColor(hex: 0xFFFFFF),
                darkStageSurface: SaltRGBColor(hex: 0x183327),
                lightAccent: SaltRGBColor(hex: 0x0F6B3B),
                lightHighContrastAccent: SaltRGBColor(hex: 0x074A27),
                darkAccent: SaltRGBColor(hex: 0x6BE8A5),
                darkHighContrastAccent: SaltRGBColor(hex: 0x9EF5C6),
                lightCrystalTint: SaltRGBColor(hex: 0x2FA366),
                darkCrystalTint: SaltRGBColor(hex: 0x6BE8A5)
            )
        case .bitcoinAndStablecoins:
            return OnboardingStepPalette(
                lightBackdrop: SaltRGBColor(hex: 0xFFE8D1),
                darkBackdrop: SaltRGBColor(hex: 0x24170C),
                lightStageSurface: SaltRGBColor(hex: 0xFFFFFF),
                darkStageSurface: SaltRGBColor(hex: 0x332214),
                lightAccent: SaltRGBColor(hex: 0xA34900),
                lightHighContrastAccent: SaltRGBColor(hex: 0x733000),
                darkAccent: SaltRGBColor(hex: 0xFFB866),
                darkHighContrastAccent: SaltRGBColor(hex: 0xFFD49E),
                lightCrystalTint: SaltRGBColor(hex: 0xE8822A),
                darkCrystalTint: SaltRGBColor(hex: 0xFFBC70)
            )
        case .ecashAndDigitalDeeds:
            return OnboardingStepPalette(
                lightBackdrop: SaltRGBColor(hex: 0xF2DEFF),
                darkBackdrop: SaltRGBColor(hex: 0x1E1329),
                lightStageSurface: SaltRGBColor(hex: 0xFFFFFF),
                darkStageSurface: SaltRGBColor(hex: 0x2C1D3B),
                lightAccent: SaltRGBColor(hex: 0x6B27A8),
                lightHighContrastAccent: SaltRGBColor(hex: 0x49137A),
                darkAccent: SaltRGBColor(hex: 0xDFA8FF),
                darkHighContrastAccent: SaltRGBColor(hex: 0xEFCEFF),
                lightCrystalTint: SaltRGBColor(hex: 0x9552D6),
                darkCrystalTint: SaltRGBColor(hex: 0xDFA8FF)
            )
        case .securityAndRedemption:
            return OnboardingStepPalette(
                lightBackdrop: SaltRGBColor(hex: 0xD9F2F4),
                darkBackdrop: SaltRGBColor(hex: 0x0E2124),
                lightStageSurface: SaltRGBColor(hex: 0xFFFFFF),
                darkStageSurface: SaltRGBColor(hex: 0x173236),
                lightAccent: SaltRGBColor(hex: 0x0B616B),
                lightHighContrastAccent: SaltRGBColor(hex: 0x05434A),
                darkAccent: SaltRGBColor(hex: 0x6AE0EB),
                darkHighContrastAccent: SaltRGBColor(hex: 0xA1F0F7),
                lightCrystalTint: SaltRGBColor(hex: 0x2899A6),
                darkCrystalTint: SaltRGBColor(hex: 0x6AE0EB)
            )
        case .experienceMode:
            return OnboardingStepPalette(
                lightBackdrop: SaltRGBColor(hex: 0xEAE6FF),
                darkBackdrop: SaltRGBColor(hex: 0x151426),
                lightStageSurface: SaltRGBColor(hex: 0xFFFFFF),
                darkStageSurface: SaltRGBColor(hex: 0x22203B),
                lightAccent: SaltRGBColor(hex: 0x3A37AD),
                lightHighContrastAccent: SaltRGBColor(hex: 0x23207D),
                darkAccent: SaltRGBColor(hex: 0xB0AEFF),
                darkHighContrastAccent: SaltRGBColor(hex: 0xD1CFFF),
                lightCrystalTint: SaltRGBColor(hex: 0x6562D9),
                darkCrystalTint: SaltRGBColor(hex: 0xB0AEFF)
            )
        }
    }
}

// MARK: - Pure Swipe Interpolation Engine

enum OnboardingInterpolationEngine: Sendable {
    private struct CrystalAnchor: Sendable {
        let normalizedX: CGFloat
        let normalizedY: CGFloat
        let scale: CGFloat
        let rotationDegrees: Double
        let arcLift: CGFloat
        let shadowRadius: CGFloat
        let shadowOffsetY: CGFloat
    }

    private static let crystalAnchors: [CrystalAnchor] = [
        // 0: Sal & Salarium — hovering visibly above right pan of Roman balance scale
        CrystalAnchor(normalizedX: 0.23, normalizedY: -0.075, scale: 0.80, rotationDegrees: 0, arcLift: 0.14, shadowRadius: 7, shadowOffsetY: 14),
        // 1: Banking & Treasuries — crowning keystone atop 3-column Treasury portico
        CrystalAnchor(normalizedX: 0.00, normalizedY: -0.245, scale: 0.82, rotationDegrees: 45, arcLift: 0.12, shadowRadius: 10, shadowOffsetY: 22),
        // 2: Stocks & ETFs — apex beacon atop ascending equity & ETF growth curve
        CrystalAnchor(normalizedX: 0.25, normalizedY: -0.25, scale: 0.96, rotationDegrees: 90, arcLift: 0.15, shadowRadius: 11, shadowOffsetY: 24),
        // 3: Bitcoin & Stablecoins — neutral gravitational center of 24/7 orbital ring
        CrystalAnchor(normalizedX: 0.00, normalizedY: -0.02, scale: 1.08, rotationDegrees: 135, arcLift: 0.13, shadowRadius: 12, shadowOffsetY: 20),
        // 4: Cashu eCash, NFC & Deeds — embedded cryptographic chip on isometric NFC card
        CrystalAnchor(normalizedX: -0.105, normalizedY: 0.015, scale: 0.74, rotationDegrees: 180, arcLift: 0.13, shadowRadius: 6, shadowOffsetY: 10),
        // 5: Security & Auto-Redemption — protected core inside Secure Enclave shield
        CrystalAnchor(normalizedX: 0.00, normalizedY: -0.01, scale: 0.92, rotationDegrees: 225, arcLift: 0.10, shadowRadius: 9, shadowOffsetY: 16),
        // 6: Experience Mode — Harbor compass needle centerpiece
        CrystalAnchor(normalizedX: 0.00, normalizedY: -0.02, scale: 0.98, rotationDegrees: 270, arcLift: 0.0, shadowRadius: 10, shadowOffsetY: 18)
    ]

    static func clampedProgress(_ raw: CGFloat) -> CGFloat {
        guard raw.isFinite else { return 0 }
        let maxIndex = CGFloat(SaltOnboardingStep.totalSteps - 1)
        return min(max(raw, 0), maxIndex)
    }

    static func lerp(_ a: CGFloat, _ b: CGFloat, t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    static func lerp(_ a: Double, _ b: Double, t: Double) -> Double {
        a + (b - a) * t
    }

    static func smoothstep(_ t: CGFloat) -> CGFloat {
        let clamped = min(max(t, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }

    static func lerpRGB(_ a: SaltRGBColor, _ b: SaltRGBColor, t: CGFloat) -> SaltRGBColor {
        let u = Double(min(max(t, 0), 1))
        return SaltRGBColor(
            red: a.red + (b.red - a.red) * u,
            green: a.green + (b.green - a.green) * u,
            blue: a.blue + (b.blue - a.blue) * u
        )
    }

    private static func bracket(for rawProgress: CGFloat) -> (lower: SaltOnboardingStep, upper: SaltOnboardingStep, fraction: CGFloat) {
        let p = clampedProgress(rawProgress)
        let lowerIndex = Int(floor(p))
        let upperIndex = min(lowerIndex + 1, SaltOnboardingStep.totalSteps - 1)
        let fraction = p - CGFloat(lowerIndex)
        return (
            SaltOnboardingStep.allCases[lowerIndex],
            SaltOnboardingStep.allCases[upperIndex],
            fraction
        )
    }

    // MARK: - Luminance-Verified Color Interpolation

    static func backdropRGB(
        at rawProgress: CGFloat,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> SaltRGBColor {
        let (lower, upper, frac) = bracket(for: rawProgress)
        let blended: SaltRGBColor
        if scheme == .dark {
            blended = lerpRGB(lower.palette.darkBackdrop, upper.palette.darkBackdrop, t: frac)
            return contrast == .increased
                ? lerpRGB(blended, SaltContrastCalculator.pureBlack, t: 0.45)
                : blended
        } else {
            blended = lerpRGB(lower.palette.lightBackdrop, upper.palette.lightBackdrop, t: frac)
            return contrast == .increased
                ? lerpRGB(blended, SaltContrastCalculator.pureWhite, t: 0.35)
                : blended
        }
    }

    static func stageSurfaceRGB(
        at rawProgress: CGFloat,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> SaltRGBColor {
        let (lower, upper, frac) = bracket(for: rawProgress)
        if scheme == .dark {
            let base = lerpRGB(lower.palette.darkStageSurface, upper.palette.darkStageSurface, t: frac)
            return contrast == .increased ? SaltRGBColor(hex: 0x161B24) : base
        } else {
            return lerpRGB(lower.palette.lightStageSurface, upper.palette.lightStageSurface, t: frac)
        }
    }

    static func accentRGB(
        at rawProgress: CGFloat,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> SaltRGBColor {
        let (lower, upper, frac) = bracket(for: rawProgress)
        let hc = (contrast == .increased)
        let a: SaltRGBColor
        let b: SaltRGBColor
        if scheme == .dark {
            a = hc ? lower.palette.darkHighContrastAccent : lower.palette.darkAccent
            b = hc ? upper.palette.darkHighContrastAccent : upper.palette.darkAccent
        } else {
            a = hc ? lower.palette.lightHighContrastAccent : lower.palette.lightAccent
            b = hc ? upper.palette.lightHighContrastAccent : upper.palette.lightAccent
        }
        return lerpRGB(a, b, t: frac)
    }

    static func crystalTintRGB(
        at rawProgress: CGFloat,
        scheme: ColorScheme
    ) -> SaltRGBColor {
        let (lower, upper, frac) = bracket(for: rawProgress)
        return scheme == .dark
            ? lerpRGB(lower.palette.darkCrystalTint, upper.palette.darkCrystalTint, t: frac)
            : lerpRGB(lower.palette.lightCrystalTint, upper.palette.lightCrystalTint, t: frac)
    }

    static func primaryInkRGB(
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> SaltRGBColor {
        let hc = (contrast == .increased)
        if scheme == .dark {
            return hc ? SaltContrastCalculator.pureWhite : SaltRGBColor(hex: 0xF6F5F3)
        } else {
            return hc ? SaltContrastCalculator.pureBlack : SaltContrastCalculator.espressoInk
        }
    }

    static func secondaryInkRGB(
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> SaltRGBColor {
        let hc = (contrast == .increased)
        if scheme == .dark {
            return hc ? SaltRGBColor(hex: 0xEFECE8) : SaltRGBColor(hex: 0xCFCBC5)
        } else {
            return hc ? SaltRGBColor(hex: 0x1A0C06) : SaltRGBColor(hex: 0x4A3329)
        }
    }

    static func cardSurfaceRGB(
        at rawProgress: CGFloat,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> SaltRGBColor {
        let stage = stageSurfaceRGB(at: rawProgress, scheme: scheme, contrast: contrast)
        if scheme == .dark {
            return contrast == .increased ? SaltRGBColor(hex: 0x1A202B) : stage
        } else {
            return SaltContrastCalculator.pureWhite
        }
    }

    // MARK: - Stage Sizing, Crystal Spline & Parallax Transforms

    static func stageDiameter(at rawProgress: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        let p = clampedProgress(rawProgress)
        let safeHeight = max(viewportHeight, 560)
        let heroDiameter = min(max(safeHeight * 0.285, 198), 254)
        let compactDiameter = min(max(safeHeight * 0.175, 128), 164)
        // Smoothly compact the circular stage as the user swipes from Step 4 into interactive Step 5 & 6.
        let compactT = smoothstep((p - 4.10) / 0.85)
        return lerp(heroDiameter, compactDiameter, t: compactT)
    }

    static func crystalPose(
        at rawProgress: CGFloat,
        selectedMode: SaltExperienceMode,
        modeBiasOverride: Double? = nil,
        scheme: ColorScheme,
        contrast: ColorSchemeContrast,
        reduceMotion: Bool
    ) -> SaltCrystalPose {
        let p = clampedProgress(rawProgress)
        let lowerIndex = Int(floor(p))
        let upperIndex = min(lowerIndex + 1, crystalAnchors.count - 1)
        let localT = p - CGFloat(lowerIndex)
        let easedT = smoothstep(localT)
        let tint = crystalTintRGB(at: p, scheme: scheme)

        if reduceMotion {
            return SaltCrystalPose(
                normalizedX: 0,
                normalizedY: -0.03,
                scale: 1.0,
                rotationDegrees: 0,
                facetTint: tint,
                shadowRadius: 9,
                shadowOffsetY: 16
            )
        }

        let start = crystalAnchors[lowerIndex]
        let end = crystalAnchors[upperIndex]

        // Graceful parabolic float lift midway between adjacent screens so the crystal sails over props.
        let floatArc = lowerIndex == upperIndex
            ? 0
            : sin(localT * .pi) * start.arcLift

        let modeProgress = smoothstep((p - 5.25) / 0.75)
        let effectiveBias = modeBiasOverride ?? (selectedMode == .simple ? -1.0 : 1.0)
        let clampedBias = min(max(effectiveBias, -1.0), 1.0)
        let modeTilt: Double = 14.0 * clampedBias * Double(modeProgress)

        let x = lerp(start.normalizedX, end.normalizedX, t: easedT)
        let y = lerp(start.normalizedY, end.normalizedY, t: easedT) - floatArc
        let scale = lerp(start.scale, end.scale, t: easedT) + (floatArc * 0.35)
        let rotation = lerp(start.rotationDegrees, end.rotationDegrees, t: Double(easedT)) + modeTilt
        let shadowRadius = lerp(start.shadowRadius, end.shadowRadius, t: easedT) + (floatArc * 30)
        let shadowOffsetY = lerp(start.shadowOffsetY, end.shadowOffsetY, t: easedT) + (floatArc * 28)

        return SaltCrystalPose(
            normalizedX: x,
            normalizedY: y,
            scale: scale,
            rotationDegrees: rotation,
            facetTint: tint,
            shadowRadius: shadowRadius,
            shadowOffsetY: shadowOffsetY
        )
    }

    static func sceneLayerTransform(
        stepIndex: Int,
        progress rawProgress: CGFloat,
        parallaxFactor: CGFloat = 1.0,
        reduceMotion: Bool
    ) -> OnboardingLayerTransform {
        let p = clampedProgress(rawProgress)
        let delta = CGFloat(stepIndex) - p
        let distance = abs(delta)

        guard distance < 1.15 else {
            return OnboardingLayerTransform(
                normalizedOffsetX: reduceMotion ? 0 : delta * parallaxFactor,
                normalizedOffsetY: 0,
                scale: 0.88,
                opacity: 0
            )
        }

        let visibility = 1.0 - smoothstep(min(distance / 0.92, 1.0))

        if reduceMotion {
            return OnboardingLayerTransform(
                normalizedOffsetX: 0,
                normalizedOffsetY: 0,
                scale: 1.0,
                opacity: Double(visibility)
            )
        }

        // Never scale below 0.88 (matches Emil Kowalski's non-zero entry scale rule).
        let scale = lerp(0.88, 1.0, t: visibility)
        let offsetX = delta * 0.78 * parallaxFactor
        let offsetY = (1.0 - visibility) * 0.08

        return OnboardingLayerTransform(
            normalizedOffsetX: offsetX,
            normalizedOffsetY: offsetY,
            scale: scale,
            opacity: Double(visibility)
        )
    }

    static func ringTrim(at rawProgress: CGFloat) -> CGFloat {
        let p = clampedProgress(rawProgress)
        return (p + 1.0) / CGFloat(SaltOnboardingStep.totalSteps)
    }

    static func finalCTAExpansion(at rawProgress: CGFloat) -> CGFloat {
        let p = clampedProgress(rawProgress)
        return smoothstep((p - 5.15) / 0.80)
    }
}
