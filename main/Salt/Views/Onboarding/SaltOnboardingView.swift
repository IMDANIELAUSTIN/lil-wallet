//
//  SaltOnboardingView.swift
//  Salt
//
//  7-screen swipe-interpolated onboarding introducing Salt's origin (sal / salarium),
//  Traditional Financial Tools (Banking, Treasuries, Stocks & ETFs), Digital Financial
//  Tools (Bitcoin, Stablecoins, Cashu eCash, NFC & Deeds), Offline-Ready Security,
//  and Simple vs. Advanced Mode.
//

import SwiftUI

struct SaltOnboardingView: View {
    @EnvironmentObject private var appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var scrollPosition = ScrollPosition(idType: Int.self)
    @State private var scrollProgress: CGFloat
    @State private var selectedMode: SaltExperienceMode = .simple
    @State private var securityPrefs = SaltSecurityPreferences.shared
    private let initialPage: Int

    init(initialPage: Int? = nil) {
        let resolvedPage: Int = {
            if let initialPage {
                return min(max(initialPage, 0), SaltOnboardingStep.totalSteps - 1)
            }
            #if DEBUG
            let args = CommandLine.arguments
            if let flagIndex = args.firstIndex(of: "-onboardingPage"),
               flagIndex + 1 < args.count,
               let parsed = Int(args[flagIndex + 1]) {
                return min(max(parsed, 0), SaltOnboardingStep.totalSteps - 1)
            }
            #endif
            return 0
        }()
        self.initialPage = resolvedPage
        _scrollProgress = State(initialValue: CGFloat(resolvedPage))
    }

    private var activeStepIndex: Int {
        if let id = scrollPosition.viewID(type: Int.self) {
            return min(max(id, 0), SaltOnboardingStep.totalSteps - 1)
        }
        return min(max(Int(scrollProgress.rounded()), 0), SaltOnboardingStep.totalSteps - 1)
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let backdropRGB = OnboardingInterpolationEngine.backdropRGB(
            at: scrollProgress,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )
        let accentRGB = OnboardingInterpolationEngine.accentRGB(
            at: scrollProgress,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )
        let primaryInkRGB = OnboardingInterpolationEngine.primaryInkRGB(
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )
        let secondaryInkRGB = OnboardingInterpolationEngine.secondaryInkRGB(
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )

        GeometryReader { proxy in
            let stageDiameter = OnboardingInterpolationEngine.stageDiameter(
                at: scrollProgress,
                viewportHeight: proxy.size.height
            )
            let modeBias: Double = selectedMode == .simple ? -1.0 : 1.0

            ZStack {
                backdropRGB.color
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    OnboardingTopChromeView(
                        activeStepIndex: activeStepIndex,
                        totalSteps: SaltOnboardingStep.totalSteps,
                        appFont: appFont,
                        primaryInk: primaryInkRGB.color,
                        secondaryInk: secondaryInkRGB.color,
                        accentColor: accentRGB.color,
                        onBack: stepBack,
                        onSkip: finishOnboarding
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    ZStack(alignment: .top) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 0) {
                                ForEach(SaltOnboardingStep.allCases, id: \.rawValue) { step in
                                    let stepStageHeight = OnboardingInterpolationEngine.stageDiameter(
                                        at: CGFloat(step.rawValue),
                                        viewportHeight: proxy.size.height
                                    ) + 34

                                    OnboardingPageContainer(
                                        step: step,
                                        topStageClearance: stepStageHeight,
                                        appFont: appFont,
                                        scheme: colorScheme,
                                        contrast: colorSchemeContrast,
                                        reduceMotion: reduceMotion,
                                        securityPrefs: securityPrefs,
                                        selectedMode: $selectedMode
                                    )
                                    .frame(width: proxy.size.width)
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollTargetBehavior(.paging)
                        .scrollPosition($scrollPosition)
                        .onScrollGeometryChange(for: CGFloat.self) { geometry in
                            let pageWidth = geometry.containerSize.width
                            guard pageWidth > 1 else { return CGFloat(initialPage) }
                            let raw = (geometry.contentOffset.x + geometry.contentInsets.leading) / pageWidth
                            return OnboardingInterpolationEngine.clampedProgress(raw)
                        } action: { _, newProgress in
                            scrollProgress = newProgress
                        }
                        .task {
                            if initialPage > 0 {
                                scrollPosition.scrollTo(id: initialPage)
                                scrollProgress = CGFloat(initialPage)
                            }
                        }

                        SaltOnboardingIllustrationStage(
                            progress: scrollProgress,
                            selectedMode: selectedMode,
                            modeBias: modeBias,
                            scheme: colorScheme,
                            contrast: colorSchemeContrast,
                            reduceMotion: reduceMotion,
                            stageDiameter: stageDiameter
                        )
                        .animation(
                            reduceMotion ? .easeInOut(duration: 0.16) : .spring(duration: 0.38, bounce: 0.14),
                            value: modeBias
                        )
                        .allowsHitTesting(false)
                    }

                    OnboardingBottomProgressActionView(
                        progress: scrollProgress,
                        activeStepIndex: activeStepIndex,
                        appFont: appFont,
                        scheme: colorScheme,
                        contrast: colorSchemeContrast,
                        reduceMotion: reduceMotion,
                        accentRGB: accentRGB,
                        primaryInkRGB: primaryInkRGB,
                        onAdvance: stepForward,
                        onFinish: finishOnboarding
                    )
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, max(proxy.safeAreaInsets.bottom > 0 ? 12 : 20, 16))
                }
            }
        }
        .fontDesign(appFont)
        .onChange(of: scrollPosition.viewID(type: Int.self)) { oldValue, newValue in
            if let oldValue, let newValue, oldValue != newValue {
                OrchardMotion.HapticStyle.selection.fire()
            }
        }
    }

    private func stepBack() {
        let target = max(activeStepIndex - 1, 0)
        navigate(to: target)
    }

    private func stepForward() {
        let target = min(activeStepIndex + 1, SaltOnboardingStep.totalSteps - 1)
        navigate(to: target)
    }

    private func navigate(to index: Int) {
        OrchardMotion.HapticStyle.selection.fire()
        let animation: Animation = reduceMotion
            ? .easeInOut(duration: 0.2)
            : .spring(duration: 0.48, bounce: 0.08)
        withAnimation(animation) {
            scrollPosition.scrollTo(id: index)
        }
    }

    private func finishOnboarding() {
        OrchardMotion.HapticStyle.success.fire()
        SaltExperienceModeStore.shared.setMode(selectedMode)
        _ = SaltAcademyStore.shared.awardMilestone(key: "onboarding.completed", points: 50)
        SaltTipCoordinator.shared.completeOnboardingAndStartTour()
    }
}

// MARK: - Top Navigation Chrome

private struct OnboardingTopChromeView: View {
    let activeStepIndex: Int
    let totalSteps: Int
    let appFont: Font.Design
    let primaryInk: Color
    let secondaryInk: Color
    let accentColor: Color
    let onBack: () -> Void
    let onSkip: () -> Void

    var body: some View {
        HStack {
            if activeStepIndex > 0 {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(primaryInk)
                        .frame(width: 44, height: 44)
                        .background(primaryInk.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Previous step")
            } else {
                Color.clear
                    .frame(width: 44, height: 44)
            }

            Spacer()

            Text("\(activeStepIndex + 1) of \(totalSteps)")
                .font(.system(.caption, design: appFont).weight(.semibold))
                .foregroundStyle(secondaryInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(accentColor.opacity(0.12), in: Capsule(style: .continuous))
                .accessibilityLabel("Step \(activeStepIndex + 1) of \(totalSteps)")

            Spacer()

            Button("Skip", action: onSkip)
                .font(.system(.subheadline, design: appFont).weight(.semibold))
                .foregroundStyle(secondaryInk)
                .frame(minWidth: 44, minHeight: 44)
        }
    }
}

// MARK: - Page Routing Container

private struct OnboardingPageContainer: View {
    let step: SaltOnboardingStep
    let topStageClearance: CGFloat
    let appFont: Font.Design
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast
    let reduceMotion: Bool
    let securityPrefs: SaltSecurityPreferences
    @Binding var selectedMode: SaltExperienceMode

    var body: some View {
        let stepProgress = CGFloat(step.rawValue)
        let accentRGB = OnboardingInterpolationEngine.accentRGB(
            at: stepProgress,
            scheme: scheme,
            contrast: contrast
        )
        let primaryInkRGB = OnboardingInterpolationEngine.primaryInkRGB(
            scheme: scheme,
            contrast: contrast
        )
        let secondaryInkRGB = OnboardingInterpolationEngine.secondaryInkRGB(
            scheme: scheme,
            contrast: contrast
        )
        let cardSurfaceRGB = OnboardingInterpolationEngine.cardSurfaceRGB(
            at: stepProgress,
            scheme: scheme,
            contrast: contrast
        )

        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                Color.clear
                    .frame(height: topStageClearance)

                switch step {
                case .salOrigin, .bankingAndTreasuries, .equitiesAndETFs, .bitcoinAndStablecoins, .ecashAndDigitalDeeds:
                    OnboardingStoryPageView(
                        step: step,
                        appFont: appFont,
                        accentColor: accentRGB.color,
                        primaryInk: primaryInkRGB.color,
                        secondaryInk: secondaryInkRGB.color,
                        pillSurface: cardSurfaceRGB.color,
                        scheme: scheme,
                        contrast: contrast
                    )

                case .securityAndRedemption:
                    OnboardingSecuritySetupPageView(
                        step: step,
                        appFont: appFont,
                        accentColor: accentRGB.color,
                        primaryInk: primaryInkRGB.color,
                        secondaryInk: secondaryInkRGB.color,
                        cardSurface: cardSurfaceRGB.color,
                        scheme: scheme,
                        contrast: contrast,
                        securityPrefs: securityPrefs
                    )

                case .experienceMode:
                    OnboardingModePickerPageView(
                        step: step,
                        appFont: appFont,
                        accentColor: accentRGB.color,
                        primaryInk: primaryInkRGB.color,
                        secondaryInk: secondaryInkRGB.color,
                        cardSurface: cardSurfaceRGB.color,
                        scheme: scheme,
                        contrast: contrast,
                        reduceMotion: reduceMotion,
                        selectedMode: $selectedMode
                    )
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

// MARK: - Editorial Story Page (Screens 1-5)

private struct OnboardingStoryPageView: View {
    let step: SaltOnboardingStep
    let appFont: Font.Design
    let accentColor: Color
    let primaryInk: Color
    let secondaryInk: Color
    let pillSurface: Color
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast

    var body: some View {
        VStack(spacing: 14) {
            Text(step.eyebrow)
                .font(.system(.caption, design: appFont).weight(.bold))
                .tracking(1.1)
                .foregroundStyle(accentColor)
                .multilineTextAlignment(.center)

            Text(step.title)
                .font(.system(.title, design: appFont).weight(.bold))
                .foregroundStyle(primaryInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(step.bodyCopy)
                .font(.system(.body, design: appFont))
                .foregroundStyle(secondaryInk)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .frame(maxWidth: 348)
                .fixedSize(horizontal: false, vertical: true)

            if !step.featurePills.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        ForEach(step.featurePills) { pill in
                            OnboardingFeaturePillChip(
                                pill: pill,
                                appFont: appFont,
                                accentColor: accentColor,
                                primaryInk: primaryInk,
                                surface: pillSurface,
                                scheme: scheme,
                                contrast: contrast
                            )
                        }
                    }

                    VStack(spacing: 8) {
                        ForEach(step.featurePills) { pill in
                            OnboardingFeaturePillChip(
                                pill: pill,
                                appFont: appFont,
                                accentColor: accentColor,
                                primaryInk: primaryInk,
                                surface: pillSurface,
                                scheme: scheme,
                                contrast: contrast
                            )
                        }
                    }
                }
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}

private struct OnboardingFeaturePillChip: View {
    let pill: OnboardingFeaturePill
    let appFont: Font.Design
    let accentColor: Color
    let primaryInk: Color
    let surface: Color
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: pill.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accentColor)

            Text(pill.title)
                .font(.system(.footnote, design: appFont).weight(.semibold))
                .foregroundStyle(primaryInk)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(surface.opacity(scheme == .dark ? 0.92 : 0.88), in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    SaltAccessiblePalette.borderColor(scheme: scheme, contrast: contrast),
                    lineWidth: SaltAccessiblePalette.borderWidth(contrast: contrast)
                )
        }
    }
}

// MARK: - Interactive Security & Auto-Redemption Page (Screen 6)

private struct OnboardingSecuritySetupPageView: View {
    let step: SaltOnboardingStep
    let appFont: Font.Design
    let accentColor: Color
    let primaryInk: Color
    let secondaryInk: Color
    let cardSurface: Color
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast
    let securityPrefs: SaltSecurityPreferences

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text(step.eyebrow)
                    .font(.system(.caption, design: appFont).weight(.bold))
                    .tracking(1.1)
                    .foregroundStyle(accentColor)

                Text(step.title)
                    .font(.system(.title2, design: appFont).weight(.bold))
                    .foregroundStyle(primaryInk)
                    .multilineTextAlignment(.center)

                Text(step.bodyCopy)
                    .font(.system(.footnote, design: appFont))
                    .foregroundStyle(secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 340)
            }

            VStack(spacing: 12) {
                OnboardingToggleCard(
                    title: "Automatic eCash Redemption",
                    symbolName: "arrow.triangle.2.circlepath.circle.fill",
                    description: "Automatically swaps received Cashu eCash tokens into fresh settled satoshis at the issuing mint whenever a data connection is available. While offline, received tokens stay safely encrypted on your device until connectivity returns.",
                    appFont: appFont,
                    accentColor: accentColor,
                    primaryInk: primaryInk,
                    secondaryInk: secondaryInk,
                    cardSurface: cardSurface,
                    scheme: scheme,
                    contrast: contrast,
                    isOn: Binding(
                        get: { securityPrefs.autoRedeemECashWhenOnline },
                        set: { securityPrefs.autoRedeemECashWhenOnline = $0 }
                    )
                )

                OnboardingToggleCard(
                    title: "Require On-Device Authentication",
                    symbolName: "faceid",
                    description: "Requires Face ID, Touch ID, or device passcode before sending, exchanging, writing NFC cards, transferring over Bluetooth, or claiming tokens. Works 100% offline and can be adjusted anytime in Settings.",
                    appFont: appFont,
                    accentColor: accentColor,
                    primaryInk: primaryInk,
                    secondaryInk: secondaryInk,
                    cardSurface: cardSurface,
                    scheme: scheme,
                    contrast: contrast,
                    isOn: Binding(
                        get: { securityPrefs.requireAuthForAllTransactions },
                        set: { securityPrefs.requireAuthForAllTransactions = $0 }
                    )
                )
            }
        }
        .padding(.top, 2)
    }
}

private struct OnboardingToggleCard: View {
    let title: String
    let symbolName: String
    let description: String
    let appFont: Font.Design
    let accentColor: Color
    let primaryInk: Color
    let secondaryInk: Color
    let cardSurface: Color
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $isOn) {
                Label(title, systemImage: symbolName)
                    .font(.system(.subheadline, design: appFont).weight(.semibold))
                    .foregroundStyle(primaryInk)
            }
            .tint(accentColor)

            Text(description)
                .font(.system(.caption, design: appFont))
                .foregroundStyle(secondaryInk)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    SaltAccessiblePalette.borderColor(scheme: scheme, contrast: contrast),
                    lineWidth: SaltAccessiblePalette.borderWidth(contrast: contrast)
                )
        }
    }
}

// MARK: - Interactive Starting Mode Selection Page (Screen 7)

private struct OnboardingModePickerPageView: View {
    let step: SaltOnboardingStep
    let appFont: Font.Design
    let accentColor: Color
    let primaryInk: Color
    let secondaryInk: Color
    let cardSurface: Color
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast
    let reduceMotion: Bool
    @Binding var selectedMode: SaltExperienceMode

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text(step.eyebrow)
                    .font(.system(.caption, design: appFont).weight(.bold))
                    .tracking(1.1)
                    .foregroundStyle(accentColor)

                Text(step.title)
                    .font(.system(.title2, design: appFont).weight(.bold))
                    .foregroundStyle(primaryInk)
                    .multilineTextAlignment(.center)

                Text(step.bodyCopy)
                    .font(.system(.footnote, design: appFont))
                    .foregroundStyle(secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 344)
            }

            VStack(spacing: 10) {
                ForEach(SaltExperienceMode.allCases) { option in
                    let isSelected = selectedMode == option
                    Button {
                        OrchardMotion.perform(
                            .selection,
                            animation: reduceMotion ? .easeInOut(duration: 0.16) : OrchardMotion.snappy
                        ) {
                            selectedMode = option
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: option.symbolName)
                                .font(.title3)
                                .foregroundStyle(isSelected ? accentColor : secondaryInk)
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(option.displayName)
                                        .font(.system(.subheadline, design: appFont).weight(.bold))
                                        .foregroundStyle(primaryInk)
                                        .lineLimit(1)
                                        .layoutPriority(1)
                                    Text(option.badgeLabel)
                                        .font(.system(.caption2, design: appFont).weight(.bold))
                                        .foregroundStyle(accentColor)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(accentColor.opacity(0.13), in: Capsule())
                                }

                                Text(option.subtitle)
                                    .font(.system(.caption, design: appFont))
                                    .foregroundStyle(secondaryInk)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Spacer(minLength: 4)

                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? accentColor : secondaryInk.opacity(0.45))
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(
                                    isSelected
                                        ? accentColor
                                        : SaltAccessiblePalette.borderColor(scheme: scheme, contrast: contrast),
                                    lineWidth: isSelected ? 2.0 : SaltAccessiblePalette.borderWidth(contrast: contrast)
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 2)
    }
}

// MARK: - Saptarshi-Style Circular Progress-Ring Button -> Morphing Final Capsule CTA

private struct OnboardingBottomProgressActionView: View {
    let progress: CGFloat
    let activeStepIndex: Int
    let appFont: Font.Design
    let scheme: ColorScheme
    let contrast: ColorSchemeContrast
    let reduceMotion: Bool
    let accentRGB: SaltRGBColor
    let primaryInkRGB: SaltRGBColor
    let onAdvance: () -> Void
    let onFinish: () -> Void

    var body: some View {
        let trim = OnboardingInterpolationEngine.ringTrim(at: progress)
        let expansion = OnboardingInterpolationEngine.finalCTAExpansion(at: progress)
        let isFinalStep = activeStepIndex >= SaltOnboardingStep.totalSteps - 1
        let buttonFillRGB = primaryInkRGB
        let buttonInkRGB = SaltContrastCalculator.bestInk(
            on: buttonFillRGB,
            highContrast: contrast == .increased,
            preferEspresso: scheme == .light
        )

        GeometryReader { geo in
            let maxCapsuleWidth = min(geo.size.width, 344)
            let buttonWidth = OnboardingInterpolationEngine.lerp(54, maxCapsuleWidth, t: expansion)
            let buttonHeight: CGFloat = 54

            ZStack {
                // Continuous circular progress ring surrounding the forward arrow button
                ZStack {
                    Circle()
                        .stroke(primaryInkRGB.color.opacity(0.14), lineWidth: 3.0)
                    Circle()
                        .trim(from: 0, to: trim)
                        .stroke(
                            accentRGB.color,
                            style: StrokeStyle(lineWidth: 3.25, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 70, height: 70)
                .scaleEffect(1.0 + expansion * 0.14)
                .opacity(Double(max(0, 1.0 - expansion * 1.35)))
                .allowsHitTesting(false)

                Button {
                    if isFinalStep {
                        onFinish()
                    } else {
                        onAdvance()
                    }
                } label: {
                    ZStack {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(buttonInkRGB.color)
                            .opacity(Double(max(0, 1.0 - expansion * 1.8)))
                            .scaleEffect(OnboardingInterpolationEngine.lerp(1.0, 0.90, t: expansion))

                        Text("Start Exploring (+50 pts)")
                            .font(.system(.headline, design: appFont).weight(.semibold))
                            .foregroundStyle(buttonInkRGB.color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)
                            .opacity(Double(max(0, (expansion - 0.35) / 0.65)))
                            .scaleEffect(OnboardingInterpolationEngine.lerp(0.92, 1.0, t: expansion))
                    }
                    .frame(width: buttonWidth, height: buttonHeight)
                    .background(buttonFillRGB.color, in: Capsule(style: .continuous))
                    .overlay {
                        if contrast == .increased {
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    accentRGB.color,
                                    lineWidth: 1.5
                                )
                        }
                    }
                    .shadow(
                        color: scheme == .dark
                            ? Color.black.opacity(0.35)
                            : accentRGB.color.opacity(0.18),
                        radius: 10,
                        y: 4
                    )
                }
                .buttonStyle(OnboardingPressButtonStyle(reduceMotion: reduceMotion))
                .accessibilityLabel(isFinalStep ? "Start Exploring and earn 50 Salt Points" : "Next step")
                .accessibilityHint(
                    isFinalStep
                        ? "Completes onboarding with your chosen security preferences and starting mode."
                        : "Advances to step \(min(activeStepIndex + 2, SaltOnboardingStep.totalSteps)) of \(SaltOnboardingStep.totalSteps)."
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 74)
    }
}

private struct OnboardingPressButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.96 : 1.0))
            .opacity(configuration.isPressed ? 0.90 : 1.0)
            .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: configuration.isPressed)
    }
}
