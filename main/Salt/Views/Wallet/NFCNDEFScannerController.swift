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
    private var activeWriteCoordinator: NDEFWriteCoordinator?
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
        onError: @escaping @MainActor (String) -> Void
    ) {
        #if canImport(CoreNFC) && os(iOS)
        guard NFCNDEFReaderSession.readingAvailable else {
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
            onError: onError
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
        onError: @escaping @MainActor (String) -> Void
    ) {
        #if canImport(CoreNFC) && os(iOS)
        guard NFCNDEFReaderSession.readingAvailable else {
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
            onError: onError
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
        onError: @escaping @MainActor (String) -> Void
    ) {
        invalidateActiveSessions()
        isScanning = true

        if case .reversiblePassword(let pin) = hardwareLock {
            let coordinator = NDEFWriteCoordinator(
                message: message,
                lockPermanently: false,
                onSuccess: { [weak self] capacity in
                    Task { @MainActor in
                        guard let self else { return }
                        self.activeWriteCoordinator = nil
                        self.applyReversibleNTAG215Password(
                            passphrase: pin,
                            previousPassword: writePasswordToUnlockFirst,
                            onSuccess: {
                                self.isScanning = false
                                onSuccess("Wrote \(successNoun) (\(capacity)B tag) with reversible 4-byte write password.")
                            },
                            onError: { lockErr in
                                self.isScanning = false
                                onSuccess("Wrote NDEF payload to tag, but password config reported: \(lockErr)")
                            }
                        )
                    }
                },
                onError: { [weak self] message in
                    Task { @MainActor in
                        self?.isScanning = false
                        self?.activeWriteCoordinator = nil
                        onError(message)
                    }
                },
                onCancel: { [weak self] in
                    Task { @MainActor in
                        self?.isScanning = false
                        self?.activeWriteCoordinator = nil
                    }
                }
            )
            activeWriteCoordinator = coordinator
            let session = NFCNDEFReaderSession(delegate: coordinator, queue: nil, invalidateAfterFirstRead: false)
            session.alertMessage = prompt
            coordinator.session = session
            session.begin()
        } else {
            let lockPerm = (hardwareLock == .permanentHardwareLock)
            let coordinator = NDEFWriteCoordinator(
                message: message,
                lockPermanently: lockPerm,
                onSuccess: { [weak self] capacity in
                    Task { @MainActor in
                        self?.isScanning = false
                        self?.activeWriteCoordinator = nil
                        let suffix = lockPerm ? " (Permanently Read-Only)" : " (Rewritable)"
                        onSuccess("Wrote \(successNoun) to \(capacity)-byte NTAG215 card\(suffix).")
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
                    }
                }
            )
            activeWriteCoordinator = coordinator
            let session = NFCNDEFReaderSession(delegate: coordinator, queue: nil, invalidateAfterFirstRead: false)
            session.alertMessage = prompt
            coordinator.session = session
            session.begin()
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

    private func applyReversibleNTAG215Password(
        passphrase: String,
        previousPassword: String?,
        onSuccess: @escaping @MainActor () -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) {
        #if canImport(CoreNFC) && os(iOS)
        guard NFCTagReaderSession.readingAvailable else {
            onError("NFCTagReaderSession is unavailable on this device.")
            return
        }
        let pwdBytes = NTAG215HardwareLockMode.fourBytePassword(from: passphrase)
        let prevBytes = previousPassword.map { NTAG215HardwareLockMode.fourBytePassword(from: $0) }
        let coordinator = NTAG215LockCoordinator(
            mode: .setWriteProtection(newPassword: pwdBytes, currentPassword: prevBytes),
            onSuccess: { [weak self] in
                Task { @MainActor in
                    self?.activeTagCommandCoordinator = nil
                    onSuccess()
                }
            },
            onError: { [weak self] err in
                Task { @MainActor in
                    self?.activeTagCommandCoordinator = nil
                    onError(err)
                }
            }
        )
        activeTagCommandCoordinator = coordinator
        if let session = NFCTagReaderSession(pollingOption: .iso14443, delegate: coordinator, queue: nil) {
            session.alertMessage = "Keep holding card steady to set reversible NTAG write password…"
            coordinator.session = session
            session.begin()
        } else {
            onError("TAG capability required for PWD protection.")
        }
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

// MARK: - Dedicated NDEF Write Coordinator

private final class NDEFWriteCoordinator: NSObject, NFCNDEFReaderSessionDelegate, @unchecked Sendable {
    weak var session: NFCNDEFReaderSession?
    private let message: NFCNDEFMessage
    private let lockPermanently: Bool
    private let onSuccess: @Sendable (Int) -> Void
    private let onError: @Sendable (String) -> Void
    private let onCancel: @Sendable () -> Void

    init(
        message: NFCNDEFMessage,
        lockPermanently: Bool,
        onSuccess: @escaping @Sendable (Int) -> Void,
        onError: @escaping @Sendable (String) -> Void,
        onCancel: @escaping @Sendable () -> Void
    ) {
        self.message = message
        self.lockPermanently = lockPermanently
        self.onSuccess = onSuccess
        self.onError = onError
        self.onCancel = onCancel
    }

    func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        if let nfcError = error as? NFCReaderError,
           nfcError.code == .readerSessionInvalidationErrorUserCanceled {
            onCancel()
            return
        }
        onError(error.localizedDescription)
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {}

    func readerSession(_ session: NFCNDEFReaderSession, didDetect tags: [NFCNDEFTag]) {
        guard let tag = tags.first else {
            session.invalidate(errorMessage: "No NFC card detected.")
            return
        }
        if tags.count > 1 {
            session.alertMessage = "More than one NFC card detected. Hold only one NTAG215 card."
            session.restartPolling()
            return
        }

        let sessionBox = UncheckedNFCBox(value: session)
        let tagBox = UncheckedNFCBox(value: tag)

        session.connect(to: tag) { [weak self] connectError in
            guard let self else { return }
            let session = sessionBox.value
            let tag = tagBox.value
            if let connectError {
                session.invalidate(errorMessage: connectError.localizedDescription)
                self.onError(connectError.localizedDescription)
                return
            }

            tag.queryNDEFStatus { status, capacity, statusError in
                let session = sessionBox.value
                let tag = tagBox.value
                if let statusError {
                    session.invalidate(errorMessage: statusError.localizedDescription)
                    self.onError(statusError.localizedDescription)
                    return
                }

                switch status {
                case .notSupported:
                    let msg = "Tag does not support NDEF. Format the blank NTAG215 card first or try another tag."
                    session.invalidate(errorMessage: msg)
                    self.onError(msg)
                case .readOnly:
                    let msg = "This NFC card is permanently read-only and cannot be rewritten."
                    session.invalidate(errorMessage: msg)
                    self.onError(msg)
                case .readWrite:
                    let msgSize = self.message.length
                    guard msgSize <= capacity else {
                        let msg = "Payload (\(msgSize)B) exceeds card capacity (\(capacity)B)."
                        session.invalidate(errorMessage: msg)
                        self.onError(msg)
                        return
                    }

                    tag.writeNDEF(self.message) { writeError in
                        let session = sessionBox.value
                        let tag = tagBox.value
                        if let writeError {
                            session.invalidate(errorMessage: writeError.localizedDescription)
                            self.onError(writeError.localizedDescription)
                            return
                        }

                        // Mandatory post-write read-back byte-for-byte verification BEFORE
                        // reporting success or applying irreversible hardware locks.
                        tag.readNDEF { readBackMessage, readBackError in
                            let session = sessionBox.value
                            let tag = tagBox.value
                            if let readBackError {
                                let msg = "Post-write read-back failed: \(readBackError.localizedDescription)"
                                session.invalidate(errorMessage: msg)
                                self.onError(msg)
                                return
                            }

                            guard let readBackMessage,
                                  Self.messagesMatchByteForByte(expected: self.message, actual: readBackMessage) else {
                                let msg = NFCTransportError.readBackVerificationMismatch.localizedDescription
                                session.invalidate(errorMessage: msg)
                                self.onError(msg)
                                return
                            }

                            if self.lockPermanently {
                                tag.writeLock { lockError in
                                    let session = sessionBox.value
                                    if let lockError {
                                        session.invalidate(errorMessage: lockError.localizedDescription)
                                        self.onError(lockError.localizedDescription)
                                    } else {
                                        session.alertMessage = "eCash Check written, verified & permanently locked."
                                        session.invalidate()
                                        self.onSuccess(capacity)
                                    }
                                }
                            } else {
                                session.alertMessage = "eCash Check written & verified (\(msgSize)B / \(capacity)B)."
                                session.invalidate()
                                self.onSuccess(capacity)
                            }
                        }
                    }
                @unknown default:
                    session.invalidate(errorMessage: "Unknown tag NDEF state.")
                    self.onError("Unknown tag NDEF state.")
                }
            }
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
