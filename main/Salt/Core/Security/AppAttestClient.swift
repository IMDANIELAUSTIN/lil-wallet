//
//  AppAttestClient.swift
//  Salt
//
//  Manages per-install DeviceCheck App Attest identity + NIST ML-DSA-65 request signing.
//  Zero vendor API keys are ever stored in Swift; sensitive requests authenticate through these headers.
//

import Foundation
import CryptoKit
#if canImport(DeviceCheck) && os(iOS)
import DeviceCheck
#endif

struct SignedDeviceHeaders: Sendable {
    let deviceId: String
    let timestamp: String
    let appAttestAssertionB64: String
    let mldsa65SignatureB64: String
    let mldsa65PublicKeyB64: String
}

actor AppAttestClient {
    static let shared = AppAttestClient()

    private static let deviceIdAccount = "salt.attest.device_id.v1"
    private static let mldsa65Account = "salt.attest.mldsa65.v1"
    private static let appAttestKeyAccount = "salt.attest.key_id.v1"

    private init() {}

    func getOrCreateDeviceID() -> String {
        if let existing = SaltKeychainStore.read(account: Self.deviceIdAccount),
           let str = String(data: existing, encoding: .utf8),
           !str.isEmpty {
            return str
        }
        let fresh = UUID().uuidString.lowercased()
        SaltKeychainStore.writeDeviceOnly(Data(fresh.utf8), for: Self.deviceIdAccount)
        return fresh
    }

    func loadOrCreateMLDSA65Key() throws -> MLDSA65.PrivateKey {
        if let blob = SaltKeychainStore.read(account: Self.mldsa65Account),
           let existing = try? MLDSA65.PrivateKey(integrityCheckedRepresentation: blob) {
            return existing
        }
        let generated = try MLDSA65.PrivateKey()
        SaltKeychainStore.writeDeviceOnly(generated.integrityCheckedRepresentation, for: Self.mldsa65Account)
        return generated
    }

    func attestKeyIdentifierIfAvailable() async -> String {
        if let cached = SaltKeychainStore.read(account: Self.appAttestKeyAccount),
           let keyId = String(data: cached, encoding: .utf8),
           !keyId.isEmpty {
            return keyId
        }

        #if canImport(DeviceCheck) && os(iOS)
        if DCAppAttestService.shared.isSupported {
            if let generatedId = try? await DCAppAttestService.shared.generateKey() {
                SaltKeychainStore.writeDeviceOnly(Data(generatedId.utf8), for: Self.appAttestKeyAccount)
                return generatedId
            }
        }
        #endif

        let fallbackId = "sim-\(getOrCreateDeviceID())"
        SaltKeychainStore.writeDeviceOnly(Data(fallbackId.utf8), for: Self.appAttestKeyAccount)
        return fallbackId
    }

    func signRequest(
        method: String,
        path: String,
        idempotencyKey: UUID?,
        bodyData: Data
    ) async throws -> SignedDeviceHeaders {
        let deviceId = getOrCreateDeviceID()
        let timestamp = String(Int(Date().timeIntervalSince1970))
        let signingKey = try loadOrCreateMLDSA65Key()

        let bodyDigest = SHA256.hash(data: bodyData)
            .map { String(format: "%02x", $0) }
            .joined()
        let canonicalPayload = [
            method.uppercased(),
            path,
            idempotencyKey?.uuidString.lowercased() ?? "",
            timestamp,
            bodyDigest
        ].joined(separator: "\n")

        let canonicalData = Data(canonicalPayload.utf8)
        let mldsaSignature = try signingKey.signature(for: canonicalData)

        var assertionData = Data("unattested-sim".utf8)
        #if canImport(DeviceCheck) && os(iOS)
        if DCAppAttestService.shared.isSupported {
            let keyId = await attestKeyIdentifierIfAvailable()
            if !keyId.hasPrefix("sim-") {
                let clientHash = Data(SHA256.hash(data: canonicalData))
                if let hardwareAssertion = try? await DCAppAttestService.shared.generateAssertion(keyId, clientDataHash: clientHash) {
                    assertionData = hardwareAssertion
                }
            }
        }
        #endif

        return SignedDeviceHeaders(
            deviceId: deviceId,
            timestamp: timestamp,
            appAttestAssertionB64: assertionData.base64EncodedString(),
            mldsa65SignatureB64: mldsaSignature.base64EncodedString(),
            mldsa65PublicKeyB64: signingKey.publicKey.rawRepresentation.base64EncodedString()
        )
    }
}
