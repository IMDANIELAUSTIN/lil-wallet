//
//  AppIconManagerTests.swift
//  SaltTests
//
//  Swift Testing suite for SaltAppIcon catalog integrity, Pro gating policy, and AppIconManager.
//

import CoreGraphics
import Foundation
import Testing
@testable import Salt

@MainActor
private final class MockAlternateIconController: AlternateIconControlling {
    var supportsAlternateIcons: Bool = true
    var alternateIconName: String? = nil
    var setCalls: [String?] = []
    var errorToThrow: Error? = nil

    func setAlternateIconName(_ alternateIconName: String?) async throws {
        setCalls.append(alternateIconName)
        if let errorToThrow {
            throw errorToThrow
        }
        self.alternateIconName = alternateIconName
    }
}

private enum MockIconError: LocalizedError {
    case simulatedFailure

    var errorDescription: String? {
        "Simulated icon change failure"
    }
}

@Suite("App Icon Catalog, Pro Gating & Manager")
@MainActor
struct AppIconManagerTests {

    @Test("Catalog defines Default plus 10 unique alternate icons and previews")
    func catalogIntegrity() {
        #expect(SaltAppIcon.allCases.count == 11)
        #expect(SaltAppIcon.default.displayName == "Default")
        #expect(SaltAppIcon.default.alternateIconName == nil)
        #expect(SaltAppIcon.default.isProFeature == false)
        #expect(SaltAppIcon.banksOfAmerica.displayName == "Banks of North America")
        #expect(SaltAppIcon.americanCurrent.displayName == "American Current")
        #expect(SaltAppIcon.from(alternateIconName: "AppIconAmericanCurrent") == .americanCurrent)
        #expect(SaltAppIcon.cheeseCheck.displayName == "Cheese Check")
        #expect(SaltAppIcon.from(alternateIconName: "AppIconCheeseCheck") == .cheeseCheck)
        #expect(SaltAppIcon.dollar1804.displayName == "1804 Dollar")
        #expect(SaltAppIcon.from(alternateIconName: "AppIcon1804Dollar") == .dollar1804)

        let alternateNames = SaltAppIcon.alternateIconNames
        #expect(alternateNames.count == 10)
        #expect(Set(alternateNames).count == 10)
        #expect(alternateNames.allSatisfy { !$0.isEmpty })

        let previewNames = SaltAppIcon.allCases.map(\.previewImageName)
        #expect(Set(previewNames).count == 11)

        for icon in SaltAppIcon.allCases {
            #expect(SaltAppIcon.from(alternateIconName: icon.alternateIconName) == icon)
        }
        #expect(SaltAppIcon.from(alternateIconName: nil) == .default)
        #expect(SaltAppIcon.from(alternateIconName: "") == .default)
        #expect(SaltAppIcon.from(alternateIconName: "UnknownIcon") == .default)
    }

    @Test("Alternate icons are unlocked for free while requiresProForAlternateIcons is false")
    func freePreviewAccessPolicy() {
        #expect(SaltFeatureAccessPolicy.requiresProForAlternateIcons == false)
        for icon in SaltAppIcon.allCases {
            #expect(SaltFeatureAccessPolicy.isAlternateIconUnlocked(icon, isProUnlocked: false) == true)
        }
    }

    @Test("When Pro gating is enabled, only Default is unlocked without Pro and all unlock with Pro")
    func proGatingPolicy() async {
        let controller = MockAlternateIconController()
        let manager = AppIconManager(controller: controller, requiresProForAlternateIcons: true)

        #expect(manager.isLocked(.default, isProUnlocked: false) == false)
        #expect(manager.isLocked(.wheatPenny, isProUnlocked: false) == true)
        #expect(manager.isLocked(.wheatPenny, isProUnlocked: true) == false)

        let lockedOutcome = await manager.select(.wheatPenny, isProUnlocked: false)
        #expect(lockedOutcome == .requiresPro)
        #expect(controller.setCalls.isEmpty)
        #expect(manager.currentIcon == .default)

        let unlockedOutcome = await manager.select(.wheatPenny, isProUnlocked: true)
        #expect(unlockedOutcome == .applied(.wheatPenny))
        #expect(controller.setCalls == ["AppIconWheatPenny"])
        #expect(manager.currentIcon == .wheatPenny)
    }

    @Test("Selecting icons updates controller, avoids redundant calls, and reverts to nil for Default")
    func selectionAndRevert() async {
        let controller = MockAlternateIconController()
        let manager = AppIconManager(controller: controller, requiresProForAlternateIcons: false)

        let outcome1 = await manager.select(.banksOfAmerica, isProUnlocked: false)
        #expect(outcome1 == .applied(.banksOfAmerica))
        #expect(manager.currentIcon == .banksOfAmerica)
        #expect(controller.setCalls == ["AppIconBanksOfAmerica"])

        // Selecting already-active icon is a no-op
        let outcomeSame = await manager.select(.banksOfAmerica, isProUnlocked: false)
        #expect(outcomeSame == .alreadyActive)
        #expect(controller.setCalls.count == 1)

        // Reverting to Default passes nil
        let outcomeDefault = await manager.select(.default, isProUnlocked: false)
        #expect(outcomeDefault == .applied(.default))
        #expect(manager.currentIcon == .default)
        #expect(controller.setCalls == ["AppIconBanksOfAmerica", nil])
    }

    @Test("Unsupported device returns .unsupported without calling setAlternateIconName")
    func unsupportedDevice() async {
        let controller = MockAlternateIconController()
        controller.supportsAlternateIcons = false
        let manager = AppIconManager(controller: controller, requiresProForAlternateIcons: false)

        let outcome = await manager.select(.unitedExpress, isProUnlocked: false)
        #expect(outcome == .unsupported)
        #expect(controller.setCalls.isEmpty)
        #expect(manager.currentIcon == .default)
        #expect(manager.lastErrorMessage != nil)
    }

    @Test("Controller error returns .failed and preserves currentIcon")
    func controllerFailurePreservesCurrentIcon() async {
        let controller = MockAlternateIconController()
        controller.errorToThrow = MockIconError.simulatedFailure
        let manager = AppIconManager(controller: controller, requiresProForAlternateIcons: false)

        let outcome = await manager.select(.silverDollar, isProUnlocked: false)
        #expect(outcome == .failed("Simulated icon change failure"))
        #expect(manager.currentIcon == .default)
        #expect(manager.lastErrorMessage == "Simulated icon change failure")
    }

    @Test("syncWithSystem reconciles currentIcon with controller state")
    func syncWithSystem() {
        let controller = MockAlternateIconController()
        let manager = AppIconManager(controller: controller, requiresProForAlternateIcons: false)
        #expect(manager.currentIcon == .default)

        controller.alternateIconName = "AppIconShieldPenny"
        manager.syncWithSystem()
        #expect(manager.currentIcon == .shieldPenny)

        controller.alternateIconName = "NonExistent"
        manager.syncWithSystem()
        #expect(manager.currentIcon == .default)
    }

    @Test("AppIconSquircleShape matches iOS 26 squircle bounds and corner inset")
    func squircleShapeGeometry() {
        let path = AppIconSquircleShape().path(in: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(!path.isEmpty)
        let bounds = path.boundingRect
        #expect(bounds.minX >= 0 && bounds.minY >= 0)
        #expect(bounds.maxX <= 100 && bounds.maxY <= 100)
        #expect(path.contains(CGPoint(x: 50, y: 50)))
        #expect(!path.contains(CGPoint(x: 1, y: 1)))
        #expect(path.contains(CGPoint(x: 8.5, y: 8.5)))
        #expect(!path.contains(CGPoint(x: 6.5, y: 6.5)))
    }
}
