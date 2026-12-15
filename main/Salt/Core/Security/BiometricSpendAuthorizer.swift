//
//  BiometricSpendAuthorizer.swift
//  Salt
//
//  Native iOS LocalAuthentication gate (`deviceOwnerAuthentication` -> Face ID / Touch ID
//  with automatic device Passcode fallback) guarding every on-device transaction signature.
//

import Foundation
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

enum BiometricAuthError: LocalizedError, Sendable {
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
    @MainActor
    static func authorizeSpend(reason: String) async throws {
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
