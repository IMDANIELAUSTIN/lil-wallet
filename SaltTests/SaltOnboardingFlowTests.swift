//
//  SaltOnboardingFlowTests.swift
//  SaltTests
//
//  Verifies Salt's 7-step swipe-interpolated onboarding model, continuous Salt Crystal
//  spline geometry, WCAG 2.1 color contrast across mid-swipe blends, and Reduce Motion.
//

import CoreGraphics
import SwiftUI
import Testing
@testable import Salt

@Suite("Salt 7-Step Swipe-Interpolated Onboarding")
struct SaltOnboardingFlowTests {
    @Test("7-step pedagogical arc starts with Sal/Salarium and teaches both Traditional and Digital Finance")
    func sevenStepPedagogicalArc() {
        let steps = SaltOnboardingStep.allCases
        #expect(steps.count == 7)
        #expect(SaltOnboardingStep.totalSteps == 7)

        // Screen 1: Sal / Salarium / Salary origin
        #expect(steps[0] == .salOrigin)
        #expect(steps[0].eyebrow.localizedCaseInsensitiveContains("SALARIUM"))
        #expect(steps[0].bodyCopy.localizedCaseInsensitiveContains("salarium"))
        #expect(steps[0].bodyCopy.localizedCaseInsensitiveContains("salary"))
        #expect(steps[0].featurePills.count == 2)

        // Screen 2 & 3: Traditional Finance split into Stability (Banking & Treasuries) + Growth (Stocks & ETFs)
        #expect(steps[1] == .bankingAndTreasuries)
        #expect(steps[1].title.localizedCaseInsensitiveContains("Treasury"))
        #expect(steps[1].bodyCopy.localizedCaseInsensitiveContains("Treasury"))
        #expect(steps[1].featurePills.count == 2)

        #expect(steps[2] == .equitiesAndETFs)
        #expect(steps[2].title.localizedCaseInsensitiveContains("Stocks"))
        #expect(steps[2].title.localizedCaseInsensitiveContains("ETFs"))
        #expect(steps[2].featurePills.count == 2)

        // Screen 4 & 5: Digital Finance (Bitcoin/Stablecoins + Cashu eCash/NFC/Deeds)
        #expect(steps[3] == .bitcoinAndStablecoins)
        #expect(steps[3].bodyCopy.localizedCaseInsensitiveContains("Bitcoin"))
        #expect(steps[3].bodyCopy.localizedCaseInsensitiveContains("USDC"))
        #expect(steps[3].featurePills.count == 2)

        #expect(steps[4] == .ecashAndDigitalDeeds)
        #expect(steps[4].bodyCopy.localizedCaseInsensitiveContains("Cashu"))
        #expect(steps[4].bodyCopy.localizedCaseInsensitiveContains("NFC"))
        #expect(steps[4].bodyCopy.localizedCaseInsensitiveContains("Ethereum"))
        #expect(steps[4].featurePills.count == 2)

        // Screen 6 & 7: Interactive setup screens
        #expect(steps[5] == .securityAndRedemption)
        #expect(steps[5].isInteractiveSetup == true)
        #expect(steps[6] == .experienceMode)
        #expect(steps[6].isInteractiveSetup == true)
    }

    @Test("Floating Salt Crystal trajectory is continuous across every page seam and lifts gracefully mid-swipe")
    func crystalTrajectoryContinuityAndFloatArc() {
        let eps: CGFloat = 0.0001

        for boundary in 1...5 {
            let left = OnboardingInterpolationEngine.crystalPose(
                at: CGFloat(boundary) - eps,
                selectedMode: .simple,
                scheme: .light,
                contrast: .standard,
                reduceMotion: false
            )
            let right = OnboardingInterpolationEngine.crystalPose(
                at: CGFloat(boundary) + eps,
                selectedMode: .simple,
                scheme: .light,
                contrast: .standard,
                reduceMotion: false
            )

            #expect(abs(left.normalizedX - right.normalizedX) < 0.005)
            #expect(abs(left.normalizedY - right.normalizedY) < 0.005)
            #expect(abs(left.scale - right.scale) < 0.005)
            #expect(abs(left.rotationDegrees - right.rotationDegrees) < 0.1)
        }

        // Verify parabolic mid-swipe float lift between Screen 0 and Screen 1
        let start = OnboardingInterpolationEngine.crystalPose(
            at: 0.0,
            selectedMode: .simple,
            scheme: .light,
            contrast: .standard,
            reduceMotion: false
        )
        let mid = OnboardingInterpolationEngine.crystalPose(
            at: 0.5,
            selectedMode: .simple,
            scheme: .light,
            contrast: .standard,
            reduceMotion: false
        )
        let end = OnboardingInterpolationEngine.crystalPose(
            at: 1.0,
            selectedMode: .simple,
            scheme: .light,
            contrast: .standard,
            reduceMotion: false
        )
        let linearMidY = (start.normalizedY + end.normalizedY) / 2.0
        #expect(mid.normalizedY < linearMidY - 0.05)

        // Verify compass needle tilt responds to Simple vs. Advanced mode on Screen 7
        let simpleEnd = OnboardingInterpolationEngine.crystalPose(
            at: 6.0,
            selectedMode: .simple,
            scheme: .light,
            contrast: .standard,
            reduceMotion: false
        )
        let advancedEnd = OnboardingInterpolationEngine.crystalPose(
            at: 6.0,
            selectedMode: .advanced,
            scheme: .light,
            contrast: .standard,
            reduceMotion: false
        )
        #expect(simpleEnd.rotationDegrees < 270.0)
        #expect(advancedEnd.rotationDegrees > 270.0)
        #expect(abs((advancedEnd.rotationDegrees - simpleEnd.rotationDegrees) - 28.0) < 0.01)
    }

    @Test("Overscroll clamping, circular progress ring monotonicity, CTA expansion, and non-zero entry scale")
    func clampingProgressRingAndLayerScale() {
        #expect(OnboardingInterpolationEngine.clampedProgress(-0.75) == 0.0)
        #expect(OnboardingInterpolationEngine.clampedProgress(9.5) == 6.0)
        #expect(OnboardingInterpolationEngine.clampedProgress(.nan) == 0.0)

        var previousTrim: CGFloat = 0
        for step in stride(from: 0.0, through: 6.0, by: 0.25) {
            let trim = OnboardingInterpolationEngine.ringTrim(at: CGFloat(step))
            #expect(trim > previousTrim)
            previousTrim = trim
        }
        #expect(abs(OnboardingInterpolationEngine.ringTrim(at: 0.0) - (1.0 / 7.0)) < 0.0001)
        #expect(abs(OnboardingInterpolationEngine.ringTrim(at: 6.0) - 1.0) < 0.0001)

        #expect(OnboardingInterpolationEngine.finalCTAExpansion(at: 4.9) == 0.0)
        #expect(OnboardingInterpolationEngine.finalCTAExpansion(at: 6.0) == 1.0)

        // Interactive pages compact the circular stage smoothly compared to story pages
        let storyDiameter = OnboardingInterpolationEngine.stageDiameter(at: 2.0, viewportHeight: 852)
        let interactiveDiameter = OnboardingInterpolationEngine.stageDiameter(at: 5.5, viewportHeight: 852)
        #expect(storyDiameter > interactiveDiameter + 40)

        // Non-zero entry scale invariant: scene layers never shrink below 0.88
        for offset in stride(from: -1.5, through: 1.5, by: 0.1) {
            let transform = OnboardingInterpolationEngine.sceneLayerTransform(
                stepIndex: 2,
                progress: CGFloat(2.0 + offset),
                parallaxFactor: 1.2,
                reduceMotion: false
            )
            #expect(transform.scale >= 0.88)
            #expect(transform.opacity >= 0.0 && transform.opacity <= 1.0)
        }
    }

    @Test("WCAG 2.1 contrast holds across all 121 mid-swipe color blends in Light/Dark and Standard/Increased contrast")
    func wcagContrastAcrossSwipeContinuum() {
        let schemes: [ColorScheme] = [.light, .dark]
        let contrasts: [ColorSchemeContrast] = [.standard, .increased]

        for scheme in schemes {
            for contrast in contrasts {
                let primaryInk = OnboardingInterpolationEngine.primaryInkRGB(scheme: scheme, contrast: contrast)
                let secondaryInk = OnboardingInterpolationEngine.secondaryInkRGB(scheme: scheme, contrast: contrast)

                for sample in 0...120 {
                    let progress = CGFloat(sample) * 0.05
                    let backdrop = OnboardingInterpolationEngine.backdropRGB(
                        at: progress,
                        scheme: scheme,
                        contrast: contrast
                    )
                    let accent = OnboardingInterpolationEngine.accentRGB(
                        at: progress,
                        scheme: scheme,
                        contrast: contrast
                    )

                    let primaryRatio = SaltContrastCalculator.contrastRatio(between: primaryInk, and: backdrop)
                    let secondaryRatio = SaltContrastCalculator.contrastRatio(between: secondaryInk, and: backdrop)
                    let accentRatio = SaltContrastCalculator.contrastRatio(between: accent, and: backdrop)

                    #expect(primaryRatio >= 7.0)
                    #expect(secondaryRatio >= 7.0)
                    if contrast == .increased {
                        #expect(accentRatio >= 7.0)
                    } else {
                        #expect(accentRatio >= 4.5)
                    }
                }
            }
        }
    }

    @Test("Reduce Motion removes lateral parallax and crystal spin while retaining smooth opacity crossfade")
    func reduceMotionCompliance() {
        let midPose = OnboardingInterpolationEngine.crystalPose(
            at: 2.5,
            selectedMode: .advanced,
            scheme: .light,
            contrast: .standard,
            reduceMotion: true
        )
        #expect(midPose.normalizedX == 0)
        #expect(midPose.rotationDegrees == 0)

        let layer = OnboardingInterpolationEngine.sceneLayerTransform(
            stepIndex: 2,
            progress: 2.4,
            parallaxFactor: 1.25,
            reduceMotion: true
        )
        #expect(layer.normalizedOffsetX == 0)
        #expect(layer.normalizedOffsetY == 0)
        #expect(layer.scale == 1.0)
        #expect(layer.opacity > 0.2 && layer.opacity < 0.9)
    }
}
