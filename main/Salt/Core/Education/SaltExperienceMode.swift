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

    static let defaultsKey = "salt.experienceMode.v1"
    private static let previousNetworkKey = "salt.experienceMode.previousNetwork.v1"
    private static let restoresNetworkKey = "salt.experienceMode.restoresNetwork.v1"
    private static let selectedNetworkForAdvancedKey = "salt.experienceMode.selectedNetworkForAdvanced.v1"

    private let defaults: UserDefaults
    private(set) var mode: SaltExperienceMode

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.defaultsKey),
           let parsed = SaltExperienceMode(rawValue: raw) {
            self.mode = parsed
        } else {
            self.mode = .simple
        }
    }

    func setMode(_ newMode: SaltExperienceMode) {
        guard mode != newMode else { return }

        if newMode == .simple {
            defaults.set(SaltBackendConfig.networkEnvironment(defaults: defaults).rawValue, forKey: Self.previousNetworkKey)
            defaults.set(true, forKey: Self.restoresNetworkKey)
            applyNetworkEnvironment(.testnet)
        } else {
            if let selectedRaw = defaults.string(forKey: Self.selectedNetworkForAdvancedKey),
               let selectedNetwork = SaltNetworkEnvironment(rawValue: selectedRaw) {
                applyNetworkEnvironment(selectedNetwork)
            } else if defaults.bool(forKey: Self.restoresNetworkKey),
                      let raw = defaults.string(forKey: Self.previousNetworkKey),
                      let previousNetwork = SaltNetworkEnvironment(rawValue: raw) {
                applyNetworkEnvironment(previousNetwork)
            }
        }

        defaults.set(newMode.rawValue, forKey: Self.defaultsKey)
        mode = newMode
        if newMode == .advanced {
            defaults.removeObject(forKey: Self.previousNetworkKey)
            defaults.removeObject(forKey: Self.restoresNetworkKey)
            defaults.removeObject(forKey: Self.selectedNetworkForAdvancedKey)
        }
    }

    /// Applies a user-selected network. A choice made in Simple Mode overrides the
    /// temporary testnet selection and must carry into Advanced Mode.
    func selectNetworkEnvironment(_ environment: SaltNetworkEnvironment) {
        if mode == .simple {
            defaults.removeObject(forKey: Self.previousNetworkKey)
            defaults.removeObject(forKey: Self.restoresNetworkKey)
            defaults.set(environment.rawValue, forKey: Self.selectedNetworkForAdvancedKey)
            return
        }
        applyNetworkEnvironment(environment)
    }

    private func applyNetworkEnvironment(_ environment: SaltNetworkEnvironment) {
        SaltBackendConfig.setNetworkEnvironment(environment, defaults: defaults)
        guard defaults === UserDefaults.standard else { return }
        BitcoinWalletService.shared.syncWithGlobalEnvironment(environment)
        CashuWalletService.shared.syncWithGlobalEnvironment(environment)
        EthereumWalletService.shared.selectedChain = environment == .mainnet ? .mainnet : .sepolia
    }
}
