//
//  CashuMintEnvironment.swift
//  Salt
//
//  Strict 4-environment isolation (`localMock`, `testnut`, `selfHostedDev`, `production`),
//  per-mint exposure caps, explicit custodial risk disclosures, NUT-10/11/12 capability
//  snapshots, 4-state offline-vs-settled accounting, and custody-labeled eCash engine seam.
//

import Foundation

/// Four strictly isolated Cashu mint environments so zero-value development and
/// Testnut experiments can never share SQLite stores, keys, or proofs with real funds.
enum CashuMintEnvironment: String, CaseIterable, Codable, Identifiable, Sendable {
    case localMock
    case testnut
    case selfHostedDev
    case production

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .localMock:
            return "Local Mock ($0)"
        case .testnut:
            return "Testnut ($0 Simulated)"
        case .selfHostedDev:
            return "Self-Hosted Dev ($0)"
        case .production:
            return "Mainnet Custodial"
        }
    }

    var shortBadge: String {
        switch self {
        case .localMock: return "MOCK"
        case .testnut: return "TESTNUT"
        case .selfHostedDev: return "LOCAL DEV"
        case .production: return "MAINNET"
        }
    }

    var defaultMintURL: String {
        switch self {
        case .localMock:
            return "https://local.mock.cashu.salt"
        case .testnut:
            return "https://testnut.cashu.space"
        case .selfHostedDev:
            return "http://127.0.0.1:3338"
        case .production:
            return "https://mint.minibits.cash/Bitcoin"
        }
    }

    /// True for all zero-monetary-value environments (local mock, Testnut, local FakeWallet).
    var isZeroValueTestEnvironment: Bool {
        self != .production
    }

    /// Dedicated subfolder name under `SaltVault/Cashu/` to isolate SQLite DBs & keys.
    var storageNamespace: String {
        switch self {
        case .localMock: return "env_local_mock"
        case .testnut: return "env_testnut"
        case .selfHostedDev: return "env_self_hosted_dev"
        case .production: return "env_production"
        }
    }

    var defaultExposureCapSats: UInt64 {
        switch self {
        case .localMock: return 10_000_000
        case .testnut: return 1_000_000
        case .selfHostedDev: return 1_000_000
        case .production: return 250_000
        }
    }

    var environmentSummary: String {
        switch self {
        case .localMock:
            return "Deterministic on-device Cashu simulator for zero-cost UI and NFC testing. No network calls or real sats."
        case .testnut:
            return "Public Cashu testing mint (testnut.cashu.space) using simulated Lightning. Tokens have zero monetary value and may reset."
        case .selfHostedDev:
            return "Connects to your local Nutshell or CDK FakeWallet mint (e.g., cdk-mintd on 127.0.0.1:3338) with isolated test keys."
        case .production:
            return "Real Bitcoin-backed custodial Cashu mint. Subject to mint solvency, operator honesty, and exposure limits."
        }
    }
}

/// Explicit custody classification separating single-operator Cashu mints from
/// a future distributed-custody Fedimint federation engine.
enum ECashCustodyModel: String, Codable, Equatable, Sendable {
    case custodialSingleMint
    case distributedCustodyFedimint

    var label: String {
        switch self {
        case .custodialSingleMint:
            return "Custodial Mint Issuer (Not Self-Custody)"
        case .distributedCustodyFedimint:
            return "Distributed Custody Federation (Not Self-Custody)"
        }
    }

    var disclosure: String {
        switch self {
        case .custodialSingleMint:
            return "Cashu mints are single-operator custodial issuers. P2PK locks protect tokens from theft in transit, but do not protect against mint insolvency or shutdown. Keep balances below your exposure cap and sweep larger amounts to self-custodial Bitcoin."
        case .distributedCustodyFedimint:
            return "Fedimint distributes reserve custody across threshold-signing guardians (e.g., 3-of-4). This reduces single-operator risk but remains distributed custody subject to guardian collusion, outages, or liquidity delays."
        }
    }
}

/// Verified NUT capability snapshot fetched from a mint's `/v1/info` endpoint (or Cdk `fetchMintInfo`).
struct MintCapabilitySnapshot: Codable, Equatable, Sendable {
    let mintURL: String
    let mintName: String?
    let nut07Supported: Bool
    let nut10Supported: Bool
    let nut11Supported: Bool
    let nut12Supported: Bool
    let nut14Supported: Bool
    let verifiedAt: Date

    /// Per Cashu NUT-10/11 specification, a mint MUST advertise both NUT-10 (spending conditions)
    /// and NUT-11 (P2PK) before recipient-locked checks may be issued against it; otherwise an
    /// incompatible mint could treat locked proofs as unrestricted bearer tokens.
    var supportsRecipientLockedChecks: Bool {
        nut10Supported && nut11Supported
    }

    static func simulatedFullSupport(mintURL: String, name: String) -> MintCapabilitySnapshot {
        MintCapabilitySnapshot(
            mintURL: mintURL,
            mintName: name,
            nut07Supported: true,
            nut10Supported: true,
            nut11Supported: true,
            nut12Supported: true,
            nut14Supported: true,
            verifiedAt: Date()
        )
    }
}

/// Per-mint risk policy enforcing maximum held balance and explicit custody labeling.
struct CashuMintPolicy: Codable, Equatable, Sendable {
    let mintURL: String
    let environment: CashuMintEnvironment
    var maxExposureSats: UInt64
    let custodyModel: ECashCustodyModel
    var capabilities: MintCapabilitySnapshot?

    static func defaultPolicy(for environment: CashuMintEnvironment, mintURL: String) -> CashuMintPolicy {
        CashuMintPolicy(
            mintURL: mintURL,
            environment: environment,
            maxExposureSats: environment.defaultExposureCapSats,
            custodyModel: .custodialSingleMint,
            capabilities: environment == .localMock
                ? .simulatedFullSupport(mintURL: mintURL, name: "Salt Local Mock Mint")
                : nil
        )
    }
}

/// Explicit 4-state eCash payment settlement lifecycle.
/// Salt NEVER adds `.received`, `.verifiedOffline`, or `.awaitingSettlement` tokens to the
/// spendable settled balance until the issuing mint accepts the swap and issues fresh proofs.
enum CashuSettlementStatus: Codable, Equatable, Sendable {
    /// Payment data has been imported from NFC, QR, or mesh transport.
    case received
    /// Available cryptographic checks passed offline (P2PK key match & NUT-12 DLEQ where present).
    /// Note: Offline verification does NOT prove the proofs have not been double-spent online.
    case verifiedOffline
    /// Queued for online mint swap (`wallet.receive`) once connectivity resumes.
    case awaitingSettlement
    /// Issuing mint validated proofs, marked originals spent, and issued fresh proofs to this wallet.
    case settled
    /// Settlement rejected (e.g., proofs already spent, wrong P2PK key, exposure cap exceeded).
    case failed(reason: String)

    var isSettledSpendable: Bool {
        self == .settled
    }

    var displayLabel: String {
        switch self {
        case .received: return "Received (Unverified)"
        case .verifiedOffline: return "Verified Offline (Unsettled)"
        case .awaitingSettlement: return "Awaiting Mint Settlement"
        case .settled: return "Settled"
        case .failed: return "Settlement Failed"
        }
    }

    var systemImage: String {
        switch self {
        case .received: return "tray.and.arrow.down.fill"
        case .verifiedOffline: return "checkmark.shield"
        case .awaitingSettlement: return "clock.arrow.circlepath"
        case .settled: return "checkmark.seal.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }
}

/// Record of an incoming eCash token held separately from settled spendable funds until
/// the issuing mint confirms final redemption.
struct PendingOfflineCashuReceipt: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let receivedAt: Date
    var updatedAt: Date
    let mintURL: String
    let environment: CashuMintEnvironment
    let amountSats: UInt64
    let encodedToken: String
    let isRecipientLocked: Bool
    let recipientPubkeyHex: String?
    var status: CashuSettlementStatus
    var dleqVerifiedOffline: Bool
    let sourceDescription: String
}

/// Shared custody-labeled wallet engine seam separating Cashu custodial mints from
/// a future Fedimint distributed-custody federation engine behind one interface.
@MainActor
protocol ECashEngineProtocol: AnyObject {
    var custodyModel: ECashCustodyModel { get }
    var activeEnvironment: CashuMintEnvironment { get }
    var totalBalanceSats: UInt64 { get }
    var unsettledPendingSats: UInt64 { get }
    var custodyRiskDisclosure: String { get }
}
