//
//  NFCTransportProtocol.swift
//  Salt
//
//  Hardware-agnostic NFC transport abstractions allowing physical CoreNFC,
//  $0 simulated NTAG213/215/216 cards, and ISO 7816 smart cards to share
//  identical Salt business logic and post-write verification invariants.
//

import Foundation

/// Supported physical and simulated NFC chip form factors with verified user memory ceilings.
enum NFCTagChipType: String, CaseIterable, Codable, Identifiable, Sendable {
    case ntag213
    case ntag215
    case ntag216
    case desfireEV3
    case iso7816SmartCard

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ntag213: return "NXP NTAG213 (144B)"
        case .ntag215: return "NXP NTAG215 (504B)"
        case .ntag216: return "NXP NTAG216 (888B)"
        case .desfireEV3: return "NXP MIFARE DESFire EV3"
        case .iso7816SmartCard: return "ISO 7816 Smart Card (JCOP4 / NUT-CCP)"
        }
    }

    /// Raw user memory capacity in bytes.
    var userMemoryBytes: Int {
        switch self {
        case .ntag213: return 144
        case .ntag215: return 504
        case .ntag216: return 888
        case .desfireEV3: return 4_096
        case .iso7816SmartCard: return 8_192
        }
    }

    /// Safe NDEF message ceiling accounting for Type 2 Tag TLV framing overhead.
    var safeNDEFPayloadCeilingBytes: Int {
        switch self {
        case .ntag213: return 132
        case .ntag215: return 492
        case .ntag216: return 876
        case .desfireEV3: return 3_968
        case .iso7816SmartCard: return 8_000
        }
    }

    var supportsOnCardCryptographicSigning: Bool {
        self == .iso7816SmartCard
    }
}

enum NFCTagStatus: Equatable, Sendable {
    case notSupported
    case readWrite(capacityBytes: Int)
    case readOnly(capacityBytes: Int)

    var capacityBytes: Int {
        switch self {
        case .notSupported: return 0
        case .readWrite(let c), .readOnly(let c): return c
        }
    }
}

/// Hardware-independent NDEF record descriptor for exact byte budgeting and read-back verification.
enum NDEFRecordDescriptor: Codable, Equatable, Sendable {
    case uri(String)
    case media(mimeType: String, payload: Data)
    case text(String)

    /// Exact NDEF encoded byte length (matching NFC Forum RTD URI/Media/Text short & normal records).
    var estimatedNDEFRecordBytes: Int {
        switch self {
        case .uri(let url):
            let stripped = url.hasPrefix("https://")
                ? String(url.dropFirst("https://".count))
                : url
            let payloadLen = 1 + stripped.utf8.count
            let header = payloadLen < 256 ? 3 : 6
            return header + 1 + payloadLen // type "U" (1 byte)
        case .media(let mimeType, let payload):
            let payloadLen = payload.count
            let header = payloadLen < 256 ? 3 : 6
            return header + mimeType.utf8.count + payloadLen
        case .text(let text):
            let payloadLen = 1 + 2 + text.utf8.count // status byte + "en" + UTF-8 text
            let header = payloadLen < 256 ? 3 : 6
            return header + 1 + payloadLen // type "T" (1 byte)
        }
    }

    static func totalEncodedMessageBytes(for records: [NDEFRecordDescriptor]) -> Int {
        let body = records.reduce(0) { $0 + $1.estimatedNDEFRecordBytes }
        let tlvOverhead = body < 255 ? 3 : 5
        return body + tlvOverhead
    }
}

struct NFCWriteVerificationResult: Equatable, Sendable {
    let chipType: NFCTagChipType
    let writtenBytes: Int
    let capacityBytes: Int
    let readBackVerified: Bool
    let lockModeApplied: NTAG215HardwareLockMode
}

enum NFCTransportError: LocalizedError, Equatable, Sendable {
    case unavailable
    case notSupported
    case readOnlyTag
    case insufficientCapacity(requiredBytes: Int, capacityBytes: Int)
    case writeInterruptedMidTransfer
    case readBackVerificationMismatch
    case passwordAuthenticationFailed
    case invalidEnvelopePayload

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "NFC hardware is unavailable on this device."
        case .notSupported:
            return "Tag does not support NDEF formatting."
        case .readOnlyTag:
            return "This NFC card is permanently read-only and cannot be rewritten."
        case .insufficientCapacity(let required, let capacity):
            return "Payload (\(required)B) exceeds card capacity (\(capacity)B). Salt never silently truncates tokens."
        case .writeInterruptedMidTransfer:
            return "Card was removed before the write completed. Your token is preserved in Salt's encrypted NFC recovery journal."
        case .readBackVerificationMismatch:
            return "Post-write read-back verification failed: bytes read from the card did not match the prepared payload."
        case .passwordAuthenticationFailed:
            return "Incorrect 4-byte NTAG write password."
        case .invalidEnvelopePayload:
            return "Prepared NDEF envelope is malformed."
        }
    }
}

/// Shared transport interface implemented by physical `CoreNFC`, `$0` `SimulatedNFCTransport`,
/// and future external NFC readers.
protocol NFCNDEFTransport: Sendable {
    var transportName: String { get }
    var isAvailable: Bool { get async }

    func queryTagStatus() async throws -> NFCTagStatus
    func readRecords() async throws -> [NDEFRecordDescriptor]
    func writeAndVerifyRecords(
        _ records: [NDEFRecordDescriptor],
        lockMode: NTAG215HardwareLockMode,
        unlockPassword: String?
    ) async throws -> NFCWriteVerificationResult
}
