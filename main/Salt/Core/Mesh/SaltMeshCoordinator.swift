//
//  SaltMeshCoordinator.swift
//  Salt
//
//  Integrates the shared cross-application `OrchardMesh` package into Salt with:
//  - Strict identity, encryption key, and database isolation from Bitcoin/Ethereum/Cashu seeds.
//  - Opt-in participation modes (default `.disabled`) + independent BLE relay & internet bridge toggles.
//  - iOS 26+ Extended Mesh Live Activity (`Activity<MeshLiveActivityAttributes>`) lifecycle.
//  - Versioned financial payload transport with explicit delivery-vs-settlement state separation.
//  - Unified zero-knowledge blind APNs DM wake client (`/v1/register`, `/v1/revoke`, `/v1/wake`).
//

import Foundation
import CryptoKit
import Observation
import OrchardMesh

#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif
#if canImport(UIKit)
import UIKit
#endif

enum BluetoothTransferDeliveryState: Equatable, Sendable {
    case authorizing
    case transmitting
    case awaitingPeerAck
    case deliveredToPeer(TransportKind)
    case failed(String)

    var displayLabel: String {
        switch self {
        case .authorizing: return "Authorizing…"
        case .transmitting: return "Transmitting over Bluetooth…"
        case .awaitingPeerAck: return "Sent — Awaiting Peer Confirmation"
        case .deliveredToPeer(let transport): return "Delivered (\(transport.displayName))"
        case .failed(let message): return "Failed: \(message)"
        }
    }
}

struct InboundBluetoothTransfer: Identifiable, Equatable, Sendable {
    let id: UUID
    let senderPeerID: String
    let senderNodeHash: String
    let senderDisplayName: String
    let transport: TransportKind
    let receivedAt: Date
    let payload: MeshFinancialPayload
    var isAccepted: Bool
    var acceptanceSummary: String?

    var requiresSecurityCode: Bool {
        if case .encryptedCashuEnvelope = payload.kind {
            return true
        }
        return false
    }

    var headlineSummary: String {
        switch payload.kind {
        case .cashuToken(_, let isLocked, _, let amountSats):
            return "\(amountSats) sats eCash (\(isLocked ? "P2PK" : "Salt Cash"))"
        case .encryptedCashuEnvelope(_, _, _, let hint):
            if let hint {
                return "\(hint) sats Protected eCash (Code Required)"
            }
            return "Protected eCash Transfer (Code Required)"
        case .bitcoinAddress(let address, let network):
            return "Bitcoin (\(network)): \(String(address.prefix(14)))…"
        case .ethereumAddress(let address, let chain):
            return "\(chain): \(String(address.prefix(12)))…"
        case .lightningInvoice(_, let amountSats):
            return amountSats.map { "Lightning Invoice (\($0) sats)" } ?? "Lightning Invoice"
        case .cashuPaymentRequest(_, let amountSats):
            return amountSats.map { "eCash Request (\($0) sats)" } ?? "eCash Payment Request"
        case .signedBitcoinTransaction(_, let txid, let network):
            return "Signed BTC Tx (\(network)) \(String(txid.prefix(10)))…"
        }
    }
}

@MainActor
@Observable
final class SaltMeshCoordinator {
    static let shared = SaltMeshCoordinator()

    private static let modeDefaultsKey = "salt.mesh.participationMode.v1"
    private static let consentDefaultsKey = "salt.mesh.consentPolicy.v1"
    private static let routingPolicyDefaultsKey = "salt.mesh.routingPolicy.v1"
    private static let bluetoothAliasDefaultsKey = "salt.mesh.bluetoothAlias.v1"
    private static let identityFileName = "salt_mesh_identity.sealed.bin"
    private static let wakeCredsFileName = "salt_mesh_wake_creds.sealed.bin"
    private static let ledgerKeyFileName = "salt_mesh_ledger_key.sealed.bin"

    private static let identityContext = Data("salt.mesh.identity.v1".utf8)
    private static let wakeContext = Data("salt.mesh.wake.v1".utf8)
    private static let ledgerKeyContext = Data("salt.mesh.ledger.key.v1".utf8)

    /// Dedicated mesh-only keypair — NEVER derived from or linked to Bitcoin/Ethereum/Cashu seeds.
    private struct SealedMeshIdentity: Codable, Sendable {
        let signingPrivateKeyRaw: Data
        let keyAgreementPrivateKeyRaw: Data
        let nodeHashHex: String
    }

    // MARK: - Observable State

    private(set) var participationMode: MeshParticipationMode = .disabled
    private(set) var consentPolicy: MeshConsentPolicy = .conservativeDefault
    private(set) var routingPolicy: ContactTransport = .automatic
    private(set) var localMeshNodeID: String = ""
    private(set) var wakeIDHex: String = ""
    private(set) var isLiveActivityRunning: Bool = false
    private(set) var connectedPeerCount: Int = 0
    private(set) var relayedPacketCount: Int = 0
    private(set) var confirmedAckCount: Int = 0
    private(set) var lastBlindWakeReceivedAt: Date?
    private(set) var lastStatusMessage: String?
    private(set) var receivedFinancialPayloads: [MeshFinancialPayload] = []
    private(set) var isDirectBluetoothSessionActive: Bool = false
    private(set) var discoveredTransferPeers: [MeshPeerDirectory.DiscoveredPeer] = []
    private(set) var pendingInboundBluetoothTransfers: [InboundBluetoothTransfer] = []
    private(set) var outboundTransferStates: [UUID: BluetoothTransferDeliveryState] = [:]
    var localBluetoothDisplayAlias: String = "Salt iPhone" {
        didSet {
            if persistToDefaults {
                UserDefaults.standard.set(localBluetoothDisplayAlias, forKey: Self.bluetoothAliasDefaultsKey)
            }
        }
    }

    /// Exposed read-only so diagnostics and tests can verify storage isolation from wallet vaults.
    let meshStorageDirectoryURL: URL

    // MARK: - OrchardMesh Stack Components

    private let configuration: MeshAppConfiguration
    private let persistToDefaults: Bool
    private var deliveryStore: MessageDeliveryStore?
    private let scoringEngine: TransportScoringEngine
    private let mailboxStore: MeshMailboxStore
    private let dedupCache = CrossTransportDedupCache()
    private let peerDirectory = MeshPeerDirectory()
    private var router: AdaptiveMeshRouter?
    private var bleTransport: CoreBluetoothMeshTransport?
    private var multipeerTransport: MultipeerMeshTransport?
    private var nostrTransport: NostrRelayTransport?
    private var wakeClient: BlindPushWakeClient
    private var cachedAPNsTokenHex: String?
    private var localSigningPrivateKey: Curve25519.Signing.PrivateKey?
    private var advertisedCashuP2PKHex: String?
    private var isBootstrapped = false

    #if canImport(ActivityKit) && os(iOS)
    private var activeLiveActivity: Activity<MeshLiveActivityAttributes>?
    #endif

    private convenience init() {
        let dir = SaltSecretHygiene.ensureExcludedFromBackupDirectory()
            .appendingPathComponent("SaltMesh", isDirectory: true)
        self.init(storageDirectory: dir, persistToDefaults: true)
    }

    /// Designated initializer supporting isolated temp directories for automated tests.
    internal init(storageDirectory: URL, persistToDefaults: Bool = false) {
        self.meshStorageDirectoryURL = storageDirectory
        self.persistToDefaults = persistToDefaults

        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        var mutableDir = storageDirectory
        var resValues = URLResourceValues()
        resValues.isExcludedFromBackup = true
        try? mutableDir.setResourceValues(resValues)

        self.configuration = MeshAppConfiguration(
            appNamespace: "salt",
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.astndsgn.salt",
            storageDirectoryURL: storageDirectory
        )
        self.scoringEngine = TransportScoringEngine(
            storageURL: storageDirectory.appendingPathComponent("transport_scores.json")
        )
        self.mailboxStore = MeshMailboxStore(
            storeURL: storageDirectory.appendingPathComponent("mesh_mailbox.json"),
            bypassProtectedDataGate: !persistToDefaults
        )
        self.wakeClient = BlindPushWakeClient(
            appNamespace: "salt",
            environment: Self.resolvedAPNsEnvironment
        )

        #if canImport(UIKit)
        self.localBluetoothDisplayAlias = UIDevice.current.name
        #endif

        if persistToDefaults {
            if let savedAlias = UserDefaults.standard.string(forKey: Self.bluetoothAliasDefaultsKey),
               !savedAlias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.localBluetoothDisplayAlias = savedAlias
            }
            if let rawMode = UserDefaults.standard.string(forKey: Self.modeDefaultsKey),
               let parsedMode = MeshParticipationMode(rawValue: rawMode) {
                self.participationMode = parsedMode
            }
            if let data = UserDefaults.standard.data(forKey: Self.consentDefaultsKey),
               let parsedConsent = try? JSONDecoder().decode(MeshConsentPolicy.self, from: data) {
                self.consentPolicy = parsedConsent
            }
            if let rawPolicy = UserDefaults.standard.string(forKey: Self.routingPolicyDefaultsKey),
               let parsedPolicy = ContactTransport(rawValue: rawPolicy) {
                self.routingPolicy = parsedPolicy
            }
        }

        if persistToDefaults {
            Task {
                await bootstrapIfNeeded()
            }
        }
    }

    // MARK: - Bootstrap (Dedicated Isolated Identity & Ledger Key)

    func bootstrapIfNeeded() async {
        guard !isBootstrapped else { return }
        isBootstrapped = true

        // 1. Load or generate dedicated isolated mesh identity (NEVER shares wallet seeds)
        let identity = await loadOrCreateIsolatedMeshIdentity()
        localMeshNodeID = identity.nodeHashHex
        localSigningPrivateKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: identity.signingPrivateKeyRaw)

        // 2. Load or generate dedicated revocable blind wake credentials
        let creds = await loadOrCreateWakeCredentials()
        wakeClient = BlindPushWakeClient(
            appNamespace: "salt",
            environment: Self.resolvedAPNsEnvironment,
            credentials: creds
        )
        wakeIDHex = creds.wakeID

        // 3. Open encrypted OMDS1 delivery ledger with isolated symmetric key
        let ledgerKey = await loadOrCreateLedgerKey()
        let store = MessageDeliveryStore(
            directoryURL: meshStorageDirectoryURL,
            encryptionKey: ledgerKey
        )
        self.deliveryStore = store

        let adaptiveRouter = AdaptiveMeshRouter(
            deliveryStore: store,
            scoringEngine: scoringEngine
        )
        adaptiveRouter.callbacks = AdaptiveMeshRouter.DispatchCallbacks(
            evaluateRoutes: { [weak self] record in
                guard let self else {
                    return TransportScoringEngine().evaluateRoutes(
                        TransportScoringEngine.CandidateContext(
                            recipientHash: record.recipientHash,
                            payloadBytes: 256,
                            mode: record.policy,
                            permittedTransports: [],
                            readyTransports: [],
                            encryptedEligibleTransports: []
                        )
                    )
                }
                return self.evaluateRoute(for: record)
            },
            transmit: { [weak self] record, transport in
                guard let self else { return false }
                return await self.transmitOutboxRecord(record, over: transport)
            },
            onLifecycleChanged: { _, _, _ in }
        )
        self.router = adaptiveRouter

        // 4. Construct transports (radios stay OFF until user explicitly opts in)
        let ble = CoreBluetoothMeshTransport(configuration: configuration, localPeerHash: localMeshNodeID)
        ble.onPacketReceived = { [weak self] packet, peerID, rssi in
            self?.handleInboundPacket(packet, fromPeerID: peerID, via: .bleGATT, rssi: rssi)
        }
        ble.onPeerConnected = { [weak self] peerID, pubkey, rssi in
            guard let self else { return }
            self.peerDirectory.upsert(
                peerID: peerID,
                peerHash: pubkey,
                transport: .bleGATT,
                rssi: rssi
            )
            self.refreshPeerTelemetry()
        }
        ble.onPeerChannelReady = { [weak self] peerID in
            guard let self else { return }
            self.sendPeerPresenceAnnouncement(toPeerID: peerID, via: .bleGATT)
        }
        ble.onPeerDisconnected = { [weak self] peerID in
            guard let self else { return }
            self.peerDirectory.removeTransport(.bleGATT, forPeerID: peerID)
            self.refreshPeerTelemetry()
        }
        self.bleTransport = ble

        let mp = MultipeerMeshTransport(configuration: configuration, localPeerHash: localMeshNodeID)
        mp.onPacketReceived = { [weak self] packet, peerID in
            self?.handleInboundPacket(packet, fromPeerID: peerID, via: .multipeerWiFi, rssi: nil)
        }
        mp.onPeerConnected = { [weak self] peerID in
            guard let self else { return }
            self.peerDirectory.upsert(peerID: peerID, transport: .multipeerWiFi)
            self.refreshPeerTelemetry()
            self.sendPeerPresenceAnnouncement(toPeerID: peerID, via: .multipeerWiFi)
        }
        mp.onPeerDisconnected = { [weak self] peerID in
            guard let self else { return }
            self.peerDirectory.removeTransport(.multipeerWiFi, forPeerID: peerID)
            self.refreshPeerTelemetry()
        }
        self.multipeerTransport = mp

        let nostr = NostrRelayTransport(
            deliveryStore: store,
            relays: configuration.defaultNostrRelays
        )
        nostr.onRelayAcceptedOK = { [weak self] (_: String, relayURL: String, logicalID: UUID?) in
            guard let self, let store = self.deliveryStore, let logicalID else { return }
            Task {
                _ = await store.recordNostrRelayAccepted(messageID: logicalID, relayURL: relayURL)
            }
        }
        self.nostrTransport = nostr

        if participationMode != .disabled {
            applyParticipationMode(participationMode)
        }
    }

    // MARK: - Opt-In Controls & Live Activity Lifecycle

    func setParticipationMode(_ mode: MeshParticipationMode) {
        participationMode = mode
        if persistToDefaults {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeDefaultsKey)
        }
        applyParticipationMode(mode)
    }

    func setAllowBluetoothRelaying(_ allowed: Bool) {
        consentPolicy.allowBluetoothRelaying = allowed
        persistConsentPolicy()
        updateLiveActivityIfRunning()
    }

    /// Strictly independent of `allowBluetoothRelaying`. Enabling Bluetooth relaying
    /// NEVER enables internet gateway bridging.
    func setAllowInternetGatewayBridging(_ allowed: Bool) {
        consentPolicy.allowInternetGatewayBridging = allowed
        persistConsentPolicy()
        updateLiveActivityIfRunning()
    }

    func setAllowBlindWakeNotifications(_ allowed: Bool) {
        consentPolicy.allowBlindWakeNotifications = allowed
        persistConsentPolicy()
        if allowed, let token = cachedAPNsTokenHex {
            Task { await registerAPNsTokenIfAuthorized(token) }
        }
    }

    func setRoutingPolicy(_ policy: ContactTransport) {
        routingPolicy = policy
        if persistToDefaults {
            UserDefaults.standard.set(policy.rawValue, forKey: Self.routingPolicyDefaultsKey)
        }
    }

    private func applyParticipationMode(_ mode: MeshParticipationMode) {
        switch mode {
        case .disabled:
            bleTransport?.stop()
            multipeerTransport?.stop()
            nostrTransport?.stop()
            router?.stopPeriodicRecoveryLoop()
            endLiveActivity()
            lastStatusMessage = "Mesh networking disabled."

        case .standard:
            bleTransport?.start(enableRestoration: false)
            multipeerTransport?.start()
            nostrTransport?.start(listeningForPubkeyHex: localMeshNodeID)
            router?.startPeriodicRecoveryLoop()
            endLiveActivity()
            lastStatusMessage = "Standard foreground mesh active."

        case .background:
            bleTransport?.start(enableRestoration: true)
            multipeerTransport?.start()
            nostrTransport?.start(listeningForPubkeyHex: localMeshNodeID)
            router?.startPeriodicRecoveryLoop()
            endLiveActivity()
            lastStatusMessage = "Background opportunistic mesh active."

        case .extendedLiveActivity:
            bleTransport?.start(enableRestoration: true)
            multipeerTransport?.start()
            nostrTransport?.start(listeningForPubkeyHex: localMeshNodeID)
            router?.startPeriodicRecoveryLoop()
            startOrUpdateLiveActivity()
            lastStatusMessage = "Extended iOS 26+ Live Activity mesh active."

        case .offlineOnly:
            bleTransport?.start(enableRestoration: true)
            multipeerTransport?.start()
            nostrTransport?.stop()
            router?.startPeriodicRecoveryLoop()
            endLiveActivity()
            lastStatusMessage = "Offline-only Bluetooth & local Wi-Fi mesh active (internet relays stopped)."
        }

        refreshPeerTelemetry()
    }

    #if canImport(ActivityKit) && os(iOS)
    private struct ActivityBox: @unchecked Sendable {
        let activity: Activity<MeshLiveActivityAttributes>
    }
    #endif

    private func startOrUpdateLiveActivity() {
        #if canImport(ActivityKit) && os(iOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            isLiveActivityRunning = false
            return
        }
        let state = buildLiveActivityContentState()
        if let existing = activeLiveActivity {
            let box = ActivityBox(activity: existing)
            Task {
                await box.activity.update(ActivityContent(state: state, staleDate: nil))
            }
            isLiveActivityRunning = true
            return
        }
        let attributes = MeshLiveActivityAttributes(
            appDisplayName: "Salt",
            appNamespace: "salt",
            sessionStartedAt: Date()
        )
        do {
            activeLiveActivity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            isLiveActivityRunning = true
        } catch {
            isLiveActivityRunning = false
            lastStatusMessage = "Live Activity unavailable: \(error.localizedDescription)"
        }
        #endif
    }

    private func updateLiveActivityIfRunning() {
        #if canImport(ActivityKit) && os(iOS)
        guard let existing = activeLiveActivity else { return }
        let state = buildLiveActivityContentState()
        let box = ActivityBox(activity: existing)
        Task {
            await box.activity.update(ActivityContent(state: state, staleDate: nil))
        }
        #endif
    }

    private func endLiveActivity() {
        #if canImport(ActivityKit) && os(iOS)
        guard let existing = activeLiveActivity else {
            isLiveActivityRunning = false
            return
        }
        let finalState = buildLiveActivityContentState()
        activeLiveActivity = nil
        isLiveActivityRunning = false
        let box = ActivityBox(activity: existing)
        Task {
            await box.activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
        }
        #endif
    }

    #if canImport(ActivityKit) && os(iOS)
    private func buildLiveActivityContentState() -> MeshLiveActivityAttributes.ContentState {
        var activeNames: [String] = []
        if bleTransport?.isRunning == true { activeNames.append("BLE") }
        if multipeerTransport?.isRunning == true { activeNames.append("Wi-Fi P2P") }
        if nostrTransport?.hasLiveRelay == true { activeNames.append("Nostr") }
        let summary = activeNames.isEmpty ? "Standby" : activeNames.joined(separator: " · ")

        return MeshLiveActivityAttributes.ContentState(
            modeTitle: participationMode.title,
            connectedPeers: connectedPeerCount,
            relayedPackets: relayedPacketCount,
            activeTransportsSummary: summary,
            isInternetBridgeActive: consentPolicy.allowInternetGatewayBridging,
            updatedAt: Date()
        )
    }
    #endif

    // MARK: - Financial Payload Transport (Delivery vs Settlement Separation)

    /// Enqueues a versioned financial payload (Bitcoin address, Lightning invoice, Cashu
    /// payment request, P2PK eCash token, or signed Bitcoin transaction) into `OrchardMesh`'s
    /// durable outbox without ever touching wallet private keys or seeds.
    @discardableResult
    func enqueueFinancialPayload(
        _ payload: MeshFinancialPayload,
        toRecipientHash recipientHash: String,
        policy overridePolicy: ContactTransport? = nil
    ) async throws -> UUID {
        await bootstrapIfNeeded()
        guard let store = deliveryStore else {
            return payload.id
        }

        let effectivePolicy = participationMode.blocksInternetTransports
            ? .offlineOnly
            : (overridePolicy ?? routingPolicy)
        let encoded = try payload.encodeData()
        let packet = OrchardPacket(
            id: payload.id,
            kind: .financialPayload,
            ttl: 5,
            senderId: localMeshNodeID,
            recipientId: recipientHash,
            encryptedPayload: encoded,
            appNamespace: "salt"
        )

        let record = await store.enqueueOutgoing(
            messageID: payload.id,
            recipientHash: recipientHash,
            category: payload.outboxCategory,
            policy: effectivePolicy,
            artifacts: SealedArtifactBundle(staticECDHCiphertext: encoded)
        )
        mailboxStore.deposit(packet, role: .own)
        router?.scheduleDelivery(for: record)
        return payload.id
    }

    /// Records an inbound financial payload received over mesh/Nostr, strictly preserving
    /// its non-settled state (`.received` or `.verifiedOffline`) until an explicit online
    /// settlement step confirms on-chain / Cashu mint finality.
    func ingestInboundFinancialPayload(_ payload: MeshFinancialPayload) {
        guard !receivedFinancialPayloads.contains(where: { $0.id == payload.id }) else { return }
        var sanitized = payload
        if sanitized.status.isFinanciallyFinal && sanitized.requiresFinalOnlineSettlement {
            // Never trust a remote peer claiming a token or tx is already settled
            sanitized.status = .received
        }
        receivedFinancialPayloads.insert(sanitized, at: 0)
    }

    func updateFinancialPayloadStatus(id: UUID, status: FinancialMeshStatus) {
        guard let idx = receivedFinancialPayloads.firstIndex(where: { $0.id == id }) else { return }
        receivedFinancialPayloads[idx].status = status
    }

    /// Opt-in gateway check: confirms whether this device has explicit user permission to
    /// bridge a relayed signed Bitcoin transaction out to the public network.
    var canActAsInternetGatewayForRelayedPayloads: Bool {
        consentPolicy.allowInternetGatewayBridging && !participationMode.blocksInternetTransports
    }

    // MARK: - Direct Foreground P2P Bluetooth Transfers

    private static var resolvedAPNsEnvironment: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }

    /// Starts an on-demand foreground-only BLE + local Multipeer session for direct P2P
    /// token and payment transfers (never enables background relaying or internet bridging).
    func beginDirectBluetoothTransferSession(cashuP2PKPubkeyHex: String? = nil) async {
        await bootstrapIfNeeded()
        advertisedCashuP2PKHex = cashuP2PKPubkeyHex ?? CashuWalletService.shared.ownReceivingPubkeyHex
        isDirectBluetoothSessionActive = true

        if bleTransport?.isRunning != true {
            bleTransport?.start(enableRestoration: false)
        }
        if multipeerTransport?.isRunning != true {
            multipeerTransport?.start()
        }
        broadcastPeerPresenceAnnouncement()
        refreshPeerTelemetry()
    }

    /// Ends the temporary foreground P2P transfer session and cleanly stops radios if the user's
    /// persistent mesh participation mode is `.disabled`.
    func endDirectBluetoothTransferSession() {
        isDirectBluetoothSessionActive = false
        if participationMode == .disabled {
            bleTransport?.stop()
            multipeerTransport?.stop()
        }
        refreshPeerTelemetry()
    }

    /// Transmits a financial payload directly to a selected nearby peer over Bluetooth LE / Multipeer Wi-Fi.
    /// Enforces on-device authentication BEFORE releasing the payload, signs the packet with Salt's
    /// isolated mesh identity key, and awaits an authenticated `.ack` from the recipient.
    @discardableResult
    func sendDirectBluetoothTransfer(
        payload: MeshFinancialPayload,
        toPeer peer: MeshPeerDirectory.DiscoveredPeer,
        requireDeviceAuth: Bool = true,
        preferences: SaltSecurityPreferences = .shared
    ) async throws -> UUID {
        await bootstrapIfNeeded()

        if requireDeviceAuth {
            outboundTransferStates[payload.id] = .authorizing
            do {
                try await BiometricSpendAuthorizer.authorizeIfRequired(
                    action: .bluetoothTransfer,
                    reason: "Authenticate to send a direct Bluetooth transfer to \(peer.displayName ?? "nearby Salt device").",
                    preferences: preferences
                )
            } catch {
                outboundTransferStates[payload.id] = .failed(error.localizedDescription)
                throw error
            }
        }

        outboundTransferStates[payload.id] = .transmitting
        let encoded = try payload.encodeData()
        let recipientTarget = peer.peerHash ?? peer.peerID
        let packet = buildSignedPacket(
            id: payload.id,
            kind: .financialPayload,
            ttl: 2,
            recipientId: recipientTarget,
            encryptedPayload: encoded
        )

        if let store = deliveryStore {
            _ = await store.enqueueOutgoing(
                messageID: payload.id,
                recipientHash: recipientTarget,
                category: payload.outboxCategory,
                policy: .bluetoothOnly,
                artifacts: SealedArtifactBundle(staticECDHCiphertext: encoded)
            )
        }
        mailboxStore.deposit(packet, role: .own)

        var dispatched = false
        if peer.activeTransports.contains(.bleGATT) || peer.activeTransports.contains(.bitchatBLE) {
            dispatched = bleTransport?.send(packet, toPeerID: peer.peerID) == true
        }
        if !dispatched && peer.activeTransports.contains(.multipeerWiFi) {
            dispatched = multipeerTransport?.send(packet, toPeerID: peer.peerID) == true
        }
        if !dispatched {
            // Fallback to active local P2P radio broadcast (packet remains strictly addressed to recipientTarget).
            dispatched = (bleTransport?.broadcast(packet) == true) || (multipeerTransport?.broadcast(packet) == true)
        }

        if dispatched {
            outboundTransferStates[payload.id] = .awaitingPeerAck
            lastStatusMessage = "Transmitted P2P Bluetooth transfer to \(peer.displayName ?? "nearby peer"); awaiting confirmation."
        } else {
            outboundTransferStates[payload.id] = .failed("Bluetooth peer unreachable. Keep both Salt devices close and open.")
        }
        return payload.id
    }

    /// Accepts an inbound P2P Bluetooth transfer AFTER enforcing on-device authentication,
    /// optionally decrypting a Salt Exchange Security Code envelope, importing into CashuWalletService,
    /// and auto-redeeming when online if Automatic Redemption is enabled.
    @discardableResult
    func acceptInboundBluetoothTransfer(
        id: UUID,
        securityCode: String? = nil,
        cashuService: CashuWalletService = .shared,
        preferences: SaltSecurityPreferences = .shared,
        monitor: CashuAutoRedemptionMonitor = .shared,
        requireDeviceAuth: Bool = true
    ) async throws -> String {
        guard let idx = pendingInboundBluetoothTransfers.firstIndex(where: { $0.id == id }) else {
            throw CashuWalletError.receiptNotFound
        }
        let transfer = pendingInboundBluetoothTransfers[idx]

        switch transfer.payload.kind {
        case .cashuToken(let encodedV4, _, _, _):
            let token = try CashuTokenV4Codec.decodeTokenString(encodedV4)
            let lock = token.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first
            let outcome = try await cashuService.receiveAndOptionallyAutoRedeemToken(
                token,
                lock: lock,
                sourceDescription: "Bluetooth from \(transfer.senderDisplayName)",
                requireDeviceAuth: requireDeviceAuth,
                preferences: preferences,
                monitor: monitor
            )
            let summary: String
            if outcome.settledSats > 0 {
                summary = "Transferred & auto-redeemed +\(outcome.settledSats) sats via Bluetooth."
                updateFinancialPayloadStatus(id: transfer.id, status: .settled)
            } else {
                summary = "Transferred \(outcome.receipt.amountSats) sats onto device (\(outcome.receipt.status.displayLabel))."
                updateFinancialPayloadStatus(id: transfer.id, status: .verifiedOffline)
            }
            pendingInboundBluetoothTransfers[idx].isAccepted = true
            pendingInboundBluetoothTransfers[idx].acceptanceSummary = summary
            return summary

        case .encryptedCashuEnvelope(let sealedBase64, _, _, _):
            guard let sealedData = Data(base64Encoded: sealedBase64) else {
                throw SaltExchangeSecurityCodeError.invalidEnvelope
            }
            guard let securityCode, !securityCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SaltExchangeSecurityCodeError.codeTooShort(minimum: SaltExchangeSecurityCodeCodec.minimumCodeLength)
            }
            let decodedPayload = try CashuMoneyOrderCodec.unlockSecurityCodeEnvelope(sealedData, code: securityCode)
            guard case .inlineV4Token(let token, let lock) = decodedPayload else {
                throw SaltExchangeSecurityCodeError.invalidEnvelope
            }
            let outcome = try await cashuService.receiveAndOptionallyAutoRedeemToken(
                token,
                lock: lock,
                sourceDescription: "Bluetooth (Code Protected) from \(transfer.senderDisplayName)",
                requireDeviceAuth: requireDeviceAuth,
                preferences: preferences,
                monitor: monitor
            )
            let summary: String
            if outcome.settledSats > 0 {
                summary = "Unlocked, transferred & auto-redeemed +\(outcome.settledSats) sats via Bluetooth."
                updateFinancialPayloadStatus(id: transfer.id, status: .settled)
            } else {
                summary = "Unlocked & stored \(outcome.receipt.amountSats) sats on-device (\(outcome.receipt.status.displayLabel))."
                updateFinancialPayloadStatus(id: transfer.id, status: .verifiedOffline)
            }
            pendingInboundBluetoothTransfers[idx].isAccepted = true
            pendingInboundBluetoothTransfers[idx].acceptanceSummary = summary
            return summary

        case .bitcoinAddress(let address, let network):
            if requireDeviceAuth {
                try await BiometricSpendAuthorizer.authorizeIfRequired(
                    action: .receiveOrClaim,
                    reason: "Authenticate to accept Bitcoin address from \(transfer.senderDisplayName).",
                    preferences: preferences
                )
            }
            #if canImport(UIKit)
            UIPasteboard.general.string = address
            #endif
            let summary = "Accepted & copied \(network) address: \(address)"
            pendingInboundBluetoothTransfers[idx].isAccepted = true
            pendingInboundBluetoothTransfers[idx].acceptanceSummary = summary
            return summary

        case .ethereumAddress(let address, let chain):
            if requireDeviceAuth {
                try await BiometricSpendAuthorizer.authorizeIfRequired(
                    action: .receiveOrClaim,
                    reason: "Authenticate to accept \(chain) address from \(transfer.senderDisplayName).",
                    preferences: preferences
                )
            }
            #if canImport(UIKit)
            UIPasteboard.general.string = address
            #endif
            let summary = "Accepted & copied \(chain) address: \(address)"
            pendingInboundBluetoothTransfers[idx].isAccepted = true
            pendingInboundBluetoothTransfers[idx].acceptanceSummary = summary
            return summary

        case .lightningInvoice(let bolt11, _):
            if requireDeviceAuth {
                try await BiometricSpendAuthorizer.authorizeIfRequired(
                    action: .receiveOrClaim,
                    reason: "Authenticate to accept Lightning invoice from \(transfer.senderDisplayName).",
                    preferences: preferences
                )
            }
            #if canImport(UIKit)
            UIPasteboard.general.string = bolt11
            #endif
            let summary = "Accepted & copied Lightning invoice."
            pendingInboundBluetoothTransfers[idx].isAccepted = true
            pendingInboundBluetoothTransfers[idx].acceptanceSummary = summary
            return summary

        case .cashuPaymentRequest(let creq, _):
            if requireDeviceAuth {
                try await BiometricSpendAuthorizer.authorizeIfRequired(
                    action: .receiveOrClaim,
                    reason: "Authenticate to accept eCash payment request from \(transfer.senderDisplayName).",
                    preferences: preferences
                )
            }
            #if canImport(UIKit)
            UIPasteboard.general.string = creq
            #endif
            let summary = "Accepted & copied Cashu payment request."
            pendingInboundBluetoothTransfers[idx].isAccepted = true
            pendingInboundBluetoothTransfers[idx].acceptanceSummary = summary
            return summary

        case .signedBitcoinTransaction(let rawTxHex, let txid, let network):
            if requireDeviceAuth {
                try await BiometricSpendAuthorizer.authorizeIfRequired(
                    action: .receiveOrClaim,
                    reason: "Authenticate to accept signed Bitcoin transaction (\(network)).",
                    preferences: preferences
                )
            }
            #if canImport(UIKit)
            UIPasteboard.general.string = rawTxHex
            #endif
            let summary = "Accepted signed \(network) tx (\(txid.prefix(10))…) — awaiting blockchain broadcast."
            pendingInboundBluetoothTransfers[idx].isAccepted = true
            pendingInboundBluetoothTransfers[idx].acceptanceSummary = summary
            return summary
        }
    }

    private func buildSignedPacket(
        id: UUID = UUID(),
        kind: OrchardPacket.Kind,
        ttl: Int,
        recipientId: String?,
        encryptedPayload: Data?
    ) -> OrchardPacket {
        var packet = OrchardPacket(
            id: id,
            kind: kind,
            ttl: ttl,
            senderId: localMeshNodeID,
            recipientId: recipientId,
            encryptedPayload: encryptedPayload,
            appNamespace: "salt"
        )
        if let signingKey = localSigningPrivateKey {
            packet.senderPublicKeyBase64 = signingKey.publicKey.rawRepresentation.base64EncodedString()
            packet.signature = try? signingKey.signature(for: packet.canonicalSignableBytes())
        }
        return packet
    }

    private func buildPresencePacket() -> OrchardPacket? {
        let announcement = MeshPeerAnnouncement(
            displayAlias: localBluetoothDisplayAlias,
            appNamespace: "salt",
            nodeHash: localMeshNodeID,
            cashuP2PKPubkeyHex: advertisedCashuP2PKHex ?? CashuWalletService.shared.ownReceivingPubkeyHex,
            acceptsDirectTransfers: true
        )
        guard let encoded = try? announcement.encodeData() else { return nil }
        return buildSignedPacket(kind: .peerPresence, ttl: 1, recipientId: nil, encryptedPayload: encoded)
    }

    private func sendPeerPresenceAnnouncement(toPeerID peerID: String, via transport: TransportKind) {
        guard let packet = buildPresencePacket() else { return }
        switch transport {
        case .bleGATT, .bitchatBLE:
            _ = bleTransport?.send(packet, toPeerID: peerID)
        case .multipeerWiFi:
            _ = multipeerTransport?.send(packet, toPeerID: peerID)
        default:
            break
        }
    }

    private func broadcastPeerPresenceAnnouncement() {
        guard let packet = buildPresencePacket() else { return }
        _ = bleTransport?.broadcast(packet)
        _ = multipeerTransport?.broadcast(packet)
    }

    private func sendDeliveryAck(for packetID: UUID, toPeerID peerID: String, via transport: TransportKind) {
        let ackPacket = buildSignedPacket(
            kind: .ack,
            ttl: 2,
            recipientId: packetID.uuidString,
            encryptedPayload: nil
        )
        switch transport {
        case .bleGATT, .bitchatBLE:
            if bleTransport?.send(ackPacket, toPeerID: peerID) != true {
                _ = bleTransport?.broadcast(ackPacket)
            }
        case .multipeerWiFi:
            if multipeerTransport?.send(ackPacket, toPeerID: peerID) != true {
                _ = multipeerTransport?.broadcast(ackPacket)
            }
        default:
            break
        }
    }

    /// Deterministic test hooks for simulating nearby Bluetooth peer discovery and inbound packets.
    internal func upsertDiscoveredPeerForTesting(
        peerID: String,
        peerHash: String,
        displayName: String,
        cashuP2PKPubkeyHex: String?,
        transport: TransportKind = .bleGATT,
        rssi: Int? = -52
    ) {
        peerDirectory.upsert(
            peerID: peerID,
            peerHash: peerHash,
            displayName: displayName,
            cashuP2PKPubkeyHex: cashuP2PKPubkeyHex,
            acceptsDirectTransfers: true,
            appNamespace: "salt",
            transport: transport,
            rssi: rssi
        )
        refreshPeerTelemetry()
    }

    internal func ingestPacketForTesting(
        _ packet: OrchardPacket,
        fromPeerID peerID: String,
        via transport: TransportKind = .bleGATT,
        rssi: Int? = -54
    ) async {
        await processInboundPacket(packet, fromPeerID: peerID, via: transport, rssi: rssi)
    }

    // MARK: - Unified Blind Push Wake Integration

    func registerAPNsTokenIfAuthorized(_ apnsTokenHex: String) async {
        cachedAPNsTokenHex = apnsTokenHex
        await bootstrapIfNeeded()
        guard consentPolicy.allowBlindWakeNotifications,
              SaltBackendConfig.isConfigured,
              let baseURL = URL(string: SaltBackendConfig.baseURLString) else {
            return
        }
        _ = await wakeClient.registerAPNsToken(apnsTokenHex, workerBaseURL: baseURL)
    }

    func rotateAndRevokeWakeID() async {
        await bootstrapIfNeeded()
        let baseURL = SaltBackendConfig.isConfigured ? URL(string: SaltBackendConfig.baseURLString) : nil
        let fresh = await wakeClient.rotateAndRevoke(apnsTokenHex: cachedAPNsTokenHex, workerBaseURL: baseURL)
        wakeIDHex = fresh.wakeID
        await persistWakeCredentials(fresh)
        lastStatusMessage = "Rotated revocable blind wake ID."
    }

    /// Called by `SaltAppDelegate` when a remote notification arrives. Recognizes the
    /// shared Orchard/Salt blind wake schema (`orchard_wake_kind == "dm"`) and resumes
    /// pending catch-up and delivery recovery.
    @discardableResult
    func handleRemoteNotification(_ userInfo: [AnyHashable: Any]) async -> Bool {
        guard BlindPushWakeClient.isBlindMessageWakeNotification(userInfo) else {
            return false
        }
        await bootstrapIfNeeded()
        lastBlindWakeReceivedAt = Date()
        if participationMode != .disabled && !participationMode.blocksInternetTransports {
            nostrTransport?.start(listeningForPubkeyHex: localMeshNodeID)
        }
        await router?.resumeUnresolvedDeliveries()
        return true
    }

    func shutdownForTesting() {
        bleTransport?.stop()
        multipeerTransport?.stop()
        nostrTransport?.stop()
        router?.stopPeriodicRecoveryLoop()
        endLiveActivity()
    }

    // MARK: - Developer Diagnostics

    func captureDiagnosticsSnapshot() async -> MeshDiagnosticsSnapshot {
        await bootstrapIfNeeded()
        let counts = await deliveryStore?.diagnosticsCounts() ?? MessageDeliveryStore.DiagnosticsCounts()
        let ownCount = mailboxStore.entries.filter { $0.role == .own }.count
        let relayedCount = mailboxStore.entries.filter { $0.role == .relayed }.count

        return MeshDiagnosticsSnapshot(
            appNamespace: configuration.appNamespace,
            participationMode: participationMode,
            consentPolicy: consentPolicy,
            connectedPeerCount: connectedPeerCount,
            liveNostrRelayCount: nostrTransport?.liveRelayURLs.count ?? 0,
            relayedPacketsTotal: relayedPacketCount,
            confirmedAckCount: confirmedAckCount,
            mailboxOwnCount: ownCount,
            mailboxRelayedCount: relayedCount,
            ledgerCounts: counts,
            recentRouteDecisions: scoringEngine.recentDecisions,
            transportProfiles: TransportKind.allCases.compactMap { scoringEngine.profiles[$0] }
        )
    }

    @discardableResult
    func runDiagnosticRouteSimulation(
        recipientHash: String = "diagnostic_peer",
        payloadBytes: Int = 512
    ) -> TransportScoringEngine.RouteDecision {
        let effectiveMode = participationMode.blocksInternetTransports ? .offlineOnly : routingPolicy
        let permitted = effectiveMode.permittedTransports(xmtpOperational: false)
        var ready: Set<TransportKind> = []
        if bleTransport?.isRunning == true {
            ready.insert(.bleGATT)
            ready.insert(.bitchatBLE)
        }
        if multipeerTransport?.isRunning == true {
            ready.insert(.multipeerWiFi)
        }
        if nostrTransport?.hasLiveRelay == true {
            ready.insert(.nostrRelay)
        }
        let ctx = TransportScoringEngine.CandidateContext(
            recipientHash: recipientHash,
            payloadBytes: payloadBytes,
            mode: effectiveMode,
            permittedTransports: permitted,
            readyTransports: ready,
            encryptedEligibleTransports: permitted,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            xmtpOperational: false
        )
        return scoringEngine.evaluateRoutes(ctx)
    }

    // MARK: - Internal Routing & Packet Ingress

    private func evaluateRoute(for record: OutboxMessageRecord) -> TransportScoringEngine.RouteDecision {
        let mode = participationMode.blocksInternetTransports ? .offlineOnly : record.policy
        let permitted = mode.permittedTransports(xmtpOperational: false)
        var ready: Set<TransportKind> = []
        if bleTransport?.isRunning == true && connectedPeerCount > 0 {
            ready.insert(.bleGATT)
            ready.insert(.bitchatBLE)
        }
        if multipeerTransport?.isRunning == true && !(multipeerTransport?.connectedPeerIDs.isEmpty ?? true) {
            ready.insert(.multipeerWiFi)
        }
        if nostrTransport?.hasLiveRelay == true {
            ready.insert(.nostrRelay)
        }
        let payloadLen = record.artifacts.staticECDHCiphertext?.count ?? 256
        return scoringEngine.evaluateRoutes(
            TransportScoringEngine.CandidateContext(
                recipientHash: record.recipientHash,
                payloadBytes: payloadLen,
                mode: mode,
                permittedTransports: permitted,
                readyTransports: ready,
                encryptedEligibleTransports: permitted,
                isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                xmtpOperational: false
            )
        )
    }

    private func transmitOutboxRecord(_ record: OutboxMessageRecord, over transport: TransportKind) async -> Bool {
        guard let payloadData = record.artifacts.staticECDHCiphertext else { return false }
        let kind: OrchardPacket.Kind = (record.category == .ecashToken || record.category == .signedBitcoinTx)
            ? .financialPayload
            : .directMessage
        let packet = OrchardPacket(
            id: record.messageID,
            kind: kind,
            ttl: 5,
            senderId: localMeshNodeID,
            recipientId: record.recipientHash,
            encryptedPayload: payloadData,
            appNamespace: "salt"
        )
        switch transport {
        case .bleGATT, .bitchatBLE:
            return bleTransport?.broadcast(packet) ?? false
        case .multipeerWiFi:
            return multipeerTransport?.broadcast(packet) ?? false
        case .nostrRelay:
            guard let json = record.artifacts.nip17WrapEventJSON,
                  let eventID = record.artifacts.nip17WrapEventID,
                  let nostr = nostrTransport else { return false }
            let result = await nostr.publishSignedEventJSON(json, eventID: eventID, logicalPacketID: record.messageID)
            return result.dispatchedToAtLeastOneSocket
        case .heavyNodeLAN, .loraMeshtastic, .xmtpMLS:
            return false
        }
    }

    private func handleInboundPacket(
        _ packet: OrchardPacket,
        fromPeerID peerID: String,
        via transport: TransportKind,
        rssi: Int?
    ) {
        Task { @MainActor [weak self] in
            await self?.processInboundPacket(packet, fromPeerID: peerID, via: transport, rssi: rssi)
        }
    }

    private func processInboundPacket(
        _ packet: OrchardPacket,
        fromPeerID peerID: String,
        via transport: TransportKind,
        rssi: Int?
    ) async {
        guard await dedupCache.markIfNew(packet.id) else { return }

        if packet.kind == .peerPresence,
           let payload = packet.encryptedPayload,
           let announcement = try? MeshPeerAnnouncement.decodeData(payload) {
            peerDirectory.upsert(
                peerID: peerID,
                peerHash: announcement.nodeHash,
                displayName: announcement.displayAlias,
                cashuP2PKPubkeyHex: announcement.cashuP2PKPubkeyHex,
                acceptsDirectTransfers: announcement.acceptsDirectTransfers,
                appNamespace: announcement.appNamespace,
                transport: transport,
                rssi: rssi
            )
            refreshPeerTelemetry()
            return
        }

        peerDirectory.upsert(peerID: peerID, peerHash: packet.senderId, transport: transport, rssi: rssi)
        refreshPeerTelemetry()

        if packet.kind == .ack {
            let evicted = mailboxStore.removeIfAckAuthenticated(packet)
            if evicted, let ackedID = packet.recipientId.flatMap(UUID.init(uuidString:)) {
                confirmedAckCount += 1
                outboundTransferStates[ackedID] = .deliveredToPeer(transport)
                await router?.confirmDelivered(messageID: ackedID, via: transport)
            }
            return
        }

        let isAddressedToMe = (packet.recipientId == localMeshNodeID) || (packet.recipientId == nil && packet.kind == .financialPayload)
        if isAddressedToMe {
            if packet.kind == .financialPayload,
               let data = packet.encryptedPayload,
               let financial = try? MeshFinancialPayload.decodeData(data) {
                ingestInboundFinancialPayload(financial)
                if !pendingInboundBluetoothTransfers.contains(where: { $0.id == financial.id }) {
                    let knownPeer = peerDirectory.peersByID[peerID]
                        ?? peerDirectory.activePeers.first(where: { $0.peerHash == packet.senderId })
                    let senderName = knownPeer?.displayName ?? "Nearby \(packet.appNamespace?.capitalized ?? "Salt") Device"
                    let transfer = InboundBluetoothTransfer(
                        id: financial.id,
                        senderPeerID: peerID,
                        senderNodeHash: packet.senderId,
                        senderDisplayName: senderName,
                        transport: transport,
                        receivedAt: Date(),
                        payload: financial,
                        isAccepted: false,
                        acceptanceSummary: nil
                    )
                    pendingInboundBluetoothTransfers.insert(transfer, at: 0)
                }
                // Confirm durable receipt back to sender over the same local P2P radio.
                sendDeliveryAck(for: packet.id, toPeerID: peerID, via: transport)
            }
            return
        }

        // Opportunistic multi-hop forwarding ONLY if the user explicitly opted into BLE relaying.
        guard consentPolicy.allowBluetoothRelaying else { return }
        var forwarded = packet
        forwarded.decrementTTL()
        guard !forwarded.isExpired else { return }
        mailboxStore.deposit(forwarded, role: .relayed)
        if bleTransport?.broadcast(forwarded) == true || multipeerTransport?.broadcast(forwarded) == true {
            bleTransport?.incrementRelayedCount()
            relayedPacketCount += 1
            updateLiveActivityIfRunning()
        }
    }

    private func refreshPeerTelemetry() {
        let bleCount = (bleTransport?.connectedCentralCount ?? 0) + (bleTransport?.connectedPeripheralCount ?? 0)
        let mpCount = multipeerTransport?.connectedPeerIDs.count ?? 0
        discoveredTransferPeers = peerDirectory.activePeers
        connectedPeerCount = max(peerDirectory.connectedPeerCount, bleCount + mpCount)
        updateLiveActivityIfRunning()
    }

    // MARK: - Sealed Isolated Storage Helpers

    private func persistConsentPolicy() {
        if persistToDefaults, let data = try? JSONEncoder().encode(consentPolicy) {
            UserDefaults.standard.set(data, forKey: Self.consentDefaultsKey)
        }
    }

    private func loadOrCreateIsolatedMeshIdentity() async -> SealedMeshIdentity {
        let url = meshStorageDirectoryURL.appendingPathComponent(Self.identityFileName)
        if let sealed = try? Data(contentsOf: url),
           let decoded = try? await HybridPQVault.shared.unsealCodable(
               SealedMeshIdentity.self,
               from: sealed,
               context: Self.identityContext
           ) {
            if let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: decoded.signingPrivateKeyRaw) {
                let pubB64 = key.publicKey.rawRepresentation.base64EncodedString()
                let canonicalHash = MeshIdentityKeypair.derivePeerHash(fromSigningPublicKeyBase64: pubB64)
                if canonicalHash != decoded.nodeHashHex {
                    let migrated = SealedMeshIdentity(
                        signingPrivateKeyRaw: decoded.signingPrivateKeyRaw,
                        keyAgreementPrivateKeyRaw: decoded.keyAgreementPrivateKeyRaw,
                        nodeHashHex: canonicalHash
                    )
                    if let resealed = try? await HybridPQVault.shared.sealCodable(migrated, context: Self.identityContext) {
                        try? resealed.write(to: url, options: [.atomic, .completeFileProtection])
                    }
                    return migrated
                }
            }
            return decoded
        }

        let keypair = MeshIdentityKeypair()
        let identity = SealedMeshIdentity(
            signingPrivateKeyRaw: keypair.signingPrivateKeyData,
            keyAgreementPrivateKeyRaw: keypair.agreementPrivateKeyData,
            nodeHashHex: keypair.peerHash
        )
        if let sealed = try? await HybridPQVault.shared.sealCodable(identity, context: Self.identityContext) {
            try? sealed.write(to: url, options: [.atomic, .completeFileProtection])
        }
        return identity
    }

    private func loadOrCreateWakeCredentials() async -> BlindPushWakeClient.Credentials {
        let url = meshStorageDirectoryURL.appendingPathComponent(Self.wakeCredsFileName)
        if let sealed = try? Data(contentsOf: url),
           let decoded = try? await HybridPQVault.shared.unsealCodable(
               BlindPushWakeClient.Credentials.self,
               from: sealed,
               context: Self.wakeContext
           ) {
            return decoded
        }
        let fresh = BlindPushWakeClient.Credentials.generate()
        await persistWakeCredentials(fresh)
        return fresh
    }

    private func persistWakeCredentials(_ creds: BlindPushWakeClient.Credentials) async {
        let url = meshStorageDirectoryURL.appendingPathComponent(Self.wakeCredsFileName)
        if let sealed = try? await HybridPQVault.shared.sealCodable(creds, context: Self.wakeContext) {
            try? sealed.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    private struct SealedLedgerKeyRecord: Codable, Sendable {
        let rawBytes: Data
    }

    private func loadOrCreateLedgerKey() async -> SymmetricKey {
        let url = meshStorageDirectoryURL.appendingPathComponent(Self.ledgerKeyFileName)
        if let sealed = try? Data(contentsOf: url),
           let decoded = try? await HybridPQVault.shared.unsealCodable(
               SealedLedgerKeyRecord.self,
               from: sealed,
               context: Self.ledgerKeyContext
           ),
           decoded.rawBytes.count == 32 {
            var raw = decoded.rawBytes
            let key = SymmetricKey(data: raw)
            SaltSecretHygiene.zeroize(&raw)
            return key
        }
        let fresh = SymmetricKey(size: .bits256)
        var raw = fresh.withUnsafeBytes { Data($0) }
        if let sealed = try? await HybridPQVault.shared.sealCodable(
            SealedLedgerKeyRecord(rawBytes: raw),
            context: Self.ledgerKeyContext
        ) {
            try? sealed.write(to: url, options: [.atomic, .completeFileProtection])
        }
        SaltSecretHygiene.zeroize(&raw)
        return fresh
    }
}
