//
//  SaltTipCoordinator.swift
//  Salt
//
//  Coordinates sequential native TipKit presentation across Salt's Home flow
//  and suspends popovers cleanly before presenting expandable Lesson sheets.
//

import Foundation
import Observation
import TipKit

enum SaltTipParameters {
    @Parameter
    static var onboardingCompleted: Bool = false

    @Parameter
    static var activeTourStep: Int = 0

    @Parameter
    static var isSheetSuspended: Bool = false
}

@MainActor
@Observable
final class SaltTipCoordinator {
    static let shared = SaltTipCoordinator()

    private static let tourStepDefaultsKey = "salt.tipTour.step.v1"
    private static let onboardingDefaultsKey = "salt.onboarding.completed.v1"

    var activeLesson: SaltLesson?
    var showAcademyHub: Bool = false
    var showAddWalletFromTour: Bool = false
    private(set) var tourStep: Int = 0
    private var hasConfiguredTipKit = false
    private var pendingResumeStep: Int?

    var isTourActive: Bool {
        tourStep >= 1 && tourStep <= 7
    }

    private init() {}

    func configureTipKit() {
        let args = CommandLine.arguments
        if args.contains("-resetTips") {
            try? Tips.resetDatastore()
            UserDefaults.standard.set(1, forKey: Self.tourStepDefaultsKey)
        }

        if !hasConfiguredTipKit {
            try? Tips.configure([
                .displayFrequency(.immediate),
                .datastoreLocation(.applicationDefault)
            ])
            hasConfiguredTipKit = true
        }

        let onboarded = UserDefaults.standard.bool(forKey: Self.onboardingDefaultsKey) || args.contains("-skipOnboarding")
        let savedStep = UserDefaults.standard.integer(forKey: Self.tourStepDefaultsKey)
        let effectiveStep = onboarded ? (savedStep == 0 ? 1 : savedStep) : 0

        SaltTipParameters.onboardingCompleted = onboarded
        SaltTipParameters.isSheetSuspended = false
        setTourStep(effectiveStep)
    }

    func completeOnboardingAndStartTour() {
        UserDefaults.standard.set(true, forKey: Self.onboardingDefaultsKey)
        SaltTipParameters.onboardingCompleted = true
        SaltTipParameters.isSheetSuspended = false
        setTourStep(1)
    }

    func openLesson(id: String, fromTourStep step: Int? = nil) {
        guard let lesson = SaltCurriculumCatalog.lesson(id: id) else { return }
        pendingResumeStep = step

        Task { @MainActor in
            if step != nil {
                // Suspend active popoverTip before presenting a sheet to prevent UIKit presentation collisions.
                SaltTipParameters.isSheetSuspended = true
                try? await Task.sleep(for: .milliseconds(180))
            }
            self.activeLesson = lesson
        }
    }

    func handleLessonSheetDismissed() {
        SaltTipParameters.isSheetSuspended = false
        if let step = pendingResumeStep {
            pendingResumeStep = nil
            if tourStep == step {
                setTourStep(step)
            }
        }
    }

    func advanceTour(from step: Int) {
        let next = min(step + 1, 8)
        setTourStep(next)
    }

    func dismissTourStep(_ step: Int) {
        advanceTour(from: step)
    }

    func completeTourAndOpenAddWallet() {
        setTourStep(8)
        Task { @MainActor in
            SaltTipParameters.isSheetSuspended = true
            try? await Task.sleep(for: .milliseconds(160))
            SaltTipParameters.isSheetSuspended = false
            self.showAddWalletFromTour = true
        }
    }

    func resetAndReplayTour() async {
        try? Tips.resetDatastore()
        UserDefaults.standard.set(true, forKey: Self.onboardingDefaultsKey)
        SaltTipParameters.onboardingCompleted = true
        SaltTipParameters.isSheetSuspended = false
        setTourStep(1)
    }

    private func setTourStep(_ step: Int) {
        tourStep = step
        SaltTipParameters.activeTourStep = step
        UserDefaults.standard.set(step, forKey: Self.tourStepDefaultsKey)
    }
}
