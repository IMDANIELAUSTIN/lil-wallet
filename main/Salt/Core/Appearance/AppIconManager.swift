//
//  AppIconManager.swift
//  Salt
//
//  Created by Daniel Lee Austin on 12/15/26.
//

import Foundation
import Observation
import UIKit

/// Centralized feature access policy for Salt Pro capabilities.
enum SaltFeatureAccessPolicy: Sendable {
    /// Master switch for alternate app icons monetization.
    /// Keep `false` while refining the feature; flip to `true` to require Salt Pro.
    static let requiresProForAlternateIcons: Bool = false

    static func isAlternateIconUnlocked(
        _ icon: SaltAppIcon,
        isProUnlocked: Bool,
        requiresPro: Bool = requiresProForAlternateIcons
    ) -> Bool {
        !icon.isProFeature || !requiresPro || isProUnlocked
    }
}

/// All selectable app icons in Salt, ordered for the visual icon picker grid.
enum SaltAppIcon: String, CaseIterable, Identifiable, Hashable, Sendable {
    case `default` = "Default"
    case banksOfAmerica = "AppIconBanksOfAmerica"
    case foundIt = "AppIconFoundIt"
    case unitedExpress = "AppIconUnitedExpress"
    case americanCurrent = "AppIconAmericanCurrent"
    case cheeseCheck = "AppIconCheeseCheck"
    case wheatPenny = "AppIconWheatPenny"
    case memorialPenny = "AppIconMemorialPenny"
    case shieldPenny = "AppIconShieldPenny"
    case silverDollar = "AppIconSilverDollar"
    case dollar1804 = "AppIcon1804Dollar"

    var id: String { rawValue }

    /// The `CFBundleAlternateIcons` key passed to `UIApplication.shared.setAlternateIconName(_:)`,
    /// or `nil` to revert to the primary `Salt.icon`.
    var alternateIconName: String? {
        switch self {
        case .default:
            return nil
        default:
            return rawValue
        }
    }

    var displayName: String {
        switch self {
        case .default:
            return "Default"
        case .banksOfAmerica:
            return "Banks of North America"
        case .foundIt:
            return "Found It"
        case .unitedExpress:
            return "United Express"
        case .americanCurrent:
            return "American Current"
        case .cheeseCheck:
            return "Cheese Check"
        case .wheatPenny:
            return "Wheat Penny"
        case .memorialPenny:
            return "Memorial Penny"
        case .shieldPenny:
            return "Shield Penny"
        case .silverDollar:
            return "Silver Dollar"
        case .dollar1804:
            return "1804 Dollar"
        }
    }

    var previewImageName: String {
        switch self {
        case .default:
            return "AppIconPreviewDefault"
        case .banksOfAmerica:
            return "AppIconPreviewBanksOfAmerica"
        case .foundIt:
            return "AppIconPreviewFoundIt"
        case .unitedExpress:
            return "AppIconPreviewUnitedExpress"
        case .americanCurrent:
            return "AppIconPreviewAmericanCurrent"
        case .cheeseCheck:
            return "AppIconPreviewCheeseCheck"
        case .wheatPenny:
            return "AppIconPreviewWheatPenny"
        case .memorialPenny:
            return "AppIconPreviewMemorialPenny"
        case .shieldPenny:
            return "AppIconPreviewShieldPenny"
        case .silverDollar:
            return "AppIconPreviewSilverDollar"
        case .dollar1804:
            return "AppIconPreview1804Dollar"
        }
    }

    /// Whether this icon is gated by Salt Pro when `SaltFeatureAccessPolicy.requiresProForAlternateIcons` is enabled.
    var isProFeature: Bool {
        self != .default
    }

    static var alternateIconNames: [String] {
        allCases.compactMap(\.alternateIconName)
    }

    static func from(alternateIconName: String?) -> SaltAppIcon {
        guard let alternateIconName, !alternateIconName.isEmpty else {
            return .default
        }
        return allCases.first { $0.alternateIconName == alternateIconName } ?? .default
    }
}

/// Abstraction over `UIApplication` alternate icon APIs for unit testing.
@MainActor
protocol AlternateIconControlling: AnyObject {
    var supportsAlternateIcons: Bool { get }
    var alternateIconName: String? { get }
    func setAlternateIconName(_ alternateIconName: String?) async throws
}

@MainActor
final class UIApplicationAlternateIconController: AlternateIconControlling {
    var supportsAlternateIcons: Bool {
        UIApplication.shared.supportsAlternateIcons
    }

    var alternateIconName: String? {
        UIApplication.shared.alternateIconName
    }

    func setAlternateIconName(_ alternateIconName: String?) async throws {
        try await UIApplication.shared.setAlternateIconName(alternateIconName)
    }
}

/// Manages Salt's active Home Screen app icon, system sync, and Pro entitlement gating.
@MainActor
@Observable
final class AppIconManager {
    enum SelectionOutcome: Equatable {
        case applied(SaltAppIcon)
        case alreadyActive
        case requiresPro
        case unsupported
        case failed(String)
    }

    static let shared = AppIconManager()

    private(set) var currentIcon: SaltAppIcon
    private(set) var pendingIcon: SaltAppIcon?
    private(set) var lastErrorMessage: String?

    var isUpdating: Bool {
        pendingIcon != nil
    }

    var supportsAlternateIcons: Bool {
        controller.supportsAlternateIcons
    }

    let requiresProForAlternateIcons: Bool

    private let controller: any AlternateIconControlling

    init(
        controller: any AlternateIconControlling = UIApplicationAlternateIconController(),
        requiresProForAlternateIcons: Bool = SaltFeatureAccessPolicy.requiresProForAlternateIcons
    ) {
        self.controller = controller
        self.requiresProForAlternateIcons = requiresProForAlternateIcons
        self.currentIcon = SaltAppIcon.from(alternateIconName: controller.alternateIconName)
    }

    /// Reconciles `currentIcon` with the live `UIApplication.shared.alternateIconName`.
    func syncWithSystem() {
        currentIcon = SaltAppIcon.from(alternateIconName: controller.alternateIconName)
    }

    func isLocked(_ icon: SaltAppIcon, isProUnlocked: Bool) -> Bool {
        !SaltFeatureAccessPolicy.isAlternateIconUnlocked(
            icon,
            isProUnlocked: isProUnlocked,
            requiresPro: requiresProForAlternateIcons
        )
    }

    @discardableResult
    func select(_ icon: SaltAppIcon, isProUnlocked: Bool) async -> SelectionOutcome {
        if icon == currentIcon {
            return .alreadyActive
        }

        if isLocked(icon, isProUnlocked: isProUnlocked) {
            return .requiresPro
        }

        guard controller.supportsAlternateIcons else {
            let message = "Alternate app icons are not supported on this device."
            lastErrorMessage = message
            return .unsupported
        }

        guard !isUpdating else {
            return .alreadyActive
        }

        pendingIcon = icon
        lastErrorMessage = nil
        defer { pendingIcon = nil }

        do {
            try await controller.setAlternateIconName(icon.alternateIconName)
            currentIcon = icon
            return .applied(icon)
        } catch {
            let message = error.localizedDescription
            lastErrorMessage = message
            return .failed(message)
        }
    }

    func clearError() {
        lastErrorMessage = nil
    }
}
