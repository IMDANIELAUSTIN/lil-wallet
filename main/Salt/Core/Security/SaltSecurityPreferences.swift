//
//  SaltSecurityPreferences.swift
//  Salt
//
//  Centralized user security preferences and automatic online eCash redemption monitor:
//  - `requireAuthForAllTransactions` (default: ON) enforces Face ID / Touch ID / device passcode
//    across all transfers, exchanges, sends, payments, NFC writes, Bluetooth transfers, and claims.
//  - `autoRedeemECashWhenOnline` (default: ON) automatically runs a zero-fee Cashu Mint Swap
//    (`NUT-03`) for pending offline eCash tokens whenever network connectivity is available,
//    keeping tokens safely stored on-device while offline.
//

import Foundation
import Network
import Observation

@MainActor
protocol ECashAutoRedemptionTarget: AnyObject {
    var pendingUnsettledReceiptIDs: [UUID] { get }
    @discardableResult
    func settlePendingReceipt(id: UUID) async throws -> UInt64
}

@MainActor
@Observable
final class SaltSecurityPreferences {
    static let shared = SaltSecurityPreferences()

    static let requireAuthForAllTransactionsKey = "salt.security.requireAuthForAllTransactions.v1"
    static let requireAuthForAdvancedModeAccessKey = "salt.security.requireAuthForAdvancedModeAccess.v1"
    static let autoRedeemECashWhenOnlineKey = "salt.cashu.autoRedeemWhenOnline.v1"

    private let defaults: UserDefaults

    /// Default ON: every transfer, exchange, send, payment, NFC write, Bluetooth transfer,
    /// and incoming token claim requires on-device Face ID / Touch ID / Passcode (works 100% offline).
    var requireAuthForAllTransactions: Bool {
        didSet {
            defaults.set(requireAuthForAllTransactions, forKey: Self.requireAuthForAllTransactionsKey)
        }
    }

    /// Default ON: protect live wallets and connected accounts when Advanced Mode is accessed.
    var requireAuthForAdvancedModeAccess: Bool {
        didSet {
            defaults.set(requireAuthForAdvancedModeAccess, forKey: Self.requireAuthForAdvancedModeAccessKey)
        }
    }

    /// Default ON: automatically redeems received Cashu eCash tokens into fresh settled satoshis
    /// via the issuing mint (`NUT-03` swap) whenever a data connection is available.
    /// While offline, tokens stay safely stored in Salt's encrypted on-device vault.
    var autoRedeemECashWhenOnline: Bool {
        didSet {
            defaults.set(autoRedeemECashWhenOnline, forKey: Self.autoRedeemECashWhenOnlineKey)
            if autoRedeemECashWhenOnline && defaults === UserDefaults.standard {
                Task { @MainActor in
                    _ = await CashuAutoRedemptionMonitor.shared.attemptAutoRedemptionIfEligible()
                }
            }
        }
    }

    init(userDefaults: UserDefaults = .standard) {
        self.defaults = userDefaults
        if userDefaults.object(forKey: Self.requireAuthForAllTransactionsKey) != nil {
            self.requireAuthForAllTransactions = userDefaults.bool(forKey: Self.requireAuthForAllTransactionsKey)
        } else {
            self.requireAuthForAllTransactions = true
        }

        if userDefaults.object(forKey: Self.requireAuthForAdvancedModeAccessKey) != nil {
            self.requireAuthForAdvancedModeAccess = userDefaults.bool(forKey: Self.requireAuthForAdvancedModeAccessKey)
        } else {
            self.requireAuthForAdvancedModeAccess = true
        }

        if userDefaults.object(forKey: Self.autoRedeemECashWhenOnlineKey) != nil {
            self.autoRedeemECashWhenOnline = userDefaults.bool(forKey: Self.autoRedeemECashWhenOnlineKey)
        } else {
            self.autoRedeemECashWhenOnline = true
        }
    }
}

@MainActor
@Observable
final class CashuAutoRedemptionMonitor {
    static let shared = CashuAutoRedemptionMonitor()

    private(set) var isNetworkOnline: Bool = false
    private(set) var isRedeeming: Bool = false
    private(set) var lastAutoRedemptionSummary: String?
    private(set) var lastAutoRedeemedAt: Date?

    private let monitorQueue = DispatchQueue(label: "com.astndsgn.salt.ecash.autoredemption", qos: .utility)
    private var pathMonitor: NWPathMonitor?
    private var isMonitoringStarted = false

    private init() {}

    func startMonitoring() {
        guard !isMonitoringStarted else { return }
        isMonitoringStarted = true

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = !self.isNetworkOnline
                self.isNetworkOnline = online
                if online && (wasOffline || !CashuWalletService.shared.pendingUnsettledReceiptIDs.isEmpty) {
                    _ = await self.attemptAutoRedemptionIfEligible()
                }
            }
        }
        pathMonitor = monitor
        monitor.start(queue: monitorQueue)
    }

    func stopMonitoring() {
        pathMonitor?.cancel()
        pathMonitor = nil
        isMonitoringStarted = false
    }

    /// Test helper to deterministically control connectivity state in unit tests.
    internal func setOnlineForTesting(_ online: Bool) {
        isNetworkOnline = online
    }

    @discardableResult
    func attemptAutoRedemptionIfEligible(
        target: ECashAutoRedemptionTarget? = nil,
        preferences: SaltSecurityPreferences? = nil,
        ignoreOnlineGate: Bool = false
    ) async -> UInt64 {
        let prefs = preferences ?? .shared
        guard prefs.autoRedeemECashWhenOnline else { return 0 }
        guard ignoreOnlineGate || isNetworkOnline else { return 0 }
        guard !isRedeeming else { return 0 }

        let engine = target ?? CashuWalletService.shared
        let pendingIDs = engine.pendingUnsettledReceiptIDs
        guard !pendingIDs.isEmpty else { return 0 }

        isRedeeming = true
        defer { isRedeeming = false }

        var totalSettled: UInt64 = 0
        var settledCount = 0

        for receiptID in pendingIDs {
            do {
                let settled = try await engine.settlePendingReceipt(id: receiptID)
                totalSettled += settled
                if settled > 0 {
                    settledCount += 1
                }
            } catch {
                // Keep any offline/transient failures safely on-device for the next online transition.
                continue
            }
        }

        if totalSettled > 0 {
            lastAutoRedeemedAt = Date()
            lastAutoRedemptionSummary = "Auto-redeemed +\(totalSettled) sats (\(settledCount) token\(settledCount == 1 ? "" : "s"))."
        }
        return totalSettled
    }

    func redeemAllPendingManually(
        target: ECashAutoRedemptionTarget? = nil
    ) async -> (settledSats: UInt64, errorMessage: String?) {
        guard !isRedeeming else { return (0, "Redemption already in progress.") }
        let engine = target ?? CashuWalletService.shared
        let pendingIDs = engine.pendingUnsettledReceiptIDs
        guard !pendingIDs.isEmpty else { return (0, nil) }

        isRedeeming = true
        defer { isRedeeming = false }

        var totalSettled: UInt64 = 0
        var lastError: String?

        for receiptID in pendingIDs {
            do {
                let settled = try await engine.settlePendingReceipt(id: receiptID)
                totalSettled += settled
            } catch {
                lastError = error.localizedDescription
            }
        }

        if totalSettled > 0 {
            lastAutoRedeemedAt = Date()
            lastAutoRedemptionSummary = "Redeemed +\(totalSettled) sats to settled wallet balance."
        }
        return (totalSettled, lastError)
    }
}
