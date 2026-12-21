//
//  PlaidPortfolioService.swift
//  Salt
//
//  Zero-secret Hosted Plaid Link integration (ASWebAuthenticationSession) +
//  Cloudflare Worker relay + Plaid Sandbox preview for abstracted Net Worth.
//  Plaid access tokens NEVER touch iOS storage.
//

import Foundation
import Observation
import AuthenticationServices
#if canImport(UIKit)
import UIKit
#endif

enum PlaidAccountType: String, Codable, Sendable {
    case checking
    case savings
    case brokerage
    case retirement

    var displayName: String {
        switch self {
        case .checking: return "Checking"
        case .savings: return "Savings"
        case .brokerage: return "Brokerage"
        case .retirement: return "Retirement"
        }
    }

    var isCashAccount: Bool {
        self == .checking || self == .savings
    }
}

enum PlaidSecurityType: String, Codable, Sendable {
    case etf
    case stock
    case bond
    case mutualFund
    case cash

    var displayLabel: String {
        switch self {
        case .etf: return "ETF"
        case .stock: return "Stock"
        case .bond: return "Bond"
        case .mutualFund: return "Fund"
        case .cash: return "Cash"
        }
    }
}

struct PlaidLinkedInstitution: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let name: String
    let environment: String
    let isSandbox: Bool
}

struct PlaidAccountSnapshot: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let institutionID: String
    let institutionName: String
    let name: String
    let mask: String?
    let type: PlaidAccountType
    let balanceUSD: Double
}

struct PlaidSecurityHolding: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let institutionID: String
    let institutionName: String
    let symbol: String
    let name: String
    let securityType: PlaidSecurityType
    let quantity: Double
    let valueUSD: Double
    let costBasisUSD: Double?
}

enum PlaidSandboxPreset: String, CaseIterable, Identifiable, Sendable {
    case bankAndBrokerage = "First Platypus Bank & Brokerage"
    case treasuryAndIndex = "Harbor Treasury & Index IRA"

    var id: String { rawValue }
}

private struct PlaidLinkTokenResponseDTO: Decodable, Sendable {
    let linkToken: String?
    let hostedLinkUrl: String?
    let mode: String
    let message: String
}

private struct PlaidExchangeRequestDTO: Encodable, Sendable {
    let publicToken: String
    let institutionName: String
}

private struct PlaidExchangeResponseDTO: Decodable, Sendable {
    let item: PlaidItemClientDTO?
}

private struct PlaidItemClientDTO: Decodable, Sendable {
    let itemId: String
    let institutionName: String
    let environment: String
}

private struct PlaidPortfolioServerDTO: Decodable, Sendable {
    let source: String
    let totalCashUSD: Double
    let totalInvestmentsUSD: Double
    let institutions: [PlaidItemClientDTO]
    let accounts: [PlaidServerAccountDTO]
    let holdings: [PlaidServerHoldingDTO]
}

private struct PlaidServerAccountDTO: Decodable, Sendable {
    let accountId: String
    let institutionName: String
    let name: String
    let mask: String?
    let type: PlaidAccountType
    let balanceUSD: Double
}

private struct PlaidServerHoldingDTO: Decodable, Sendable {
    let holdingId: String
    let institutionName: String
    let symbol: String
    let name: String
    let securityType: PlaidSecurityType
    let quantity: Double
    let valueUSD: Double
    let costBasisUSD: Double?
}

private struct PlaidPersistedState: Codable, Sendable {
    var institutions: [PlaidLinkedInstitution]
    var accounts: [PlaidAccountSnapshot]
    var holdings: [PlaidSecurityHolding]
}

@MainActor
@Observable
final class PlaidPortfolioService {
    static let shared = PlaidPortfolioService()

    private let storageURL: URL
    private(set) var institutions: [PlaidLinkedInstitution] = []
    private(set) var accounts: [PlaidAccountSnapshot] = []
    private(set) var holdings: [PlaidSecurityHolding] = []
    private(set) var isSyncing: Bool = false
    var statusMessage: String?

    var totalCashUSD: Double {
        accounts.filter { $0.type.isCashAccount }.reduce(0) { $0 + max(0, $1.balanceUSD) }
    }

    var totalInvestmentsUSD: Double {
        accounts.filter { !$0.type.isCashAccount }.reduce(0) { $0 + max(0, $1.balanceUSD) }
    }

    var totalTradFiUSD: Double {
        totalCashUSD + totalInvestmentsUSD
    }

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SaltVault", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.storageURL = dir.appendingPathComponent("salt_plaid_portfolio.json")
        }
        load()
    }

    func launchHostedPlaidLink() async {
        isSyncing = true
        defer { isSyncing = false }

        do {
            let intent = await IdempotentOutboxStore.shared.createIntent(
                endpoint: "/v1/plaid/link-token",
                body: Data("{}".utf8),
                rail: "plaid",
                summaryTitle: "Create Plaid Link Token"
            )
            let tokenResp: PlaidLinkTokenResponseDTO = try await SaltBackendClient.shared.executeIdempotentIntent(
                intent,
                responseType: PlaidLinkTokenResponseDTO.self
            )
            guard let urlStr = tokenResp.hostedLinkUrl, let url = URL(string: urlStr) else {
                statusMessage = tokenResp.message
                return
            }

            let callbackURL = try await runWebAuthSession(url: url)
            if let publicToken = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name == "public_token" })?.value {
                let instName = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?
                    .queryItems?
                    .first(where: { $0.name == "institution_name" })?.value ?? "Linked Bank & Brokerage"
                try await exchangeAndSync(publicToken: publicToken, institutionName: instName)
            }
        } catch {
            statusMessage = "Plaid relay is in standby mode. You can connect a Plaid Sandbox Preview account below."
        }
    }

    func handlePlaidCallbackURL(_ url: URL) async {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let publicToken = components.queryItems?.first(where: { $0.name == "public_token" })?.value else {
            return
        }
        let instName = components.queryItems?.first(where: { $0.name == "institution_name" })?.value ?? "Linked Institution"
        try? await exchangeAndSync(publicToken: publicToken, institutionName: instName)
    }

    func connectSandboxPreview(_ preset: PlaidSandboxPreset) {
        let instID = "sandbox-\(preset.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))"
        guard !institutions.contains(where: { $0.id == instID }) else {
            statusMessage = "\(preset.rawValue) is already linked."
            return
        }

        let institution = PlaidLinkedInstitution(
            id: instID,
            name: preset.rawValue,
            environment: "sandbox",
            isSandbox: true
        )
        institutions.append(institution)

        switch preset {
        case .bankAndBrokerage:
            accounts.append(contentsOf: [
                PlaidAccountSnapshot(id: "\(instID)-chk", institutionID: instID, institutionName: preset.rawValue, name: "Everyday Checking", mask: "4821", type: .checking, balanceUSD: 2_450.00),
                PlaidAccountSnapshot(id: "\(instID)-sav", institutionID: instID, institutionName: preset.rawValue, name: "High-Yield Reserve", mask: "9104", type: .savings, balanceUSD: 4_800.00),
                PlaidAccountSnapshot(id: "\(instID)-brk", institutionID: instID, institutionName: preset.rawValue, name: "Individual Brokerage", mask: "7730", type: .brokerage, balanceUSD: 6_350.00)
            ])
            holdings.append(contentsOf: [
                PlaidSecurityHolding(id: "\(instID)-vti", institutionID: instID, institutionName: preset.rawValue, symbol: "VTI", name: "Vanguard Total Stock Market ETF", securityType: .etf, quantity: 12.5, valueUSD: 3_675.00, costBasisUSD: 3_200.00),
                PlaidSecurityHolding(id: "\(instID)-sgov", institutionID: instID, institutionName: preset.rawValue, symbol: "SGOV", name: "iShares 0-3 Month Treasury Bond ETF", securityType: .bond, quantity: 18.0, valueUSD: 1_808.10, costBasisUSD: 1_795.00),
                PlaidSecurityHolding(id: "\(instID)-aapl", institutionID: instID, institutionName: preset.rawValue, symbol: "AAPL", name: "Apple Inc.", securityType: .stock, quantity: 3.64, valueUSD: 866.90, costBasisUSD: 760.00)
            ])
        case .treasuryAndIndex:
            accounts.append(contentsOf: [
                PlaidAccountSnapshot(id: "\(instID)-ira", institutionID: instID, institutionName: preset.rawValue, name: "Roth IRA", mask: "3309", type: .retirement, balanceUSD: 5_200.00)
            ])
            holdings.append(contentsOf: [
                PlaidSecurityHolding(id: "\(instID)-bnd", institutionID: instID, institutionName: preset.rawValue, symbol: "BND", name: "Vanguard Total Bond Market ETF", securityType: .bond, quantity: 30.0, valueUSD: 2_196.00, costBasisUSD: 2_150.00),
                PlaidSecurityHolding(id: "\(instID)-spy", institutionID: instID, institutionName: preset.rawValue, symbol: "SPY", name: "SPDR S&P 500 ETF", securityType: .etf, quantity: 4.97, valueUSD: 3_004.00, costBasisUSD: 2_720.00)
            ])
        }

        statusMessage = "Connected \(preset.rawValue) (Plaid Sandbox)."
        save()
    }

    func refreshLivePortfolio() async {
        guard SaltBackendConfig.isConfigured else { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            let dto: PlaidPortfolioServerDTO = try await SaltBackendClient.shared.fetchGET(
                path: "/v1/plaid/portfolio",
                responseType: PlaidPortfolioServerDTO.self
            )
            let sandboxInstitutions = institutions.filter(\.isSandbox)
            let sandboxAccounts = accounts.filter { acc in sandboxInstitutions.contains { $0.id == acc.institutionID } }
            let sandboxHoldings = holdings.filter { h in sandboxInstitutions.contains { $0.id == h.institutionID } }

            let liveInsts = dto.institutions.map {
                PlaidLinkedInstitution(id: $0.itemId, name: $0.institutionName, environment: $0.environment, isSandbox: false)
            }
            let liveAccs = dto.accounts.map {
                PlaidAccountSnapshot(id: $0.accountId, institutionID: $0.institutionName, institutionName: $0.institutionName, name: $0.name, mask: $0.mask, type: $0.type, balanceUSD: $0.balanceUSD)
            }
            let liveHolds = dto.holdings.map {
                PlaidSecurityHolding(id: $0.holdingId, institutionID: $0.institutionName, institutionName: $0.institutionName, symbol: $0.symbol, name: $0.name, securityType: $0.securityType, quantity: $0.quantity, valueUSD: $0.valueUSD, costBasisUSD: $0.costBasisUSD)
            }

            institutions = sandboxInstitutions + liveInsts
            accounts = sandboxAccounts + liveAccs
            holdings = sandboxHoldings + liveHolds
            save()
        } catch {
            statusMessage = "Refreshed local snapshots."
        }
    }

    func disconnectInstitution(id: String) async {
        if let target = institutions.first(where: { $0.id == id }), !target.isSandbox {
            _ = try? await SaltBackendClient.shared.fetchGET(
                path: "/v1/plaid/portfolio",
                responseType: PlaidPortfolioServerDTO.self
            )
        }
        institutions.removeAll { $0.id == id }
        accounts.removeAll { $0.institutionID == id }
        holdings.removeAll { $0.institutionID == id }
        save()
    }

    private func exchangeAndSync(publicToken: String, institutionName: String) async throws {
        let body = try JSONEncoder().encode(PlaidExchangeRequestDTO(publicToken: publicToken, institutionName: institutionName))
        let intent = await IdempotentOutboxStore.shared.createIntent(
            endpoint: "/v1/plaid/exchange",
            body: body,
            rail: "plaid",
            summaryTitle: "Link \(institutionName)"
        )
        let _: PlaidExchangeResponseDTO = try await SaltBackendClient.shared.executeIdempotentIntent(
            intent,
            responseType: PlaidExchangeResponseDTO.self
        )
        await refreshLivePortfolio()
    }

    private func runWebAuthSession(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let provider = PlaidPresentationAnchorProvider()
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "salt") { callbackURL, error in
                if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else {
                    continuation.resume(throwing: error ?? CancellationError())
                }
            }
            session.presentationContextProvider = provider
            session.prefersEphemeralWebBrowserSession = false
            session.start()
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let state = try? JSONDecoder().decode(PlaidPersistedState.self, from: data) else {
            return
        }
        institutions = state.institutions
        accounts = state.accounts
        holdings = state.holdings
    }

    private func save() {
        let state = PlaidPersistedState(
            institutions: institutions,
            accounts: accounts,
            holdings: holdings
        )
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: storageURL, options: [.atomic])
        }
    }
}

@MainActor
private final class PlaidPresentationAnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if canImport(UIKit)
        if let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first,
           let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first {
            return window
        }
        #endif
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else {
            preconditionFailure("A window scene is required to present Plaid authentication.")
        }
        return ASPresentationAnchor(windowScene: windowScene)
    }
}
