//
//  SaltExperienceMode.swift
//  Salt
//
//  Manages Simple Mode (Simulated UBI Paper Trading) vs. Advanced Mode (Real Assets & TradFi).
//

import Foundation
import Observation

enum SaltExperienceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case simple
    case advanced

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .simple: return "Simple Mode"
        case .advanced: return "Advanced Mode"
        }
    }

    var badgeLabel: String {
        switch self {
        case .simple: return "Simulated UBI"
        case .advanced: return "Live & Connected"
        }
    }

    var subtitle: String {
        switch self {
        case .simple:
            return "Practice with recurring simulated Universal Basic Income ($1,000/cycle) across Bonds, ETFs, Stocks, Bitcoin, Ethereum, and Stablecoins—zero financial risk."
        case .advanced:
            return "Connect real on-chain wallets (Mainnet or Testnet) and securely link Traditional Finance accounts via Plaid for a unified Abstracted Net Worth."
        }
    }

    var symbolName: String {
        switch self {
        case .simple: return "graduationcap.fill"
        case .advanced: return "building.columns.fill"
        }
    }
}

@MainActor
@Observable
final class SaltExperienceModeStore {
    static let shared = SaltExperienceModeStore()

    private static let defaultsKey = "salt.experienceMode.v1"

    private(set) var mode: SaltExperienceMode

    init(defaults: UserDefaults = .standard) {
        if let raw = defaults.string(forKey: Self.defaultsKey),
           let parsed = SaltExperienceMode(rawValue: raw) {
            self.mode = parsed
        } else {
            self.mode = .simple
        }
    }

    func setMode(_ newMode: SaltExperienceMode, defaults: UserDefaults = .standard) {
        guard mode != newMode else { return }
        mode = newMode
        defaults.set(newMode.rawValue, forKey: Self.defaultsKey)

        if newMode == .simple {
            // Safeguard: keep underlying on-chain rails on testnet while practicing in Simple Mode.
            SaltBackendConfig.networkEnvironment = .testnet
        }
    }
}
