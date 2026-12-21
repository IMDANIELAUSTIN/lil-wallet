//
//  BiometricSpendAuthorizer.swift
//  Salt
//
//  Native iOS LocalAuthentication gate (`deviceOwnerAuthentication` -> Face ID / Touch ID
//  with automatic device Passcode fallback) guarding transfers, exchanges, sends, payments,
//  NFC card writes, Bluetooth transfers, and incoming token claims (100% offline-capable).
//

import Foundation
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
