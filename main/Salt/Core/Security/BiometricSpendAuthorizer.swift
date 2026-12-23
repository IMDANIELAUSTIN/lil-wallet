//
//  BiometricSpendAuthorizer.swift
//  Salt
//
//  Native iOS LocalAuthentication gate (`deviceOwnerAuthentication` -> Face ID / Touch ID
//  with automatic device Passcode fallback) guarding transfers, exchanges, sends, payments,
//  NFC card writes, Bluetooth transfers, and incoming token claims (100% offline-capable).
//

import Foundation
import Observation
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

enum SaltAuthAction: String, Sendable {
    case send
    case transfer
    case exchange
    case payment
    case nfcCardWrite
    case receiveOrClaim
    case bluetoothTransfer
    case recoveryReveal
    case advancedModeAccess

    /// Seed phrase / recovery reveal ALWAYS requires on-device authentication regardless of the
    /// user's transaction convenience toggle.
    var isMandatoryRegardlessOfToggle: Bool {
        self == .recoveryReveal
    }
}

enum BiometricAuthError: LocalizedError, Equatable, Sendable {
    case authenticationUnavailable(String)
    case userCancelledOrFailed(String)

    var errorDescription: String? {
        switch self {
        case .authenticationUnavailable(let detail):
            return "Device authentication unavailable: \(detail)"
        case .userCancelledOrFailed(let detail):
            return detail
        }
    }
}

enum BiometricSpendAuthorizer {
    /// Deterministic test hook allowing automated unit tests to verify ON/approved,
    /// ON/rejected, and OFF/bypassed auth paths without popping Simulator system prompts.
    @MainActor
    static var testAuthOverride: (@MainActor (SaltAuthAction, String) async throws -> Void)?

    /// Backwards-compatible convenience entry point honoring the user's global
    /// `requireAuthForAllTransactions` setting for payment/spend actions.
    @MainActor
    static func authorizeSpend(reason: String) async throws {
        try await authorizeIfRequired(action: .payment, reason: reason)
    }

    @MainActor
    static func authorizeIfRequired(
        action: SaltAuthAction,
        reason: String,
        preferences: SaltSecurityPreferences = .shared
    ) async throws {
        if !action.isMandatoryRegardlessOfToggle && !preferences.requireAuthForAllTransactions {
            return
        }

        try await authenticateDeviceOwner(action: action, reason: reason)
    }

    /// Always performs device-owner authentication, independent of the transaction preference.
    @MainActor
    static func authenticateDeviceOwner(action: SaltAuthAction, reason: String) async throws {

        if let override = testAuthOverride {
            try await override(action, reason)
            return
        }

        #if canImport(LocalAuthentication)
        let context = LAContext()
        context.localizedFallbackTitle = "Use Device Passcode"

        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            throw BiometricAuthError.authenticationUnavailable(
                authError?.localizedDescription ?? "Enable Face ID, Touch ID, or a device passcode in iOS Settings."
            )
        }

        do {
            let approved = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            guard approved else {
                throw BiometricAuthError.userCancelledOrFailed("Transaction authorization was not approved.")
            }
        } catch {
            throw BiometricAuthError.userCancelledOrFailed(error.localizedDescription)
        }
        #else
        throw BiometricAuthError.authenticationUnavailable("LocalAuthentication is unavailable on this platform.")
        #endif
    }
}

@MainActor
@Observable
final class SaltAdvancedModeAccess {
    static let shared = SaltAdvancedModeAccess()

    @ObservationIgnored private let preferences: SaltSecurityPreferences
    private(set) var isAuthenticated = false
    private(set) var isAuthenticating = false
    private(set) var lastErrorMessage: String?

    init(preferences: SaltSecurityPreferences = .shared) {
        self.preferences = preferences
    }

    func authenticateForModeSwitch() async -> Bool {
        guard preferences.requireAuthForAdvancedModeAccess else {
            isAuthenticated = true
            lastErrorMessage = nil
            return true
        }
        return await authenticate(reason: "Authenticate to open Advanced Mode and access your wallets.")
    }

    func ensureAdvancedModeAccess() async -> Bool {
        guard preferences.requireAuthForAdvancedModeAccess else {
            isAuthenticated = true
            lastErrorMessage = nil
            return true
        }
        guard !isAuthenticated else { return true }
        return await authenticate(reason: "Authenticate to access Advanced Mode and your wallets.")
    }

    func lockForBackground() {
        guard preferences.requireAuthForAdvancedModeAccess else { return }
        isAuthenticated = false
        lastErrorMessage = nil
    }

    private func authenticate(reason: String) async -> Bool {
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        lastErrorMessage = nil
        defer { isAuthenticating = false }

        do {
            try await BiometricSpendAuthorizer.authenticateDeviceOwner(action: .advancedModeAccess, reason: reason)
            isAuthenticated = true
            return true
        } catch {
            isAuthenticated = false
            lastErrorMessage = error.localizedDescription
            return false
        }
    }
}
