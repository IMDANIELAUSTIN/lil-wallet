//
//  IdempotentAPIClient.swift
//  Salt
//
//  Enforces UUID per-operation idempotency across mobile network drops, routes sensitive operations
//  through Salt's Cloudflare Worker backend (holding zero secrets in Swift), and drives real-time
//  confirmations via Hibernatable Durable Object WebSockets + APNs pushes without polling.
//

import Foundation
import Observation
import CryptoKit
import SwiftUI

extension Notification.Name {
    static let saltRemoteTransferUpdate = Notification.Name("SaltRemoteTransferUpdate")
    static let saltAPNsTokenUpdated = Notification.Name("SaltAPNsTokenUpdated")
    static let saltMoneyOrderUniversalLink = Notification.Name("SaltMoneyOrderUniversalLink")
    static let saltTapToPayCardLink = Notification.Name("SaltTapToPayCardLink")
}

enum SaltNetworkEnvironment: String, CaseIterable, Codable, Identifiable, Sendable {
    case testnet
    case mainnet

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .testnet: return "Testnet (Sandbox)"
        case .mainnet: return "Mainnet"
        }
    }
}

enum SaltBackendConfig {
    private static let baseURLKey = "salt.backend.baseURL"
    private static let networkEnvKey = "salt.networkEnvironment"
    static let defaultUniversalLinkHost = "pay.saltwallet.app"

    static var baseURLString: String {
        get {
            UserDefaults.standard.string(forKey: baseURLKey) ?? "https://salt-wallet-backend.n56cchwdzz.workers.dev"
        }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: baseURLKey)
        }
    }

    static var isConfigured: Bool {
        guard let url = URL(string: baseURLString), let scheme = url.scheme else { return false }
        return scheme == "https" || url.host == "localhost" || url.host == "127.0.0.1"
    }

    static var networkEnvironment: SaltNetworkEnvironment {
        get { networkEnvironment(defaults: .standard) }
        set { setNetworkEnvironment(newValue, defaults: .standard) }
    }

    static func networkEnvironment(defaults: UserDefaults) -> SaltNetworkEnvironment {
        guard let raw = defaults.string(forKey: networkEnvKey),
              let parsed = SaltNetworkEnvironment(rawValue: raw) else {
            return .testnet // Safe beginner sandbox default
        }
        return parsed
    }

    static func setNetworkEnvironment(_ environment: SaltNetworkEnvironment, defaults: UserDefaults) {
        defaults.set(environment.rawValue, forKey: networkEnvKey)
    }
}

struct PendingOperationIntent: Codable, Identifiable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        case created
        case inFlight
        case initiated
        case sponsored
        case attested
        case confirmed
        case failed
    }

    var id: UUID { idempotencyKey }
    let idempotencyKey: UUID
    let endpoint: String
    let payloadDigestHex: String
    let requestBody: Data
    var state: State
    var serverTxID: String?
    var chainTxHash: String?
    var rail: String
    var summaryTitle: String
    let createdAt: Date
    var updatedAt: Date

    var isTerminal: Bool {
        state == .confirmed || state == .failed
    }
}

actor IdempotentOutboxStore {
    static let shared = IdempotentOutboxStore()

    private static let storageFileName = "salt_idempotent_outbox.sealed.bin"
    private static let vaultContext = Data("salt.outbox.v1".utf8)
    private var cachedIntents: [PendingOperationIntent]?

    private init() {}

    private func storageURL() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SaltVault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(Self.storageFileName)
    }

    func loadAll() async -> [PendingOperationIntent] {
        if let cachedIntents {
            return cachedIntents
        }
        let url = storageURL()
        guard let data = try? Data(contentsOf: url),
              let decoded = try? await HybridPQVault.shared.unsealCodable([PendingOperationIntent].self, from: data, context: Self.vaultContext) else {
            cachedIntents = []
            return []
        }
        cachedIntents = decoded
        return decoded
    }

    private func saveAll(_ intents: [PendingOperationIntent]) async {
        cachedIntents = intents
        if let sealed = try? await HybridPQVault.shared.sealCodable(intents, context: Self.vaultContext) {
            try? sealed.write(to: storageURL(), options: [.atomic, .completeFileProtection])
        }
    }

    /// Creates & seals an immutable UUID intent before any network call fires.
    @discardableResult
    func createIntent(
        endpoint: String,
        body: Data,
        rail: String,
        summaryTitle: String
    ) async -> PendingOperationIntent {
        let digest = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        let intent = PendingOperationIntent(
            idempotencyKey: UUID(),
            endpoint: endpoint,
            payloadDigestHex: digest,
            requestBody: body,
            state: .created,
            serverTxID: nil,
            chainTxHash: nil,
            rail: rail,
            summaryTitle: summaryTitle,
            createdAt: Date(),
            updatedAt: Date()
        )
        var all = await loadAll()
        all.insert(intent, at: 0)
        await saveAll(Array(all.prefix(100)))
        return intent
    }

    func updateIntent(
        idempotencyKey: UUID,
        state: PendingOperationIntent.State,
        serverTxID: String? = nil,
        chainTxHash: String? = nil
    ) async {
        var all = await loadAll()
        guard let idx = all.firstIndex(where: { $0.idempotencyKey == idempotencyKey }) else { return }
        all[idx].state = state
        if let serverTxID { all[idx].serverTxID = serverTxID }
        if let chainTxHash { all[idx].chainTxHash = chainTxHash }
        all[idx].updatedAt = Date()
        await saveAll(all)
    }

    func updateFromWebhook(txId: String?, idempotencyKey: UUID?, status: String, chainTxHash: String?) async {
        var all = await loadAll()
        let idx = all.firstIndex { intent in
            if let idempotencyKey, intent.idempotencyKey == idempotencyKey { return true }
            if let txId, intent.serverTxID == txId { return true }
            return false
        }
        guard let idx else { return }
        if let mapped = PendingOperationIntent.State(rawValue: status) {
            all[idx].state = mapped
        }
        if let chainTxHash { all[idx].chainTxHash = chainTxHash }
        all[idx].updatedAt = Date()
        await saveAll(all)
    }
}

enum SaltBackendError: LocalizedError, Sendable {
    case invalidEndpoint
    case serverError(Int, String)
    case localOfflineSimulationUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Invalid backend endpoint URL."
        case .serverError(let code, let message):
            return "Backend error (\(code)): \(message)"
        case .localOfflineSimulationUnavailable:
            return "Mainnet backend endpoint isn't reachable."
        }
    }
}

actor SaltBackendClient {
    static let shared = SaltBackendClient()

    private let session: URLSession
    private var hasRegisteredDevice = false

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    func ensureDeviceAttested() async throws {
        guard !hasRegisteredDevice else { return }
        guard let url = URL(string: "\(SaltBackendConfig.baseURLString)/v1/auth/attest") else {
            throw SaltBackendError.invalidEndpoint
        }
        let client = AppAttestClient.shared
        let deviceId = await client.getOrCreateDeviceID()
        let keyId = await client.attestKeyIdentifierIfAvailable()
        let mldsa = try await client.loadOrCreateMLDSA65Key()

        let payload: [String: String] = [
            "deviceId": deviceId,
            "attestationKeyId": keyId,
            "mldsa65PublicKeyB64": mldsa.publicKey.rawRepresentation.base64EncodedString(),
            "environment": "development"
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(payload)

        let (_, res) = try await session.data(for: req)
        if let http = res as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
            hasRegisteredDevice = true
        }
    }

    /// Executes an idempotent POST using the persisted UUID intent; safe to retry on timeouts
    /// without ever double-charging the user or double-sponsoring gas.
    func executeIdempotentIntent<Response: Decodable>(
        _ intent: PendingOperationIntent,
        responseType: Response.Type
    ) async throws -> Response {
        try? await ensureDeviceAttested()

        guard let url = URL(string: "\(SaltBackendConfig.baseURLString)\(intent.endpoint)") else {
            throw SaltBackendError.invalidEndpoint
        }

        await IdempotentOutboxStore.shared.updateIntent(idempotencyKey: intent.idempotencyKey, state: .inFlight)

        let headers = try await AppAttestClient.shared.signRequest(
            method: "POST",
            path: intent.endpoint,
            idempotencyKey: intent.idempotencyKey,
            bodyData: intent.requestBody
        )

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(intent.idempotencyKey.uuidString.lowercased(), forHTTPHeaderField: "X-Idempotency-Key")
        req.setValue(headers.deviceId, forHTTPHeaderField: "x-salt-device-id")
        req.setValue(headers.timestamp, forHTTPHeaderField: "x-salt-timestamp")
        req.setValue(headers.appAttestAssertionB64, forHTTPHeaderField: "x-salt-app-attest")
        req.setValue(headers.mldsa65SignatureB64, forHTTPHeaderField: "x-salt-mldsa-sig")
        req.httpBody = intent.requestBody

        let (data, res) = try await session.data(for: req)
        guard let http = res as? HTTPURLResponse else {
            throw SaltBackendError.serverError(0, "Non-HTTP response")
        }

        if (200..<300).contains(http.statusCode) {
            let decoded = try JSONDecoder().decode(Response.self, from: data)
            return decoded
        }

        let errText = String(data: data, encoding: .utf8) ?? "Unknown upstream error"
        throw SaltBackendError.serverError(http.statusCode, errText)
    }

    func fetchGET<Response: Decodable>(
        path: String,
        responseType: Response.Type,
        requireAttestHeaders: Bool = true
    ) async throws -> Response {
        guard let url = URL(string: "\(SaltBackendConfig.baseURLString)\(path)") else {
            throw SaltBackendError.invalidEndpoint
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"

        if requireAttestHeaders {
            try? await ensureDeviceAttested()
            let headers = try await AppAttestClient.shared.signRequest(
                method: "GET",
                path: path,
                idempotencyKey: nil,
                bodyData: Data()
            )
            req.setValue(headers.deviceId, forHTTPHeaderField: "x-salt-device-id")
            req.setValue(headers.timestamp, forHTTPHeaderField: "x-salt-timestamp")
            req.setValue(headers.appAttestAssertionB64, forHTTPHeaderField: "x-salt-app-attest")
            req.setValue(headers.mldsa65SignatureB64, forHTTPHeaderField: "x-salt-mldsa-sig")
        }

        let (data, res) = try await session.data(for: req)
        guard let http = res as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (res as? HTTPURLResponse)?.statusCode ?? 0
            let msg = String(data: data, encoding: .utf8) ?? "Request failed"
            throw SaltBackendError.serverError(code, msg)
        }

        return try JSONDecoder().decode(Response.self, from: data)
    }

    func registerAPNsToken(_ tokenHex: String) async {
        guard !tokenHex.isEmpty,
              let url = URL(string: "\(SaltBackendConfig.baseURLString)/v1/push/register") else {
            return
        }
        try? await ensureDeviceAttested()
        let body = (try? JSONEncoder().encode(["apnsToken": tokenHex, "environment": "sandbox"])) ?? Data()
        guard let headers = try? await AppAttestClient.shared.signRequest(
            method: "POST",
            path: "/v1/push/register",
            idempotencyKey: nil,
            bodyData: body
        ) else { return }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(headers.deviceId, forHTTPHeaderField: "x-salt-device-id")
        req.setValue(headers.timestamp, forHTTPHeaderField: "x-salt-timestamp")
        req.setValue(headers.appAttestAssertionB64, forHTTPHeaderField: "x-salt-app-attest")
        req.setValue(headers.mldsa65SignatureB64, forHTTPHeaderField: "x-salt-mldsa-sig")
        req.httpBody = body
        _ = try? await session.data(for: req)
    }
}

struct LiveWebhookStatusFrame: Codable, Sendable {
    let type: String
    let txId: String?
    let idempotencyKey: String?
    let rail: String?
    let status: String?
    let chainTxHash: String?
    let updatedAt: Int?
}

@MainActor
@Observable
final class RealtimeStatusCoordinator {
    static let shared = RealtimeStatusCoordinator()

    var pendingIntents: [PendingOperationIntent] = []
    var isSocketConnected = false
    var latestEventBanner: String?

    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?

    private init() {
        NotificationCenter.default.addObserver(
            forName: .saltRemoteTransferUpdate,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let txId = notification.userInfo?["txId"] as? String
            let status = notification.userInfo?["status"] as? String
            let hash = notification.userInfo?["chainTxHash"] as? String
            guard let status else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                await IdempotentOutboxStore.shared.updateFromWebhook(
                    txId: txId,
                    idempotencyKey: nil,
                    status: status,
                    chainTxHash: hash
                )
                await self.refreshOutbox()
            }
        }
    }

    func refreshOutbox() async {
        pendingIntents = await IdempotentOutboxStore.shared.loadAll()
        let hasActive = pendingIntents.contains { !$0.isTerminal }
        if hasActive && webSocketTask == nil {
            await connectForegroundSocketIfNeeded()
        } else if !hasActive {
            disconnectSocket()
        }
    }

    func connectForegroundSocketIfNeeded() async {
        guard webSocketTask == nil else { return }
        let deviceId = await AppAttestClient.shared.getOrCreateDeviceID()
        let wsBase = SaltBackendConfig.baseURLString
            .replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        guard let url = URL(string: "\(wsBase)/v1/ws?deviceId=\(deviceId)") else { return }

        let task = URLSession.shared.webSocketTask(with: url)
        webSocketTask = task
        task.resume()
        isSocketConnected = true

        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let msg = try? await task.receive() else { break }
                if case .string(let text) = msg,
                   let data = text.data(using: .utf8),
                   let frame = try? JSONDecoder().decode(LiveWebhookStatusFrame.self, from: data),
                   frame.type == "tx_status",
                   let status = frame.status {
                    let parsedKey = frame.idempotencyKey.flatMap(UUID.init(uuidString:))
                    await IdempotentOutboxStore.shared.updateFromWebhook(
                        txId: frame.txId,
                        idempotencyKey: parsedKey,
                        status: status,
                        chainTxHash: frame.chainTxHash
                    )
                    await MainActor.run {
                        self?.latestEventBanner = "\(frame.rail?.uppercased() ?? "Transfer"): \(status.capitalized)"
                    }
                    await self?.refreshOutbox()
                }
            }
            await MainActor.run {
                self?.isSocketConnected = false
                self?.webSocketTask = nil
            }
        }
    }

    func disconnectSocket() {
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        isSocketConnected = false
    }

    /// Single conditional reconciliation when returning from background if any pending item looks stale (>90s).
    func reconcileStaleOnForegroundResume() async {
        await refreshOutbox()
        let cutoff = Date().addingTimeInterval(-90)
        for intent in pendingIntents where !intent.isTerminal && intent.updatedAt < cutoff {
            guard let serverTxID = intent.serverTxID else { continue }
            if let dto = try? await SaltBackendClient.shared.fetchGET(
                path: "/v1/transfers/\(serverTxID)",
                responseType: LiveWebhookStatusFrame.self
            ), let status = dto.status {
                await IdempotentOutboxStore.shared.updateFromWebhook(
                    txId: serverTxID,
                    idempotencyKey: intent.idempotencyKey,
                    status: status,
                    chainTxHash: dto.chainTxHash
                )
            }
        }
        await refreshOutbox()
    }
}
