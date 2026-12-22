//
//  SmartCardAPDUTransport.swift
//  Salt
//
//  ISO 7816-4 APDU transport abstraction for reloadable secure payment smart cards
//  (e.g., NXP JCOP4 J3R180 running the open-source MIT Cashu Card `NUT-CCP` JavaCard
//  applet), paired with:
//  1. A local TCP client seam targeting `cardsim` (`127.0.0.1:9876`) for $0 hardware simulation.
//  2. An in-memory `SimulatedSmartCardAPDUTransport` for automated Swift Testing (PIN,
//     spending limits, on-card key generation, and Schnorr/attestation authorization).
//

import Foundation
import CryptoKit
import Network

/// ISO 7816-4 Command APDU (`CLA INS P1 P2 [Lc Data] [Le]`).
struct ISO7816APDUCommand: Equatable, Sendable {
    let cla: UInt8
    let ins: UInt8
    let p1: UInt8
    let p2: UInt8
    let data: Data
    let le: UInt8?

    init(cla: UInt8, ins: UInt8, p1: UInt8, p2: UInt8, data: Data = Data(), le: UInt8? = nil) {
        self.cla = cla
        self.ins = ins
        self.p1 = p1
        self.p2 = p2
        self.data = data
        self.le = le
    }

    var encodedBytes: Data {
        var bytes = Data([cla, ins, p1, p2])
        if !data.isEmpty {
            bytes.append(UInt8(min(255, data.count)))
            bytes.append(data.prefix(255))
        }
        if let le {
            bytes.append(le)
        }
        return bytes
    }
}

/// ISO 7816-4 Response APDU (`[Data] SW1 SW2`).
struct ISO7816APDUResponse: Equatable, Sendable {
    let data: Data
    let sw1: UInt8
    let sw2: UInt8

    var statusWord: UInt16 {
        (UInt16(sw1) << 8) | UInt16(sw2)
    }

    var isSuccess: Bool {
        sw1 == 0x90 && sw2 == 0x00
    }

    init(data: Data = Data(), sw1: UInt8, sw2: UInt8) {
        self.data = data
        self.sw1 = sw1
        self.sw2 = sw2
    }

    init?(rawBytes: Data) {
        guard rawBytes.count >= 2 else { return nil }
        self.data = rawBytes.dropLast(2)
        self.sw1 = rawBytes[rawBytes.count - 2]
        self.sw2 = rawBytes[rawBytes.count - 1]
    }
}

enum SmartCardAPDUError: LocalizedError, Equatable, Sendable {
    case connectionFailed(String)
    case malformedResponse
    case statusError(sw1: UInt8, sw2: UInt8)
    case pinLocked
    case spendingLimitExceeded(requestedSats: UInt64, limitSats: UInt64)

    var errorDescription: String? {
        switch self {
        case .connectionFailed(let msg):
            return "Smart card connection failed: \(msg)"
        case .malformedResponse:
            return "Smart card returned a malformed APDU response."
        case .statusError(let sw1, let sw2):
            return String(format: "Smart card rejected APDU (SW=%02X%02X).", sw1, sw2)
        case .pinLocked:
            return "Smart card PIN is locked after too many incorrect attempts."
        case .spendingLimitExceeded(let req, let limit):
            return "Requested card payment (\(req) sats) exceeds the card's per-transaction limit (\(limit) sats)."
        }
    }
}

/// Transport protocol for communicating with ISO 7816 smart cards (CoreNFC `NFCISO7816Tag`,
/// `cardsim` TCP simulator, or in-memory unit-test card).
protocol SmartCardAPDUTransport: Sendable {
    func transceive(_ command: ISO7816APDUCommand) async throws -> ISO7816APDUResponse
}

/// Canonical APDU command builders targeting the Cashu Card (`NUT-CCP`) JavaCard protocol.
enum CashuCardNUTCCPAPDU {
    /// Experimental Cashu Card Application Identifier (AID).
    static let cashuCardAID = Data([0xF0, 0x43, 0x41, 0x53, 0x48, 0x55, 0x01])

    static func selectApplet() -> ISO7816APDUCommand {
        ISO7816APDUCommand(cla: 0x00, ins: 0xA4, p1: 0x04, p2: 0x00, data: cashuCardAID, le: 0x00)
    }

    static func getPublicKey() -> ISO7816APDUCommand {
        ISO7816APDUCommand(cla: 0x80, ins: 0x10, p1: 0x00, p2: 0x00, le: 0x00)
    }

    static func verifyPIN(_ pin: String) -> ISO7816APDUCommand {
        ISO7816APDUCommand(cla: 0x80, ins: 0x20, p1: 0x00, p2: 0x00, data: Data(pin.utf8))
    }

    static func signChallenge(amountSats: UInt64, challengeHash32: Data) -> ISO7816APDUCommand {
        var payload = Data()
        var beAmount = amountSats.bigEndian
        withUnsafeBytes(of: &beAmount) { payload.append(contentsOf: $0) }
        payload.append(challengeHash32.prefix(32))
        return ISO7816APDUCommand(cla: 0x80, ins: 0x30, p1: 0x00, p2: 0x00, data: payload, le: 0x00)
    }
}

/// Local TCP transport seam connecting to the Cashu Card `cardsim` (`jCardSim`) simulator
/// listening on `127.0.0.1:9876` (length-prefixed 2-byte big-endian APDU frames).
actor CardSimTCPAPDUTransport: SmartCardAPDUTransport {
    let host: String
    let port: UInt16

    init(host: String = "127.0.0.1", port: UInt16 = 9876) {
        self.host = host
        self.port = port
    }

    func transceive(_ command: ISO7816APDUCommand) async throws -> ISO7816APDUResponse {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw SmartCardAPDUError.connectionFailed("Invalid TCP port \(port)")
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
        let connection = NWConnection(to: endpoint, using: .tcp)

        return try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "com.astndsgn.salt.cardsim.apdu")
            final class ResumeGuard: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                func claim() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return false }
                    resumed = true
                    return true
                }
            }
            let guardBox = ResumeGuard()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let apdu = command.encodedBytes
                    var frame = Data()
                    var len = UInt16(apdu.count).bigEndian
                    withUnsafeBytes(of: &len) { frame.append(contentsOf: $0) }
                    frame.append(apdu)

                    connection.send(content: frame, completion: .contentProcessed { sendErr in
                        if let sendErr {
                            connection.cancel()
                            if guardBox.claim() {
                                continuation.resume(throwing: SmartCardAPDUError.connectionFailed(sendErr.localizedDescription))
                            }
                            return
                        }
                        connection.receive(minimumIncompleteLength: 2, maximumLength: 2) { lenData, _, _, recvErr in
                            if let recvErr {
                                connection.cancel()
                                if guardBox.claim() {
                                    continuation.resume(throwing: SmartCardAPDUError.connectionFailed(recvErr.localizedDescription))
                                }
                                return
                            }
                            guard let lenData, lenData.count == 2 else {
                                connection.cancel()
                                if guardBox.claim() {
                                    continuation.resume(throwing: SmartCardAPDUError.malformedResponse)
                                }
                                return
                            }
                            let respLen = Int((UInt16(lenData[0]) << 8) | UInt16(lenData[1]))
                            connection.receive(minimumIncompleteLength: respLen, maximumLength: respLen) { bodyData, _, _, bodyErr in
                                connection.cancel()
                                if let bodyErr {
                                    if guardBox.claim() {
                                        continuation.resume(throwing: SmartCardAPDUError.connectionFailed(bodyErr.localizedDescription))
                                    }
                                    return
                                }
                                guard let bodyData, let parsed = ISO7816APDUResponse(rawBytes: bodyData) else {
                                    if guardBox.claim() {
                                        continuation.resume(throwing: SmartCardAPDUError.malformedResponse)
                                    }
                                    return
                                }
                                if guardBox.claim() {
                                    continuation.resume(returning: parsed)
                                }
                            }
                        }
                    })
                case .failed(let err):
                    connection.cancel()
                    if guardBox.claim() {
                        continuation.resume(throwing: SmartCardAPDUError.connectionFailed(err.localizedDescription))
                    }
                case .cancelled:
                    if guardBox.claim() {
                        continuation.resume(throwing: SmartCardAPDUError.connectionFailed("Connection cancelled"))
                    }
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }
}

/// Pure-Swift in-memory smart card applet simulator for $0 automated testing of
/// on-card key generation, PIN retry lockout, per-tx limits, and card-signed payment auth.
actor SimulatedSmartCardAPDUTransport: SmartCardAPDUTransport {
    private let cardSigningKey = Curve25519.Signing.PrivateKey()
    private let pinCode: String
    private let perTransactionLimitSats: UInt64
    private var remainingPINAttempts: Int = 3
    private var isPINVerified = false
    private var isSelected = false

    init(pinCode: String = "1234", perTransactionLimitSats: UInt64 = 50_000) {
        self.pinCode = pinCode
        self.perTransactionLimitSats = perTransactionLimitSats
    }

    var publicKeyData: Data {
        cardSigningKey.publicKey.rawRepresentation
    }

    func transceive(_ command: ISO7816APDUCommand) async throws -> ISO7816APDUResponse {
        // SELECT AID
        if command.cla == 0x00 && command.ins == 0xA4 {
            guard command.data == CashuCardNUTCCPAPDU.cashuCardAID else {
                return ISO7816APDUResponse(sw1: 0x6A, sw2: 0x82) // File/AID not found
            }
            isSelected = true
            return ISO7816APDUResponse(data: Data("NUT-CCP-SIM-V1".utf8), sw1: 0x90, sw2: 0x00)
        }

        guard isSelected else {
            return ISO7816APDUResponse(sw1: 0x69, sw2: 0x85) // Conditions of use not satisfied
        }

        switch command.ins {
        case 0x10: // GET PUBKEY
            return ISO7816APDUResponse(data: cardSigningKey.publicKey.rawRepresentation, sw1: 0x90, sw2: 0x00)

        case 0x20: // VERIFY PIN
            guard remainingPINAttempts > 0 else {
                throw SmartCardAPDUError.pinLocked
            }
            if String(data: command.data, encoding: .utf8) == pinCode {
                remainingPINAttempts = 3
                isPINVerified = true
                return ISO7816APDUResponse(sw1: 0x90, sw2: 0x00)
            } else {
                remainingPINAttempts -= 1
                isPINVerified = false
                if remainingPINAttempts == 0 {
                    throw SmartCardAPDUError.pinLocked
                }
                return ISO7816APDUResponse(sw1: 0x63, sw2: UInt8(0xC0 | remainingPINAttempts))
            }

        case 0x30: // SIGN PAYMENT CHALLENGE
            guard isPINVerified else {
                return ISO7816APDUResponse(sw1: 0x69, sw2: 0x82) // Security status not satisfied
            }
            guard command.data.count >= 40 else {
                return ISO7816APDUResponse(sw1: 0x67, sw2: 0x00) // Wrong length
            }
            let amountSats = command.data.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard amountSats <= perTransactionLimitSats else {
                throw SmartCardAPDUError.spendingLimitExceeded(
                    requestedSats: amountSats,
                    limitSats: perTransactionLimitSats
                )
            }
            let challenge = command.data.dropFirst(8).prefix(32)
            let sig = try cardSigningKey.signature(for: challenge)
            return ISO7816APDUResponse(data: sig, sw1: 0x90, sw2: 0x00)

        default:
            return ISO7816APDUResponse(sw1: 0x6D, sw2: 0x00) // INS not supported
        }
    }
}
