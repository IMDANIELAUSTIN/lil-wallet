//
//  SimulatedNFCTransport.swift
//  Salt
//
//  Hardware-accurate $0 NFC card simulator supporting NTAG213 (144B), NTAG215 (504B),
//  and NTAG216 (888B) memory ceilings, reversible 4-byte PWD protection, permanent OTP
//  locks, card cloning (for copied-card double-spend tests), and injectable write/readback
//  faults (mid-write tear, corrupted read-back, insufficient capacity).
//

import Foundation

enum SimulatedNFCFault: Equatable, Sendable {
    case none
    case tearMidWrite
    case corruptReadback
    case readOnlyTag
    case notSupported
    case insufficientCapacityOverride(Int)
}

/// Virtual NFC card storing exact NDEF records, hardware lock state, and chip capacity.
actor SimulatedNFCCard {
    let uidHex: String
    let chipType: NFCTagChipType
    private(set) var storedRecords: [NDEFRecordDescriptor]
    private(set) var isPermanentlyReadOnly: Bool
    private(set) var writePasswordBytes: [UInt8]?
    private(set) var writeCount: Int = 0

    init(
        chipType: NFCTagChipType = .ntag215,
        uidHex: String = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(14)),
        storedRecords: [NDEFRecordDescriptor] = [],
        isPermanentlyReadOnly: Bool = false,
        writePasswordBytes: [UInt8]? = nil
    ) {
        self.uidHex = uidHex
        self.chipType = chipType
        self.storedRecords = storedRecords
        self.isPermanentlyReadOnly = isPermanentlyReadOnly
        self.writePasswordBytes = writePasswordBytes
    }

    func capacityBytes() -> Int {
        chipType.userMemoryBytes
    }

    func readStoredRecords() -> [NDEFRecordDescriptor] {
        storedRecords
    }

    func applyRecords(
        _ records: [NDEFRecordDescriptor],
        lockMode: NTAG215HardwareLockMode,
        unlockPassword: String?
    ) throws {
        guard !isPermanentlyReadOnly else {
            throw NFCTransportError.readOnlyTag
        }
        if let existingPwd = writePasswordBytes {
            guard let unlockPassword,
                  NTAG215HardwareLockMode.fourBytePassword(from: unlockPassword) == existingPwd else {
                throw NFCTransportError.passwordAuthenticationFailed
            }
        }

        let neededBytes = NDEFRecordDescriptor.totalEncodedMessageBytes(for: records)
        guard neededBytes <= chipType.userMemoryBytes else {
            throw NFCTransportError.insufficientCapacity(
                requiredBytes: neededBytes,
                capacityBytes: chipType.userMemoryBytes
            )
        }

        storedRecords = records
        writeCount += 1

        switch lockMode {
        case .none:
            break
        case .reversiblePassword(let passphrase):
            writePasswordBytes = NTAG215HardwareLockMode.fourBytePassword(from: passphrase)
        case .permanentHardwareLock:
            isPermanentlyReadOnly = true
        }
    }

    func removePassword(currentPassword: String) throws {
        guard let existingPwd = writePasswordBytes else { return }
        guard NTAG215HardwareLockMode.fourBytePassword(from: currentPassword) == existingPwd else {
            throw NFCTransportError.passwordAuthenticationFailed
        }
        writePasswordBytes = nil
    }

    /// Produces an unauthorized physical clone carrying identical NDEF records (different UID),
    /// matching real-world NTAG21x bearer-card copying for double-spend & P2PK tests.
    func cloneCard() -> SimulatedNFCCard {
        SimulatedNFCCard(
            chipType: chipType,
            storedRecords: storedRecords,
            isPermanentlyReadOnly: false,
            writePasswordBytes: nil
        )
    }
}

/// Software-simulated `NFCNDEFTransport` allowing full end-to-end Money Order, P2PK Check,
/// capacity-overflow, copied-card, and interrupted-write testing without purchasing NFC hardware.
actor SimulatedNFCTransport: NFCNDEFTransport {
    nonisolated let transportName = "Simulated NFC (NTAG21x)"

    private var activeCard: SimulatedNFCCard
    private var injectedFault: SimulatedNFCFault = .none

    init(card: SimulatedNFCCard = SimulatedNFCCard(chipType: .ntag215)) {
        self.activeCard = card
    }

    var isAvailable: Bool {
        true
    }

    func insertCard(_ card: SimulatedNFCCard) {
        activeCard = card
    }

    func currentCard() -> SimulatedNFCCard {
        activeCard
    }

    func setFault(_ fault: SimulatedNFCFault) {
        injectedFault = fault
    }

    func queryTagStatus() async throws -> NFCTagStatus {
        switch injectedFault {
        case .notSupported:
            return .notSupported
        case .readOnlyTag:
            return .readOnly(capacityBytes: await activeCard.capacityBytes())
        case .insufficientCapacityOverride(let forcedCapacity):
            return .readWrite(capacityBytes: forcedCapacity)
        default:
            let cap = await activeCard.capacityBytes()
            if await activeCard.isPermanentlyReadOnly {
                return .readOnly(capacityBytes: cap)
            }
            return .readWrite(capacityBytes: cap)
        }
    }

    func readRecords() async throws -> [NDEFRecordDescriptor] {
        if injectedFault == .notSupported {
            throw NFCTransportError.notSupported
        }
        return await activeCard.readStoredRecords()
    }

    func writeAndVerifyRecords(
        _ records: [NDEFRecordDescriptor],
        lockMode: NTAG215HardwareLockMode,
        unlockPassword: String? = nil
    ) async throws -> NFCWriteVerificationResult {
        let status = try await queryTagStatus()
        guard case .readWrite(let reportedCapacity) = status else {
            if case .readOnly = status {
                throw NFCTransportError.readOnlyTag
            }
            throw NFCTransportError.notSupported
        }

        let requiredBytes = NDEFRecordDescriptor.totalEncodedMessageBytes(for: records)
        guard requiredBytes <= reportedCapacity else {
            throw NFCTransportError.insufficientCapacity(
                requiredBytes: requiredBytes,
                capacityBytes: reportedCapacity
            )
        }

        if injectedFault == .tearMidWrite {
            throw NFCTransportError.writeInterruptedMidTransfer
        }

        // Write without locking first so we verify read-back BEFORE applying permanent OTP lock
        try await activeCard.applyRecords(records, lockMode: .none, unlockPassword: unlockPassword)

        // Immediate post-write read-back verification
        if injectedFault == .corruptReadback {
            throw NFCTransportError.readBackVerificationMismatch
        }
        let readBack = await activeCard.readStoredRecords()
        guard readBack == records else {
            throw NFCTransportError.readBackVerificationMismatch
        }

        // Apply requested hardware lock only after read-back byte equality is verified
        if lockMode != .none {
            try await activeCard.applyRecords(records, lockMode: lockMode, unlockPassword: unlockPassword)
        }

        return NFCWriteVerificationResult(
            chipType: activeCard.chipType,
            writtenBytes: requiredBytes,
            capacityBytes: reportedCapacity,
            readBackVerified: true,
            lockModeApplied: lockMode
        )
    }

    /// Convenience helper encoding a `CashuMoneyOrderEnvelope` into its canonical 2-record NDEF list.
    static func records(for envelope: CashuMoneyOrderEnvelope) -> [NDEFRecordDescriptor] {
        [
            .uri(envelope.universalLinkURL),
            .media(mimeType: envelope.record2MimeType, payload: envelope.record2Data)
        ]
    }

    /// Convenience helper decoding NDEF records back into `NDEFDecodedTagContent`.
    static func decodeTagContent(from records: [NDEFRecordDescriptor]) -> NDEFDecodedTagContent {
        var uris: [String] = []
        var texts: [String] = []
        var mimeType: String?
        var mimePayload: Data?

        for record in records {
            switch record {
            case .uri(let url):
                uris.append(url)
            case .text(let t):
                texts.append(t)
            case .media(let mime, let data):
                mimeType = mime
                mimePayload = data
            }
        }

        let fallbackData = texts.first.map { Data($0.utf8) } ?? Data()
        let moneyOrder = CashuMoneyOrderCodec.decodeNDEFPayload(
            mimeType: mimeType,
            payload: mimePayload ?? fallbackData,
            uriStrings: uris
        )

        return NDEFDecodedTagContent(
            uriStrings: uris,
            mimeType: mimeType,
            mimePayload: mimePayload,
            textStrings: texts,
            moneyOrderPayload: moneyOrder
        )
    }
}
