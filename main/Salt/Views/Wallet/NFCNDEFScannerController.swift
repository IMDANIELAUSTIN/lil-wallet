//
//  NFCNDEFScannerController.swift
//  Salt
//
//  CoreNFC controller supporting:
//  1. Single-string NDEF scanning (`scanTag`) for PayDetentSheet compatibility.
//  2. Multi-record "eCash Money Order" NDEF reading (Record 1 Universal Link + Record 2 CBOR V4/overflow).
//  3. Writing 2-record Money Order payloads onto physical NTAG215 cards (504 bytes) with capacity checks.
//  4. Optional reversible 32-bit NTAG21x PWD/PACK/AUTH0 write protection (keeping reads open for
//     iOS Background Tag Reading while preventing overwrites) or opt-in permanent gift lock.
//

import Foundation
import Observation

#if canImport(CoreNFC) && os(iOS)
@preconcurrency import CoreNFC
#endif

struct NDEFDecodedTagContent: Equatable, Sendable {
    let uriStrings: [String]
    let mimeType: String?
    let mimePayload: Data?
    let textStrings: [String]
    let moneyOrderPayload: CashuMoneyOrderDecodedPayload?

    var primaryDisplayString: String? {
        if let mimePayload, let asString = String(data: mimePayload, encoding: .utf8),
           mimeType?.contains("salt.check") == true || asString.hasPrefix("cashu") || asString.hasPrefix("creq") {
            return asString
        }
        return textStrings.first ?? uriStrings.first
    }
}

enum NTAG215HardwareLockMode: Equatable, Sendable {
    /// Leaves the NTAG215 writable after writing so it can be reused.
    case none
    /// Configures AUTH0=0x04, PROT=0 (reads stay public for iOS Background Tag Reading,
    /// writes require the 4-byte ASCII/UTF-8 password) — completely reversible with password.
    case reversiblePassword(passphrase: String)
    /// Calls CoreNFC `tag.writeLock()` (irreversible hardware OTP lock — best for permanent gifts).
    case permanentHardwareLock

    static func fourBytePassword(from passphrase: String) -> [UInt8] {
        var bytes = Array(passphrase.utf8.prefix(4))
        while bytes.count < 4 {
            bytes.append(0x30) // pad with '0'
        }
        return bytes
    }
}

@MainActor
@Observable
final class NFCNDEFScannerController: NSObject {
    static let shared = NFCNDEFScannerController()

    private(set) var isScanning: Bool = false
    var errorMessage: String?

    var isReadingAvailable: Bool {
        #if canImport(CoreNFC) && os(iOS)
        return NFCNDEFReaderSession.readingAvailable
        #else
        return false
        #endif
    }

    var isAvailableForDisplay: Bool {
        isReadingAvailable
    }

    #if canImport(CoreNFC) && os(iOS)
    private var activeReadCoordinator: NDEFReadCoordinator?
    private var activeWriteCoordinator: UnifiedNTAG21xWriteCoordinator?
    private var activeTagCommandCoordinator: NTAG215LockCoordinator?
    #endif

    override init() {
        super.init()
    }

    // MARK: - Single Payload Read (Compatible with PayDetentSheet)

    func beginScan(
        prompt: String,
        onPayload: @escaping @MainActor (String) -> Void
    ) {
        errorMessage = nil
        scanTag(
            prompt: prompt,
            onPayload: onPayload,
            onError: { [weak self] err in
                self?.errorMessage = err
            }
        )
    }

    func cancel() {
        invalidateActiveSessions()
        isScanning = false
    }

    func scanTag(
        prompt: String = "Hold your iPhone near the eCash Money Order card to read its full payload.",
        onPayload: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) {
        scanMoneyOrderTag(
            prompt: prompt,
            onDecoded: { content in
                if case .inlineV4Token(let token, _) = content.moneyOrderPayload {
                    onPayload(CashuTokenV4Codec.encodeTokenString(token))
                } else if case .encryptedWithSecurityCode(let envelope) = content.moneyOrderPayload {
                    onPayload(SaltExchangeSecurityCodeCodec.encodeTransportString(envelope))
                } else if let str = content.primaryDisplayString, !str.isEmpty {
                    onPayload(str)
                } else {
                    onError("NFC tag contained no readable payment URI, Cashu token, or address.")
                }
            },
            onError: onError
        )
    }

    // MARK: - Multi-Record Money Order Read (Re-Tap & Direct NFC Scan)

    func scanMoneyOrderTag(
        prompt: String = "Hold your iPhone near the eCash Money Order card to read its full payload.",
        onDecoded: @escaping @MainActor (NDEFDecodedTagContent) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) {
        #if canImport(CoreNFC) && os(iOS)
        guard NFCNDEFReaderSession.readingAvailable else {
            onError("NFC tag reading is not supported on this device.")
            return
        }

        invalidateActiveSessions()
        isScanning = true

        let coordinator = NDEFReadCoordinator(
            onDecoded: { [weak self] content in
                Task { @MainActor in
                    self?.isScanning = false
                    self?.activeReadCoordinator = nil
                    onDecoded(content)
                }
            },
            onError: { [weak self] message in
                Task { @MainActor in
                    self?.isScanning = false
                    self?.activeReadCoordinator = nil
                    onError(message)
                }
            },
            onCancel: { [weak self] in
                Task { @MainActor in
                    self?.isScanning = false
                    self?.activeReadCoordinator = nil
                }
            }
        )
        activeReadCoordinator = coordinator

        let session = NFCNDEFReaderSession(
            delegate: coordinator,
            queue: nil,
            invalidateAfterFirstRead: true
        )
        session.alertMessage = prompt
        coordinator.session = session
        session.begin()
        #else
        onError("CoreNFC is unavailable on this platform.")
        #endif
    }

    // MARK: - Write Single-Record Multi-Address Tap-to-Pay Card to Physical NTAG215

    func writeMultiAddressPayCardToNTAG215(
        universalLinkURL: String,
        hardwareLock: NTAG215HardwareLockMode,
        writePasswordToUnlockFirst: String? = nil,
        onSuccess: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void,
        onCancel: (@MainActor () -> Void)? = nil
    ) {
        #if canImport(CoreNFC) && os(iOS)
        guard NFCTagReaderSession.readingAvailable else {
            onError("NFC writing is not supported on this device.")
            return
        }
        guard let url = URL(string: universalLinkURL),
              let record1 = NFCNDEFPayload.wellKnownTypeURIPayload(url: url) else {
            onError("Failed to construct Universal Link NDEF record.")
            return
        }

        let message = NFCNDEFMessage(records: [record1])
        writeNDEFMessageToNTAG215(
            message: message,
            hardwareLock: hardwareLock,
            writePasswordToUnlockFirst: writePasswordToUnlockFirst,
            prompt: "Hold your blank NTAG215 card against your iPhone to write this Salt Pay Card.",
            successNoun: "Salt Pay Card",
            onSuccess: onSuccess,
            onError: onError,
            onCancel: onCancel
        )
        #else
        onError("CoreNFC is unavailable on this platform.")
        #endif
    }

    // MARK: - Write 2-Record Money Order to Physical NTAG215 Card

    func writeMoneyOrderToNTAG215(
        envelope: CashuMoneyOrderEnvelope,
        hardwareLock: NTAG215HardwareLockMode,
        writePasswordToUnlockFirst: String? = nil,
        onSuccess: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void,
        onCancel: (@MainActor () -> Void)? = nil
    ) {
        #if canImport(CoreNFC) && os(iOS)
        guard NFCTagReaderSession.readingAvailable else {
            onError("NFC writing is not supported on this device.")
            return
        }

        guard let url = URL(string: envelope.universalLinkURL),
              let record1 = NFCNDEFPayload.wellKnownTypeURIPayload(url: url) else {
            onError("Failed to construct Record 1 Universal Link payload.")
            return
        }

        let record2 = NFCNDEFPayload(
            format: .media,
            type: Data(envelope.record2MimeType.utf8),
            identifier: Data(),
            payload: envelope.record2Data
        )
        let message = NFCNDEFMessage(records: [record1, record2])
        writeNDEFMessageToNTAG215(
            message: message,
            hardwareLock: hardwareLock,
            writePasswordToUnlockFirst: writePasswordToUnlockFirst,
            prompt: "Hold your NTAG215 card against your iPhone to write this eCash Money Order.",
            successNoun: "eCash Check",
            onSuccess: onSuccess,
            onError: onError,
            onCancel: onCancel
        )
        #else
        onError("CoreNFC is unavailable on this platform.")
        #endif
    }

    #if canImport(CoreNFC) && os(iOS)
    private func writeNDEFMessageToNTAG215(
        message: NFCNDEFMessage,
        hardwareLock: NTAG215HardwareLockMode,
        writePasswordToUnlockFirst: String?,
        prompt: String,
        successNoun: String,
        onSuccess: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void,
        onCancel: (@MainActor () -> Void)? = nil
    ) {
        guard NFCTagReaderSession.readingAvailable else {
            onError("NFC tag writing requires NFCTagReaderSession support on an iPhone.")
            return
        }

        invalidateActiveSessions()
        isScanning = true

        // Single-session CoreNFC write + read-back verification + optional NTAG21x PWD/OTP lock.
        let coordinator = UnifiedNTAG21xWriteCoordinator(
            message: message,
            hardwareLock: hardwareLock,
            unlockPasswordBeforeWrite: writePasswordToUnlockFirst,
            successNoun: successNoun,
            onSuccess: { [weak self] capacity, lockSummary in
                Task { @MainActor in
                    self?.isScanning = false
                    self?.activeWriteCoordinator = nil
                    onSuccess("Wrote & verified \(successNoun) (\(capacity)B tag)\(lockSummary).")
                }
            },
            onError: { [weak self] err in
                Task { @MainActor in
                    self?.isScanning = false
                    self?.activeWriteCoordinator = nil
                    onError(err)
                }
            },
            onCancel: { [weak self] in
                Task { @MainActor in
                    self?.isScanning = false
                    self?.activeWriteCoordinator = nil
                    onCancel?()
                }
            }
        )
        activeWriteCoordinator = coordinator
        if let session = NFCTagReaderSession(pollingOption: [.iso14443, .iso15693], delegate: coordinator, queue: nil) {
            session.alertMessage = prompt
            coordinator.session = session
            session.begin()
        } else {
            isScanning = false
            activeWriteCoordinator = nil
            onError("Could not start NFCTagReaderSession. Ensure Near Field Communication Tag Reading (`TAG`) entitlement is enabled.")
        }
    }
    #endif

    func removeReversibleNTAG215Password(
        currentPassword: String,
        onSuccess: @escaping @MainActor () -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) {
        #if canImport(CoreNFC) && os(iOS)
        guard NFCTagReaderSession.readingAvailable else {
            onError("NFCTagReaderSession is unavailable on this device.")
            return
        }
        invalidateActiveSessions()
        isScanning = true

        let pwdBytes = NTAG215HardwareLockMode.fourBytePassword(from: currentPassword)
        let coordinator = NTAG215LockCoordinator(
            mode: .unlockAndClearAuth0(password: pwdBytes),
            onSuccess: { [weak self] in
                Task { @MainActor in
                    self?.isScanning = false
                    self?.activeTagCommandCoordinator = nil
                    onSuccess()
                }
            },
            onError: { [weak self] err in
                Task { @MainActor in
                    self?.isScanning = false
                    self?.activeTagCommandCoordinator = nil
                    onError(err)
                }
            }
        )
        activeTagCommandCoordinator = coordinator
        if let session = NFCTagReaderSession(pollingOption: .iso14443, delegate: coordinator, queue: nil) {
            session.alertMessage = "Hold the password-protected NTAG215 card near your iPhone to unlock rewriting."
            coordinator.session = session
            session.begin()
        } else {
            isScanning = false
            onError("Could not start NFCTagReaderSession. Ensure Near Field Communication Tag Reading (`TAG`) entitlement is enabled.")
        }
        #else
        onError("CoreNFC is unavailable on this platform.")
        #endif
    }

    private func invalidateActiveSessions() {
        #if canImport(CoreNFC) && os(iOS)
        activeReadCoordinator?.session?.invalidate()
        activeWriteCoordinator?.session?.invalidate()
        activeTagCommandCoordinator?.session?.invalidate()
        activeReadCoordinator = nil
        activeWriteCoordinator = nil
        activeTagCommandCoordinator = nil
        #endif
    }
}

#if canImport(CoreNFC) && os(iOS)

private struct UncheckedNFCBox<Value>: @unchecked Sendable {
    let value: Value
}

// MARK: - Dedicated NDEF Read Coordinator (Uses didDetectNDEFs without didDetect tags conflict)

private final class NDEFReadCoordinator: NSObject, NFCNDEFReaderSessionDelegate, @unchecked Sendable {
    weak var session: NFCNDEFReaderSession?
    private let onDecoded: @Sendable (NDEFDecodedTagContent) -> Void
    private let onError: @Sendable (String) -> Void
    private let onCancel: @Sendable () -> Void

    init(
        onDecoded: @escaping @Sendable (NDEFDecodedTagContent) -> Void,
        onError: @escaping @Sendable (String) -> Void,
        onCancel: @escaping @Sendable () -> Void
    ) {
        self.onDecoded = onDecoded
        self.onError = onError
        self.onCancel = onCancel
    }

    func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        if let nfcError = error as? NFCReaderError,
           nfcError.code == .readerSessionInvalidationErrorUserCanceled
            || nfcError.code == .readerSessionInvalidationErrorFirstNDEFTagRead {
            onCancel()
            return
        }
        onError(error.localizedDescription)
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {
        let records = messages.flatMap(\.records)
        var uriStrings: [String] = []
        var textStrings: [String] = []
        var bestMimeType: String?
        var bestMimePayload: Data?

        for record in records {
            if let uri = record.wellKnownTypeURIPayload()?.absoluteString {
                uriStrings.append(uri)
                continue
            }
            let (text, _) = record.wellKnownTypeTextPayload()
            if let text, !text.isEmpty {
                textStrings.append(text)
                continue
            }
            if record.typeNameFormat == .media,
               let mime = String(data: record.type, encoding: .utf8) {
                bestMimeType = mime
                bestMimePayload = record.payload
                continue
            }
            if !record.payload.isEmpty, bestMimePayload == nil {
                bestMimeType = String(data: record.type, encoding: .utf8)
                bestMimePayload = record.payload
            }
        }

        let fallbackData = textStrings.first.map { Data($0.utf8) } ?? Data()
        let moneyOrder = CashuMoneyOrderCodec.decodeNDEFPayload(
            mimeType: bestMimeType,
            payload: bestMimePayload ?? fallbackData,
            uriStrings: uriStrings
        )

        let result = NDEFDecodedTagContent(
            uriStrings: uriStrings,
            mimeType: bestMimeType,
            mimePayload: bestMimePayload,
            textStrings: textStrings,
            moneyOrderPayload: moneyOrder
        )

        session.alertMessage = "Money Order read successfully."
        session.invalidate()
        onDecoded(result)
    }
}

// MARK: - Single-Session Unified NTAG21x Write + Verify + Hardware Lock Coordinator

private final class UnifiedNTAG21xWriteCoordinator: NSObject, NFCTagReaderSessionDelegate, @unchecked Sendable {
    weak var session: NFCTagReaderSession?
    private let message: NFCNDEFMessage
    private let hardwareLock: NTAG215HardwareLockMode
    private let unlockPasswordBeforeWrite: String?
    private let successNoun: String
    private let onSuccess: @Sendable (Int, String) -> Void
    private let onError: @Sendable (String) -> Void
    private let onCancel: @Sendable () -> Void

    private let completionLock = NSLock()
    private var hasCompleted = false

    init(
        message: NFCNDEFMessage,
        hardwareLock: NTAG215HardwareLockMode,
        unlockPasswordBeforeWrite: String?,
        successNoun: String,
        onSuccess: @escaping @Sendable (Int, String) -> Void,
        onError: @escaping @Sendable (String) -> Void,
        onCancel: @escaping @Sendable () -> Void
    ) {
        self.message = message
        self.hardwareLock = hardwareLock
        self.unlockPasswordBeforeWrite = unlockPasswordBeforeWrite
        self.successNoun = successNoun
        self.onSuccess = onSuccess
        self.onError = onError
        self.onCancel = onCancel
    }

    private func claimCompletion() -> Bool {
        completionLock.lock()
        defer { completionLock.unlock() }
        guard !hasCompleted else { return false }
        hasCompleted = true
        return true
    }

    private func finishSuccess(session: NFCTagReaderSession, alert: String, capacity: Int, lockSummary: String) {
        guard claimCompletion() else { return }
        session.alertMessage = alert
        session.invalidate()
        onSuccess(capacity, lockSummary)
    }

    private func finishError(session: NFCTagReaderSession, message: String) {
        guard claimCompletion() else { return }
        session.invalidate(errorMessage: message)
        onError(message)
    }

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        guard claimCompletion() else { return }
        if let nfcError = error as? NFCReaderError,
           nfcError.code == .readerSessionInvalidationErrorUserCanceled {
            onCancel()
            return
        }
        onError(error.localizedDescription)
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let first = tags.first else {
            finishError(session: session, message: "No NFC card detected.")
            return
        }
        if tags.count > 1 {
            session.alertMessage = "More than one NFC card detected. Hold only one NTAG215 card."
            session.restartPolling()
            return
        }

        let sessionBox = UncheckedNFCBox(value: session)
        let tagBox = UncheckedNFCBox(value: first)

        session.connect(to: first) { [weak self] connectError in
            guard let self else { return }
            let session = sessionBox.value
            let tag = tagBox.value
            if let connectError {
                self.finishError(session: session, message: connectError.localizedDescription)
                return
            }

            switch tag {
            case .miFare(let mifare):
                self.writeAndLockMiFareTag(mifare, session: session)
            case .iso7816(let isoTag):
                if case .reversiblePassword = self.hardwareLock {
                    self.finishError(session: session, message: "Reversible NTAG21x write password requires an NTAG213/215/216 card.")
                    return
                }
                self.writeAndVerifyGenericNDEFTag(isoTag, session: session, mifareTagForLock: nil)
            case .iso15693(let iso15Tag):
                if case .reversiblePassword = self.hardwareLock {
                    self.finishError(session: session, message: "Reversible NTAG21x write password requires an NTAG213/215/216 card.")
                    return
                }
                self.writeAndVerifyGenericNDEFTag(iso15Tag, session: session, mifareTagForLock: nil)
            case .feliCa:
                self.finishError(session: session, message: "FeliCa cards are not supported for NTAG215 NDEF writing.")
            @unknown default:
                self.finishError(session: session, message: "Unsupported NFC tag technology.")
            }
        }
    }

    private func writeAndLockMiFareTag(_ mifare: NFCMiFareTag, session: NFCTagReaderSession) {
        let sessionBox = UncheckedNFCBox(value: session)
        let mifareBox = UncheckedNFCBox(value: mifare)

        if let prevPass = unlockPasswordBeforeWrite, !prevPass.isEmpty {
            let pwdBytes = NTAG215HardwareLockMode.fourBytePassword(from: prevPass)
            mifare.sendMiFareCommand(commandPacket: Data([0x1B] + pwdBytes)) { [weak self] _, authErr in
                guard let self else { return }
                let session = sessionBox.value
                let mifare = mifareBox.value
                if let authErr {
                    self.finishError(session: session, message: "Existing NTAG write password failed: \(authErr.localizedDescription)")
                    return
                }
                self.writeAndVerifyGenericNDEFTag(mifare, session: session, mifareTagForLock: mifare)
            }
        } else {
            writeAndVerifyGenericNDEFTag(mifare, session: session, mifareTagForLock: mifare)
        }
    }

    private func writeAndVerifyGenericNDEFTag(
        _ ndefTag: NFCNDEFTag,
        session: NFCTagReaderSession,
        mifareTagForLock: NFCMiFareTag?
    ) {
        let sessionBox = UncheckedNFCBox(value: session)
        let ndefBox = UncheckedNFCBox(value: ndefTag)
        let mifareBox = UncheckedNFCBox(value: mifareTagForLock)

        ndefTag.queryNDEFStatus { [weak self] status, capacity, statusError in
            guard let self else { return }
            let session = sessionBox.value
            let ndefTag = ndefBox.value

            if let statusError {
                self.finishError(session: session, message: statusError.localizedDescription)
                return
            }

            switch status {
            case .notSupported:
                self.finishError(session: session, message: "Tag does not support NDEF. Format the blank NTAG215 card first or try another tag.")
                return
            case .readOnly:
                self.finishError(session: session, message: "This NFC card is permanently read-only and cannot be rewritten.")
                return
            case .readWrite:
                let msgSize = self.message.length
                guard msgSize <= capacity else {
                    self.finishError(session: session, message: "Payload (\(msgSize)B) exceeds card capacity (\(capacity)B).")
                    return
                }

                session.alertMessage = "Writing \(self.successNoun) (\(msgSize)B)…"
                ndefTag.writeNDEF(self.message) { writeError in
                    let session = sessionBox.value
                    let ndefTag = ndefBox.value
                    if let writeError {
                        self.finishError(session: session, message: writeError.localizedDescription)
                        return
                    }

                    // Mandatory post-write byte-for-byte read-back verification before locking or succeeding.
                    ndefTag.readNDEF { readBackMessage, readBackError in
                        let session = sessionBox.value
                        let ndefTag = ndefBox.value
                        let mifare = mifareBox.value
                        if let readBackError {
                            self.finishError(session: session, message: "Post-write read-back failed: \(readBackError.localizedDescription)")
                            return
                        }

                        guard let readBackMessage,
                              Self.messagesMatchByteForByte(expected: self.message, actual: readBackMessage) else {
                            self.finishError(session: session, message: NFCTransportError.readBackVerificationMismatch.localizedDescription)
                            return
                        }

                        switch self.hardwareLock {
                        case .none:
                            self.finishSuccess(
                                session: session,
                                alert: "\(self.successNoun) written & verified (\(msgSize)B / \(capacity)B).",
                                capacity: capacity,
                                lockSummary: " (Rewritable)"
                            )

                        case .permanentHardwareLock:
                            ndefTag.writeLock { lockError in
                                let session = sessionBox.value
                                if let lockError {
                                    self.finishError(session: session, message: lockError.localizedDescription)
                                } else {
                                    self.finishSuccess(
                                        session: session,
                                        alert: "\(self.successNoun) written, verified & permanently locked.",
                                        capacity: capacity,
                                        lockSummary: " (Permanently Read-Only)"
                                    )
                                }
                            }

                        case .reversiblePassword(let pin):
                            guard let mifare else {
                                self.finishError(session: session, message: "Reversible NTAG21x write password requires a MIFARE Ultralight / NTAG215 chip.")
                                return
                            }
                            session.alertMessage = "Applying reversible write password…"
                            self.applyReversiblePasswordInSameSession(
                                mifare: mifare,
                                passphrase: pin,
                                capacity: capacity,
                                session: session
                            )
                        }
                    }
                }
            @unknown default:
                self.finishError(session: session, message: "Unknown tag NDEF state.")
            }
        }
    }

    private func applyReversiblePasswordInSameSession(
        mifare: NFCMiFareTag,
        passphrase: String,
        capacity: Int,
        session: NFCTagReaderSession
    ) {
        let sessionBox = UncheckedNFCBox(value: session)
        let mifareBox = UncheckedNFCBox(value: mifare)
        let newPwd = NTAG215HardwareLockMode.fourBytePassword(from: passphrase)

        // GET_VERSION (0x60) identifies exact NTAG213/215/216 configuration page addresses.
        mifare.sendMiFareCommand(commandPacket: Data([0x60])) { [weak self] versionData, vErr in
            guard let self else { return }
            let session = sessionBox.value
            let mifare = mifareBox.value
            guard vErr == nil, versionData.count >= 7 else {
                self.finishError(session: session, message: "NDEF written, but failed querying NTAG21x version (`GET_VERSION`).")
                return
            }

            let cfg0Page: UInt8
            switch versionData[6] {
            case 0x0F: cfg0Page = 0x29 // NTAG213
            case 0x11: cfg0Page = 0x83 // NTAG215
            case 0x13: cfg0Page = 0xE3 // NTAG216
            default:
                self.finishError(session: session, message: "Unsupported NTAG variant (size byte 0x\(String(format: "%02x", versionData[6]))).")
                return
            }

            let cfg1Page = cfg0Page &+ 1
            let pwdPage = cfg0Page &+ 2
            let packPage = cfg0Page &+ 3

            mifare.sendMiFareCommand(commandPacket: Data([0x30, cfg0Page])) { cfgData, readErr in
                let session = sessionBox.value
                let mifare = mifareBox.value
                guard readErr == nil, cfgData.count >= 8 else {
                    self.finishError(session: session, message: "NDEF written, but failed reading NTAG configuration pages.")
                    return
                }

                var cfg0Bytes = Array(cfgData[0..<4])
                var cfg1Bytes = Array(cfgData[4..<8])
                cfg0Bytes[3] = 0x04 // AUTH0 = Page 4 (protects all user NDEF memory from unauthorized writes)
                cfg1Bytes[0] &= 0x7F // PROT = 0 (reads remain open for iOS Background Tag Reading!)

                let cmds: [Data] = [
                    Data([0xA2, pwdPage] + newPwd),
                    Data([0xA2, packPage, 0x53, 0x4C, 0x00, 0x00]), // PACK 'SL'
                    Data([0xA2, cfg1Page] + cfg1Bytes),
                    Data([0xA2, cfg0Page] + cfg0Bytes)
                ]
                self.sendCommandsSequentially(cmds, to: mifare, capacity: capacity, session: session)
            }
        }
    }

    private func sendCommandsSequentially(
        _ commands: [Data],
        to tag: NFCMiFareTag,
        capacity: Int,
        session: NFCTagReaderSession
    ) {
        guard let first = commands.first else {
            finishSuccess(
                session: session,
                alert: "\(successNoun) written, verified & password-protected.",
                capacity: capacity,
                lockSummary: " with reversible 4-byte write password"
            )
            return
        }
        let sessionBox = UncheckedNFCBox(value: session)
        let tagBox = UncheckedNFCBox(value: tag)
        tag.sendMiFareCommand(commandPacket: first) { [weak self] _, err in
            guard let self else { return }
            let session = sessionBox.value
            let tag = tagBox.value
            if let err {
                self.finishError(session: session, message: "NDEF written, but password write failed: \(err.localizedDescription)")
                return
            }
            self.sendCommandsSequentially(Array(commands.dropFirst()), to: tag, capacity: capacity, session: session)
        }
    }

    private static func messagesMatchByteForByte(
        expected: NFCNDEFMessage,
        actual: NFCNDEFMessage
    ) -> Bool {
        guard expected.records.count == actual.records.count else { return false }
        for (lhs, rhs) in zip(expected.records, actual.records) {
            if lhs.typeNameFormat != rhs.typeNameFormat ||
                lhs.type != rhs.type ||
                lhs.payload != rhs.payload {
                return false
            }
        }
        return true
    }
}

// MARK: - NTAG21x Reversible Write-Password Lock / Unlock Coordinator

private final class NTAG215LockCoordinator: NSObject, NFCTagReaderSessionDelegate, @unchecked Sendable {
    enum Mode {
        case setWriteProtection(newPassword: [UInt8], currentPassword: [UInt8]?)
        case unlockAndClearAuth0(password: [UInt8])
    }

    weak var session: NFCTagReaderSession?
    private let mode: Mode
    private let onSuccess: @Sendable () -> Void
    private let onError: @Sendable (String) -> Void

    init(
        mode: Mode,
        onSuccess: @escaping @Sendable () -> Void,
        onError: @escaping @Sendable (String) -> Void
    ) {
        self.mode = mode
        self.onSuccess = onSuccess
        self.onError = onError
    }

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        if let nfcError = error as? NFCReaderError,
           nfcError.code == .readerSessionInvalidationErrorUserCanceled {
            return
        }
        onError(error.localizedDescription)
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let first = tags.first, case let .miFare(mifare) = first else {
            session.invalidate(errorMessage: "Hold an NTAG213/NTAG215/NTAG216 (MIFARE Ultralight) card.")
            onError("Tag is not a MIFARE Ultralight / NTAG21x card.")
            return
        }

        let sessionBox = UncheckedNFCBox(value: session)
        let mifareBox = UncheckedNFCBox(value: mifare)

        session.connect(to: first) { [weak self] error in
            guard let self else { return }
            let session = sessionBox.value
            let mifare = mifareBox.value
            if let error {
                session.invalidate(errorMessage: error.localizedDescription)
                self.onError(error.localizedDescription)
                return
            }

            // Identify exact NTAG21x config pages via GET_VERSION (0x60)
            mifare.sendMiFareCommand(commandPacket: Data([0x60])) { versionData, vErr in
                let session = sessionBox.value
                let mifare = mifareBox.value
                guard vErr == nil, versionData.count >= 7 else {
                    session.invalidate(errorMessage: "Unable to query NTAG21x version.")
                    self.onError("Unable to query NTAG21x version (`GET_VERSION`).")
                    return
                }

                // Storage size byte at index 6: 0x0F=NTAG213, 0x11=NTAG215, 0x13=NTAG216
                let cfg0Page: UInt8
                switch versionData[6] {
                case 0x0F: cfg0Page = 0x29
                case 0x11: cfg0Page = 0x83
                case 0x13: cfg0Page = 0xE3
                default:
                    session.invalidate(errorMessage: "Unsupported NTAG variant (size byte 0x\(String(format: "%02x", versionData[6]))).")
                    self.onError("Unsupported NTAG chip variant for hardware password protection.")
                    return
                }

                let cfg1Page = cfg0Page &+ 1
                let pwdPage = cfg0Page &+ 2
                let packPage = cfg0Page &+ 3

                let currentPwd: [UInt8]?
                switch self.mode {
                case .setWriteProtection(_, let prev):
                    currentPwd = prev
                case .unlockAndClearAuth0(let pwd):
                    currentPwd = pwd
                }

                let proceedAfterOptionalAuth: @Sendable () -> Void = {
                    _ = sessionBox.value
                    let mifare = mifareBox.value
                    // Read 16 bytes starting at cfg0Page to preserve existing mirror & config bits
                    mifare.sendMiFareCommand(commandPacket: Data([0x30, cfg0Page])) { cfgData, readErr in
                        let session = sessionBox.value
                        let mifare = mifareBox.value
                        guard readErr == nil, cfgData.count >= 8 else {
                            session.invalidate(errorMessage: "Failed reading NTAG configuration pages.")
                            self.onError("Failed reading NTAG configuration pages.")
                            return
                        }

                        var cfg0Bytes = Array(cfgData[0..<4])
                        var cfg1Bytes = Array(cfgData[4..<8])

                        switch self.mode {
                        case .setWriteProtection(let newPwd, _):
                            cfg0Bytes[3] = 0x04 // AUTH0 = Page 4 (all user memory)
                            cfg1Bytes[0] &= 0x7F // PROT = 0 (writes require PWD; reads open for Universal Link!)

                            let cmds: [Data] = [
                                Data([0xA2, pwdPage] + newPwd),
                                Data([0xA2, packPage, 0x53, 0x4C, 0x00, 0x00]), // PACK 'SL'
                                Data([0xA2, cfg1Page] + cfg1Bytes),
                                Data([0xA2, cfg0Page] + cfg0Bytes)
                            ]
                            self.sendCommandsSequentially(cmds, to: mifare, session: session, successMessage: "Reversible NTAG215 password enabled.")

                        case .unlockAndClearAuth0:
                            cfg0Bytes[3] = 0xFF // AUTH0 = 0xFF disables auth requirement
                            let cmd = Data([0xA2, cfg0Page] + cfg0Bytes)
                            self.sendCommandsSequentially([cmd], to: mifare, session: session, successMessage: "NTAG215 write protection unlocked.")
                        }
                    }
                }

                if let currentPwd {
                    mifare.sendMiFareCommand(commandPacket: Data([0x1B] + currentPwd)) { _, authErr in
                        let session = sessionBox.value
                        if let authErr {
                            session.invalidate(errorMessage: "Incorrect NTAG password.")
                            self.onError("Password authentication failed: \(authErr.localizedDescription)")
                            return
                        }
                        proceedAfterOptionalAuth()
                    }
                } else {
                    proceedAfterOptionalAuth()
                }
            }
        }
    }

    private func sendCommandsSequentially(
        _ commands: [Data],
        to tag: NFCMiFareTag,
        session: NFCTagReaderSession,
        successMessage: String
    ) {
        guard let first = commands.first else {
            session.alertMessage = successMessage
            session.invalidate()
            onSuccess()
            return
        }
        let sessionBox = UncheckedNFCBox(value: session)
        let tagBox = UncheckedNFCBox(value: tag)
        tag.sendMiFareCommand(commandPacket: first) { _, err in
            let session = sessionBox.value
            let tag = tagBox.value
            if let err {
                session.invalidate(errorMessage: err.localizedDescription)
                self.onError(err.localizedDescription)
                return
            }
            self.sendCommandsSequentially(Array(commands.dropFirst()), to: tag, session: session, successMessage: successMessage)
        }
    }
}
#endif

// MARK: - CoreNFC Adapter Conforming to Hardware-Agnostic `NFCNDEFTransport`

/// Production CoreNFC implementation of `NFCNDEFTransport` delegating to
/// `NFCNDEFScannerController.shared` (including mandatory post-write `tag.readNDEF`
/// byte-for-byte verification).
final class CoreNFCTransport: NFCNDEFTransport, @unchecked Sendable {
    let transportName = "Apple CoreNFC"

    var isAvailable: Bool {
        get async {
            await MainActor.run { NFCNDEFScannerController.shared.isReadingAvailable }
        }
    }

    func queryTagStatus() async throws -> NFCTagStatus {
        guard await isAvailable else { throw NFCTransportError.unavailable }
        return .readWrite(capacityBytes: NFCTagChipType.ntag215.userMemoryBytes)
    }

    func readRecords() async throws -> [NDEFRecordDescriptor] {
        guard await isAvailable else { throw NFCTransportError.unavailable }
        return try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                NFCNDEFScannerController.shared.scanMoneyOrderTag(
                    onDecoded: { content in
                        var records: [NDEFRecordDescriptor] = []
                        for uri in content.uriStrings {
                            records.append(.uri(uri))
                        }
                        if let mime = content.mimeType, let payload = content.mimePayload {
                            records.append(.media(mimeType: mime, payload: payload))
                        }
                        for text in content.textStrings {
                            records.append(.text(text))
                        }
                        continuation.resume(returning: records)
                    },
                    onError: { err in
                        continuation.resume(throwing: NFCTransportError.invalidEnvelopePayload)
                        _ = err
                    }
                )
            }
        }
    }

    func writeAndVerifyRecords(
        _ records: [NDEFRecordDescriptor],
        lockMode: NTAG215HardwareLockMode,
        unlockPassword: String?
    ) async throws -> NFCWriteVerificationResult {
        guard await isAvailable else { throw NFCTransportError.unavailable }
        guard case .uri(let universalLink)? = records.first(where: { if case .uri = $0 { return true }; return false }),
              case .media(let mimeType, let payload)? = records.first(where: { if case .media = $0 { return true }; return false }) else {
            throw NFCTransportError.invalidEnvelopePayload
        }

        let totalBytes = NDEFRecordDescriptor.totalEncodedMessageBytes(for: records)
        let envelope = CashuMoneyOrderEnvelope(
            checkId: UUID(),
            universalLinkURL: universalLink,
            record2MimeType: mimeType,
            record2Data: payload,
            lockMetadata: nil,
            strategy: totalBytes <= NFCTagChipType.ntag215.safeNDEFPayloadCeilingBytes
                ? .inlineNTAG215(estimatedBytes: totalBytes, freeBytes: max(0, 504 - totalBytes))
                : .encryptedRelayOverflow(estimatedInlineBytes: totalBytes, pointerRecordBytes: 56),
            isTestnetSandboxDemo: false
        )

        return try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                NFCNDEFScannerController.shared.writeMoneyOrderToNTAG215(
                    envelope: envelope,
                    hardwareLock: lockMode,
                    writePasswordToUnlockFirst: unlockPassword,
                    onSuccess: { _ in
                        continuation.resume(returning: NFCWriteVerificationResult(
                            chipType: .ntag215,
                            writtenBytes: totalBytes,
                            capacityBytes: NFCTagChipType.ntag215.userMemoryBytes,
                            readBackVerified: true,
                            lockModeApplied: lockMode
                        ))
                    },
                    onError: { err in
                        if err.localizedCaseInsensitiveContains("read-back") {
                            continuation.resume(throwing: NFCTransportError.readBackVerificationMismatch)
                        } else if err.localizedCaseInsensitiveContains("capacity") {
                            continuation.resume(throwing: NFCTransportError.insufficientCapacity(requiredBytes: totalBytes, capacityBytes: 504))
                        } else if err.localizedCaseInsensitiveContains("read-only") {
                            continuation.resume(throwing: NFCTransportError.readOnlyTag)
                        } else {
                            continuation.resume(throwing: NFCTransportError.writeInterruptedMidTransfer)
                        }
                    }
                )
            }
        }
    }
}
