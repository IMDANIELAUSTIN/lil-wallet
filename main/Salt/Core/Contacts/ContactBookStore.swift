//
//  ContactBookStore.swift
//  Salt
//
//  Encrypted Contact Book for trusted Cashu eCash recipients ("Write eCash Check"),
//  enforcing NUT-10 / NUT-11 P2PK key verification so physical NFC checks can only
//  be locked to known, verified recipients.
//

import Foundation
import CryptoKit
import Observation

struct TrustedContact: Codable, Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    var displayName: String
    /// Canonical 33-byte compressed secp256k1 public key in lowercase hex (`02...` or `03...`, 66 chars).
    var pubkeyHex: String
    /// Optional Ethereum / EVM address associated with this contact (`0x...`).
    var evmAddress: String?
    /// Optional preferred Cashu mint URL for eCash checks.
    var preferredMintURL: String?
    var note: String?
    let createdAt: Date

    var shortPubkeyFingerprint: String {
        guard pubkeyHex.count >= 14 else { return pubkeyHex }
        let prefix = pubkeyHex.prefix(8)
        let suffix = pubkeyHex.suffix(6)
        return "\(prefix)…\(suffix)"
    }

    var npubString: String? {
        Bech32CashuCodec.encodeNpub(fromCompressedPubkeyHex: pubkeyHex)
    }
}

enum ContactBookError: LocalizedError, Sendable {
    case emptyDisplayName
    case invalidSecp256k1PublicKey
    case invalidEthereumAddress
    case duplicatePublicKey(existingName: String)

    var errorDescription: String? {
        switch self {
        case .emptyDisplayName:
            return "Enter a display name for this trusted contact."
        case .invalidSecp256k1PublicKey:
            return "Enter a valid 33-byte compressed secp256k1 hex key (02/03…), 32-byte x-only hex key, or Nostr npub1… key."
        case .invalidEthereumAddress:
            return "Optional EVM address must be a valid 0x40-character hexadecimal address."
        case .duplicatePublicKey(let existingName):
            return "This public key is already saved under \"\(existingName)\"."
        }
    }
}

enum ContactKeyParser {
    /// Normalizes a raw user/QR/NFC public key input (`02/03...` 66 hex, `64` hex x-only, `0x...`,
    /// `nostr:npub1...`, or `npub1...`) into canonical 66-char lowercase compressed secp256k1 hex.
    static func normalizeSecp256k1CompressedHex(_ rawInput: String) -> String? {
        var trimmed = rawInput
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.lowercased().hasPrefix("nostr:") {
            trimmed = String(trimmed.dropFirst("nostr:".count))
        }

        if let url = URL(string: trimmed),
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let queryPubkey = components.queryItems?.first(where: {
               $0.name == "pubkey" || $0.name == "pk"
           })?.value {
            trimmed = queryPubkey
        }

        if trimmed.lowercased().hasPrefix("npub1") {
            return Bech32CashuCodec.decodeNpubToCompressedHex(trimmed)
        }

        if trimmed.lowercased().hasPrefix("0x") {
            trimmed = String(trimmed.dropFirst(2))
        }

        let lowered = trimmed.lowercased()
        let hexSet = CharacterSet(charactersIn: "0123456789abcdef")
        guard lowered.unicodeScalars.allSatisfy({ hexSet.contains($0) }) else {
            return nil
        }

        // 33-byte compressed key (`02...` or `03...`)
        if lowered.count == 66, lowered.hasPrefix("02") || lowered.hasPrefix("03") {
            return lowered
        }

        // 32-byte x-only public key -> lift with even parity `02`
        if lowered.count == 64 {
            return "02" + lowered
        }

        return nil
    }

    static func validateEthereumAddress(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.lowercased().hasPrefix("0x"), trimmed.count == 42 else { return nil }
        let hexBody = trimmed.dropFirst(2)
        let hexSet = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        guard hexBody.unicodeScalars.allSatisfy({ hexSet.contains($0) }) else { return nil }
        return trimmed
    }

    static func sha256VerificationCode(for compressedHex: String) -> String {
        let digest = SHA256.hash(data: Data(compressedHex.utf8))
        let hex = digest.prefix(6).map { String(format: "%02x", $0) }.joined().uppercased()
        return stride(from: 0, to: hex.count, by: 4).map { idx -> String in
            let start = hex.index(hex.startIndex, offsetBy: idx)
            let end = hex.index(start, offsetBy: min(4, hex.count - idx))
            return String(hex[start..<end])
        }.joined(separator: "-")
    }
}

/// Minimal RFC-173 / BIP-0173 Bech32 codec for `npub1...` keys so Contacts accept both hex and NIP-19 `npub`.
enum Bech32CashuCodec {
    private static let charset = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
    private static let generator: [UInt32] = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]

    static func encodeNpub(fromCompressedPubkeyHex hex: String) -> String? {
        guard hex.count == 66,
              hex.hasPrefix("02") || hex.hasPrefix("03"),
              let xData = Data(saltHexString: String(hex.dropFirst(2))),
              xData.count == 32 else {
            return nil
        }
        guard let fiveBit = convertBits(data: [UInt8](xData), fromBits: 8, toBits: 5, pad: true) else {
            return nil
        }
        return encode(hrp: "npub", values: fiveBit)
    }

    static func decodeNpubToCompressedHex(_ npub: String) -> String? {
        guard let (hrp, values) = decode(npub), hrp == "npub" else { return nil }
        guard let bytes = convertBits(data: values, fromBits: 5, toBits: 8, pad: false), bytes.count == 32 else {
            return nil
        }
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return "02" + hex
    }

    private static func polymod(_ values: [UInt8]) -> UInt32 {
        var chk: UInt32 = 1
        for v in values {
            let top = chk >> 25
            chk = ((chk & 0x1ffffff) << 5) ^ UInt32(v)
            for i in 0..<5 where ((top >> i) & 1) != 0 {
                chk ^= generator[i]
            }
        }
        return chk
    }

    private static func hrpExpand(_ hrp: String) -> [UInt8] {
        let utf8 = Array(hrp.utf8)
        var ret: [UInt8] = utf8.map { $0 >> 5 }
        ret.append(0)
        ret.append(contentsOf: utf8.map { $0 & 31 })
        return ret
    }

    private static func verifyChecksum(hrp: String, values: [UInt8]) -> Bool {
        polymod(hrpExpand(hrp) + values) == 1
    }

    private static func createChecksum(hrp: String, values: [UInt8]) -> [UInt8] {
        let enc = hrpExpand(hrp) + values + [0, 0, 0, 0, 0, 0]
        let mod = polymod(enc) ^ 1
        return (0..<6).map { i in UInt8((mod >> (5 * (5 - i))) & 31) }
    }

    private static func encode(hrp: String, values: [UInt8]) -> String {
        let checksum = createChecksum(hrp: hrp, values: values)
        let combined = values + checksum
        var out = hrp + "1"
        for v in combined {
            out.append(charset[Int(v)])
        }
        return out
    }

    private static func decode(_ bech: String) -> (String, [UInt8])? {
        let lower = bech.lowercased()
        guard lower == bech || bech.uppercased() == bech else { return nil }
        guard let pos = lower.lastIndex(of: "1"),
              pos > lower.startIndex,
              lower.distance(from: pos, to: lower.endIndex) >= 7 else {
            return nil
        }

        let hrp = String(lower[..<pos])
        let dataPart = lower[lower.index(after: pos)...]
        var values: [UInt8] = []
        for ch in dataPart {
            guard let idx = charset.firstIndex(of: ch) else { return nil }
            values.append(UInt8(idx))
        }
        guard verifyChecksum(hrp: hrp, values: values) else { return nil }
        return (hrp, Array(values.dropLast(6)))
    }

    private static func convertBits(data: [UInt8], fromBits: Int, toBits: Int, pad: Bool) -> [UInt8]? {
        var acc = 0
        var bits = 0
        var ret: [UInt8] = []
        let maxv = (1 << toBits) - 1
        let maxAcc = (1 << (fromBits + toBits - 1)) - 1

        for value in data {
            let v = Int(value)
            if v < 0 || (v >> fromBits) != 0 { return nil }
            acc = ((acc << fromBits) | v) & maxAcc
            bits += fromBits
            while bits >= toBits {
                bits -= toBits
                ret.append(UInt8((acc >> bits) & maxv))
            }
        }

        if pad {
            if bits > 0 {
                ret.append(UInt8((acc << (toBits - bits)) & maxv))
            }
        } else if bits >= fromBits || ((acc << (toBits - bits)) & maxv) != 0 {
            return nil
        }
        return ret
    }
}

extension Data {
    init?(saltHexString hex: String) {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { return nil }
        var data = Data(capacity: clean.count / 2)
        var index = clean.startIndex
        while index < clean.endIndex {
            let nextIndex = clean.index(index, offsetBy: 2)
            guard let byte = UInt8(clean[index..<nextIndex], radix: 16) else { return nil }
            data.append(byte)
            index = nextIndex
        }
        self = data
    }

    var saltHexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
@Observable
final class ContactBookStore {
    static let shared = ContactBookStore()

    private static let fileName = "salt_contact_book.sealed.bin"
    private static let vaultContext = Data("salt.contacts.v1".utf8)

    private(set) var contacts: [TrustedContact] = []
    private(set) var isLoaded: Bool = false

    private init() {
        Task { await loadIfNeeded() }
    }

    func loadIfNeeded() async {
        guard !isLoaded else { return }
        await reload()
    }

    func reload() async {
        let url = Self.storageURL()
        guard FileManager.default.fileExists(atPath: url.path) else {
            contacts = []
            isLoaded = true
            return
        }

        do {
            let sealed = try Data(contentsOf: url)
            let decoded = try await HybridPQVault.shared.unsealCodable(
                [TrustedContact].self,
                from: sealed,
                context: Self.vaultContext
            )
            contacts = decoded.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        } catch {
            contacts = []
        }
        isLoaded = true
    }

    @discardableResult
    func addContact(
        displayName: String,
        rawPubkeyInput: String,
        evmAddress: String? = nil,
        preferredMintURL: String? = nil,
        note: String? = nil
    ) async throws -> TrustedContact {
        await loadIfNeeded()

        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw ContactBookError.emptyDisplayName
        }

        guard let normalizedPubkey = ContactKeyParser.normalizeSecp256k1CompressedHex(rawPubkeyInput) else {
            throw ContactBookError.invalidSecp256k1PublicKey
        }

        if let existing = contacts.first(where: { $0.pubkeyHex.lowercased() == normalizedPubkey }) {
            throw ContactBookError.duplicatePublicKey(existingName: existing.displayName)
        }

        let trimmedEVM = evmAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        let validatedEVM: String?
        if let trimmedEVM, !trimmedEVM.isEmpty {
            guard let valid = ContactKeyParser.validateEthereumAddress(trimmedEVM) else {
                throw ContactBookError.invalidEthereumAddress
            }
            validatedEVM = valid
        } else {
            validatedEVM = nil
        }

        let cleanMint = preferredMintURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)

        let contact = TrustedContact(
            id: UUID(),
            displayName: trimmedName,
            pubkeyHex: normalizedPubkey,
            evmAddress: validatedEVM,
            preferredMintURL: (cleanMint?.isEmpty == false) ? cleanMint : nil,
            note: (cleanNote?.isEmpty == false) ? cleanNote : nil,
            createdAt: Date()
        )

        contacts.append(contact)
        contacts.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        try await persist()
        return contact
    }

    func removeContacts(at offsets: IndexSet) async {
        contacts.remove(atOffsets: offsets)
        try? await persist()
    }

    func removeContact(id: UUID) async {
        contacts.removeAll { $0.id == id }
        try? await persist()
    }

    func contact(matchingPubkeyHex hex: String) -> TrustedContact? {
        guard let normalized = ContactKeyParser.normalizeSecp256k1CompressedHex(hex) else { return nil }
        return contacts.first { $0.pubkeyHex.lowercased() == normalized }
    }

    private func persist() async throws {
        let url = Self.storageURL()
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sealed = try await HybridPQVault.shared.sealCodable(contacts, context: Self.vaultContext)
        try sealed.write(to: url, options: [.atomic, .completeFileProtection])
    }

    private static func storageURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Salt", isDirectory: true).appendingPathComponent(fileName)
    }
}
