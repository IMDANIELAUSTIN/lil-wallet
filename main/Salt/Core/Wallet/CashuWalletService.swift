//
//  CashuWalletService.swift
//  Salt
//
//  Cashu eCash engine with pure-Swift NUT-00 V4 CBOR (`cashuB`) + V3 (`cashuA`) codec,
//  exact NTAG215 504-byte hardware budget planning, power-of-2 proof decomposition,
//  NUT-10/11 P2PK Contact Book locking ("Write eCash Check"), 2-record Universal Link +
//  payload Money Order packaging, and Hybrid PQ encrypted overflow check relay (`/v1/checks`).
//

import Foundation
import CryptoKit
import Observation
#if SALT_ENABLE_CDK && canImport(Cdk)
import Cdk
#endif

// MARK: - Canonical V4 (`cashuB`) Models

struct CashuDLEQProof: Codable, Equatable, Sendable {
    let eHex: String
    let sHex: String
    let rHex: String?
}

struct CashuMintProof: Codable, Equatable, Identifiable, Sendable {
    var id: String { "\(keysetId):\(secret)" }
    let amount: UInt64
    let keysetId: String
    let secret: String
    let cHex: String
    var witness: String?
    var dleq: CashuDLEQProof?
}

struct CashuKeysetProofGroup: Codable, Equatable, Sendable {
    let keysetId: String
    let proofs: [CashuMintProof]
}

struct CashuTokenV4: Codable, Equatable, Sendable {
    let mint: String
    let unit: String
    var memo: String?
    let groups: [CashuKeysetProofGroup]

    var totalAmount: UInt64 {
        groups.flatMap(\.proofs).reduce(0) { $0 + $1.amount }
    }

    var allProofs: [CashuMintProof] {
        groups.flatMap(\.proofs)
    }
}

// MARK: - Pure-Swift RFC 8949 CBOR + V4 (`cashuB`) & V3 (`cashuA`) Codec

enum CashuCodecError: LocalizedError, Sendable {
    case unsupportedPrefix
    case invalidBase64
    case malformedCBOR(String)
    case missingRequiredField(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedPrefix:
            return "Token does not start with a supported cashuA or cashuB prefix."
        case .invalidBase64:
            return "Token payload contains invalid Base64/Base64URL characters."
        case .malformedCBOR(let reason):
            return "Malformed Cashu V4 CBOR payload: \(reason)."
        case .missingRequiredField(let field):
            return "Cashu token is missing required field \"\(field)\"."
        }
    }
}

private enum MiniCBORValue {
    case uint(UInt64)
    case nint(Int64)
    case bytes(Data)
    case text(String)
    case array([MiniCBORValue])
    case map([(String, MiniCBORValue)])
    case bool(Bool)
    case null
}

private enum MiniCBOREncoder {
    static func encode(_ value: MiniCBORValue) -> Data {
        var out = Data()
        append(value, to: &out)
        return out
    }

    private static func append(_ value: MiniCBORValue, to out: inout Data) {
        switch value {
        case .uint(let v):
            writeType(0, count: v, to: &out)
        case .nint(let v):
            let encoded = v < 0 ? UInt64(-1 - v) : 0
            writeType(1, count: encoded, to: &out)
        case .bytes(let data):
            writeType(2, count: UInt64(data.count), to: &out)
            out.append(data)
        case .text(let str):
            let utf8 = Data(str.utf8)
            writeType(3, count: UInt64(utf8.count), to: &out)
            out.append(utf8)
        case .array(let items):
            writeType(4, count: UInt64(items.count), to: &out)
            for item in items {
                append(item, to: &out)
            }
        case .map(let pairs):
            writeType(5, count: UInt64(pairs.count), to: &out)
            for (k, v) in pairs {
                append(.text(k), to: &out)
                append(v, to: &out)
            }
        case .bool(let b):
            out.append(b ? 0xf5 : 0xf4)
        case .null:
            out.append(0xf6)
        }
    }

    private static func writeType(_ major: UInt8, count: UInt64, to out: inout Data) {
        let prefix = major << 5
        if count < 24 {
            out.append(prefix | UInt8(count))
        } else if count <= UInt64(UInt8.max) {
            out.append(prefix | 24)
            out.append(UInt8(count))
        } else if count <= UInt64(UInt16.max) {
            out.append(prefix | 25)
            var be = UInt16(count).bigEndian
            withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
        } else if count <= UInt64(UInt32.max) {
            out.append(prefix | 26)
            var be = UInt32(count).bigEndian
            withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
        } else {
            out.append(prefix | 27)
            var be = count.bigEndian
            withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
        }
    }
}

private struct MiniCBORDecoder {
    private let bytes: [UInt8]
    private var offset: Int = 0

    init(data: Data) {
        self.bytes = [UInt8](data)
    }

    mutating func decodeTopLevel() throws -> MiniCBORValue {
        let value = try decodeNext()
        return value
    }

    private mutating func readByte() throws -> UInt8 {
        guard offset < bytes.count else {
            throw CashuCodecError.malformedCBOR("Unexpected end of stream")
        }
        defer { offset += 1 }
        return bytes[offset]
    }

    private mutating func readBytes(_ count: Int) throws -> Data {
        guard count >= 0, offset + count <= bytes.count else {
            throw CashuCodecError.malformedCBOR("Out-of-bounds read (\(count) bytes)")
        }
        let slice = bytes[offset..<(offset + count)]
        offset += count
        return Data(slice)
    }

    private mutating func readArgument(_ info: UInt8) throws -> UInt64 {
        if info < 24 {
            return UInt64(info)
        } else if info == 24 {
            return UInt64(try readByte())
        } else if info == 25 {
            let b0 = UInt64(try readByte())
            let b1 = UInt64(try readByte())
            return (b0 << 8) | b1
        } else if info == 26 {
            let d = try readBytes(4)
            return d.reduce(0) { ($0 << 8) | UInt64($1) }
        } else if info == 27 {
            let d = try readBytes(8)
            return d.reduce(0) { ($0 << 8) | UInt64($1) }
        } else {
            throw CashuCodecError.malformedCBOR("Unsupported indefinite/reserved argument \(info)")
        }
    }

    private mutating func decodeNext() throws -> MiniCBORValue {
        let initial = try readByte()
        let major = initial >> 5
        let info = initial & 0x1f

        switch major {
        case 0:
            return .uint(try readArgument(info))
        case 1:
            let raw = try readArgument(info)
            guard raw <= UInt64(Int64.max) else {
                throw CashuCodecError.malformedCBOR("Negative integer overflow")
            }
            return .nint(-1 - Int64(raw))
        case 2:
            let len = Int(try readArgument(info))
            return .bytes(try readBytes(len))
        case 3:
            let len = Int(try readArgument(info))
            let utf8Data = try readBytes(len)
            guard let text = String(data: utf8Data, encoding: .utf8) else {
                throw CashuCodecError.malformedCBOR("Invalid UTF-8 string")
            }
            return .text(text)
        case 4:
            let count = Int(try readArgument(info))
            var arr: [MiniCBORValue] = []
            arr.reserveCapacity(min(count, 512))
            for _ in 0..<count {
                arr.append(try decodeNext())
            }
            return .array(arr)
        case 5:
            let count = Int(try readArgument(info))
            var pairs: [(String, MiniCBORValue)] = []
            pairs.reserveCapacity(min(count, 64))
            for _ in 0..<count {
                let keyVal = try decodeNext()
                let val = try decodeNext()
                if case .text(let k) = keyVal {
                    pairs.append((k, val))
                } else {
                    throw CashuCodecError.malformedCBOR("Expected text map key")
                }
            }
            return .map(pairs)
        case 7:
            switch info {
            case 20: return .bool(false)
            case 21: return .bool(true)
            case 22: return .null
            default:
                throw CashuCodecError.malformedCBOR("Unsupported simple value \(info)")
            }
        default:
            throw CashuCodecError.malformedCBOR("Unsupported major type \(major)")
        }
    }
}

enum CashuTokenV4Codec {
    static let v4Prefix = "cashuB"
    static let v3Prefix = "cashuA"

    static func encodeRawCBOR(_ token: CashuTokenV4) -> Data {
        var topPairs: [(String, MiniCBORValue)] = [
            ("m", .text(token.mint)),
            ("u", .text(token.unit))
        ]
        if let memo = token.memo, !memo.isEmpty {
            topPairs.append(("d", .text(memo)))
        }

        let groupValues: [MiniCBORValue] = token.groups.map { group in
            let idData = Data(saltHexString: group.keysetId) ?? Data(group.keysetId.utf8)
            let proofValues: [MiniCBORValue] = group.proofs.map { proof in
                let cData = Data(saltHexString: proof.cHex) ?? Data(proof.cHex.utf8)
                var proofPairs: [(String, MiniCBORValue)] = [
                    ("a", .uint(proof.amount)),
                    ("s", .text(proof.secret)),
                    ("c", .bytes(cData))
                ]
                if let witness = proof.witness, !witness.isEmpty {
                    proofPairs.append(("w", .text(witness)))
                }
                if let dleq = proof.dleq,
                   let eData = Data(saltHexString: dleq.eHex),
                   let sData = Data(saltHexString: dleq.sHex) {
                    var dleqPairs: [(String, MiniCBORValue)] = [
                        ("e", .bytes(eData)),
                        ("s", .bytes(sData))
                    ]
                    if let rHex = dleq.rHex, let rData = Data(saltHexString: rHex) {
                        dleqPairs.append(("r", .bytes(rData)))
                    }
                    proofPairs.append(("d", .map(dleqPairs)))
                }
                return .map(proofPairs)
            }
            return .map([
                ("i", .bytes(idData)),
                ("p", .array(proofValues))
            ])
        }

        topPairs.append(("t", .array(groupValues)))
        return MiniCBOREncoder.encode(.map(topPairs))
    }

    static func encodeTokenString(_ token: CashuTokenV4) -> String {
        let raw = encodeRawCBOR(token)
        return v4Prefix + base64URLEncode(raw)
    }

    static func decodeRawCBOR(_ data: Data) throws -> CashuTokenV4 {
        var decoder = MiniCBORDecoder(data: data)
        guard case .map(let pairs) = try decoder.decodeTopLevel() else {
            throw CashuCodecError.malformedCBOR("Top-level value must be a map")
        }

        let dict = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        guard case .text(let mint) = dict["m"] else {
            throw CashuCodecError.missingRequiredField("m (mint)")
        }
        let unit: String
        if case .text(let u) = dict["u"] {
            unit = u
        } else {
            unit = "sat"
        }
        var memo: String?
        if case .text(let d) = dict["d"] {
            memo = d
        }
        guard case .array(let groupArray) = dict["t"] else {
            throw CashuCodecError.missingRequiredField("t (tokens)")
        }

        var groups: [CashuKeysetProofGroup] = []
        for groupVal in groupArray {
            guard case .map(let groupPairs) = groupVal else {
                throw CashuCodecError.malformedCBOR("Group entry must be map")
            }
            let groupDict = Dictionary(groupPairs, uniquingKeysWith: { first, _ in first })
            let keysetId: String
            switch groupDict["i"] {
            case .bytes(let b):
                keysetId = b.saltHexString
            case .text(let t):
                keysetId = t
            default:
                throw CashuCodecError.missingRequiredField("i (keyset id)")
            }

            guard case .array(let proofArray) = groupDict["p"] else {
                throw CashuCodecError.missingRequiredField("p (proofs)")
            }

            var proofs: [CashuMintProof] = []
            for pVal in proofArray {
                guard case .map(let pPairs) = pVal else {
                    throw CashuCodecError.malformedCBOR("Proof entry must be map")
                }
                let pDict = Dictionary(pPairs, uniquingKeysWith: { first, _ in first })
                guard case .uint(let amount) = pDict["a"] else {
                    throw CashuCodecError.missingRequiredField("a (amount)")
                }
                guard case .text(let secret) = pDict["s"] else {
                    throw CashuCodecError.missingRequiredField("s (secret)")
                }
                let cHex: String
                switch pDict["c"] {
                case .bytes(let cData):
                    cHex = cData.saltHexString
                case .text(let cText):
                    cHex = cText
                default:
                    throw CashuCodecError.missingRequiredField("c (C commitment)")
                }

                var witness: String?
                if case .text(let wText) = pDict["w"] {
                    witness = wText
                }

                var dleq: CashuDLEQProof?
                if case .map(let dPairs) = pDict["d"] {
                    let dDict = Dictionary(dPairs, uniquingKeysWith: { first, _ in first })
                    if case .bytes(let eData) = dDict["e"],
                       case .bytes(let sData) = dDict["s"] {
                        let rHex: String?
                        if case .bytes(let rData) = dDict["r"] {
                            rHex = rData.saltHexString
                        } else {
                            rHex = nil
                        }
                        dleq = CashuDLEQProof(eHex: eData.saltHexString, sHex: sData.saltHexString, rHex: rHex)
                    }
                }

                proofs.append(CashuMintProof(
                    amount: amount,
                    keysetId: keysetId,
                    secret: secret,
                    cHex: cHex,
                    witness: witness,
                    dleq: dleq
                ))
            }

            groups.append(CashuKeysetProofGroup(keysetId: keysetId, proofs: proofs))
        }

        return CashuTokenV4(mint: mint, unit: unit, memo: memo, groups: groups)
    }

    static func decodeTokenString(_ tokenString: String) throws -> CashuTokenV4 {
        let trimmed = tokenString.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix(v4Prefix) {
            let body = String(trimmed.dropFirst(v4Prefix.count))
            guard let data = base64URLDecode(body) else {
                throw CashuCodecError.invalidBase64
            }
            return try decodeRawCBOR(data)
        } else if trimmed.hasPrefix(v3Prefix) {
            let body = String(trimmed.dropFirst(v3Prefix.count))
            guard let data = base64URLDecode(body) ?? Data(base64Encoded: body) else {
                throw CashuCodecError.invalidBase64
            }
            return try decodeV3JSON(data)
        } else {
            throw CashuCodecError.unsupportedPrefix
        }
    }

    private static func decodeV3JSON(_ data: Data) throws -> CashuTokenV4 {
        struct V3Proof: Decodable {
            let amount: UInt64
            let id: String
            let secret: String
            let C: String
            let witness: String?
        }
        struct V3Entry: Decodable {
            let mint: String
            let proofs: [V3Proof]
        }
        struct V3Token: Decodable {
            let token: [V3Entry]
            let unit: String?
            let memo: String?
        }

        let decoded = try JSONDecoder().decode(V3Token.self, from: data)
        guard let first = decoded.token.first else {
            throw CashuCodecError.missingRequiredField("token")
        }

        let grouped = Dictionary(grouping: first.proofs, by: \.id)
        let groups = grouped.map { keysetId, v3Proofs in
            CashuKeysetProofGroup(
                keysetId: keysetId,
                proofs: v3Proofs.map {
                    CashuMintProof(
                        amount: $0.amount,
                        keysetId: $0.id,
                        secret: $0.secret,
                        cHex: $0.C,
                        witness: $0.witness,
                        dleq: nil
                    )
                }
            )
        }
        return CashuTokenV4(
            mint: first.mint,
            unit: decoded.unit ?? "sat",
            memo: decoded.memo,
            groups: groups
        )
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecode(_ str: String) -> Data? {
        var b64 = str
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 {
            b64.append(String(repeating: "=", count: 4 - rem))
        }
        return Data(base64Encoded: b64)
    }
}

// MARK: - NTAG215 504-Byte Hardware Budget & Power-of-2 Planner

enum MoneyOrderStorageStrategy: Equatable, Sendable {
    /// Both Record 1 (Universal Link) and Record 2 (raw CBOR V4 token) fit inside NTAG215's 504-byte memory.
    case inlineNTAG215(estimatedBytes: Int, freeBytes: Int)
    /// Proof payload exceeds 492-byte NDEF budget; proofs are encrypted and posted to `/v1/checks`
    /// while the card carries Record 1 (Universal Link with `?check=<id>`) + compact pointer Record 2.
    case encryptedRelayOverflow(estimatedInlineBytes: Int, pointerRecordBytes: Int)

    var fitsDirectlyOnNTAG215: Bool {
        if case .inlineNTAG215 = self { return true }
        return false
    }
}

enum NTAG215BudgetCalculator {
    static let usableUserMemoryBytes = 504
    static let safeNDEFPayloadCeilingBytes = 492
    static let v4MimeType = "application/vnd.cashu.v4"
    static let overflowPointerMimeType = "application/vnd.salt.check"

    /// Minimum number of power-of-2 Cashu denominations needed to represent `sats`.
    static func minimumPowerOf2ProofCount(for sats: UInt64) -> Int {
        sats.nonzeroBitCount
    }

    /// Exact sorted power-of-2 denominations (largest first) composing `sats`.
    static func powerOf2Denominations(for sats: UInt64) -> [UInt64] {
        guard sats > 0 else { return [] }
        var remaining = sats
        var result: [UInt64] = []
        var bit = 63
        while bit >= 0 {
            let mask: UInt64 = UInt64(1) << UInt64(bit)
            if (remaining & mask) != 0 {
                result.append(mask)
                remaining -= mask
            }
            if bit == 0 { break }
            bit -= 1
        }
        return result
    }

    /// Recommends clean power-of-2 / 2-proof amounts near `sats` for minimal physical NFC proof count.
    static func suggestedCompactAmounts(near sats: UInt64) -> [UInt64] {
        let clamped = max(1, sats)
        var highestBit = 0
        var tmp = clamped
        while tmp > 1 {
            tmp >>= 1
            highestBit += 1
        }
        let lowerPow = UInt64(1) << UInt64(highestBit)
        let upperPow = highestBit < 62 ? (UInt64(1) << UInt64(highestBit + 1)) : lowerPow
        let twoBitMid = lowerPow + (lowerPow >> 1)

        var candidates = Set<UInt64>([lowerPow, twoBitMid, upperPow, 64, 256, 512, 1024, 2048, 4096, 8192, 16384])
        candidates.remove(clamped)
        return candidates
            .sorted { abs(Int64($0) - Int64(clamped)) < abs(Int64($1) - Int64(clamped)) }
            .prefix(4)
            .map { $0 }
    }

    /// Computes exact NDEF byte size of Record 1 (well-known HTTPS URI) + Record 2 (MIME binary payload)
    /// plus TLV container overhead inside NTAG215 user pages (pages 4...129 = 504 bytes).
    static func estimateTwoRecordNDEFBytes(
        record1URL: String,
        record2MimeType: String,
        record2PayloadBytes: Int
    ) -> Int {
        // Record 1: URI well-known `U`, HTTPS (`0x04`) strips `https://` prefix
        let strippedURI = record1URL.hasPrefix("https://")
            ? String(record1URL.dropFirst("https://".count))
            : record1URL
        // Header (1) + TypeLength (1) + PayloadLength (1) + Type "U" (1) + PrefixCode (1) + URI bytes
        let record1Bytes = 5 + strippedURI.utf8.count

        // Record 2: MIME type (`TNF=0x02`)
        let mimeLen = record2MimeType.utf8.count
        let headerAndLenBytes = record2PayloadBytes < 256 ? 3 : 6
        let record2Bytes = headerAndLenBytes + mimeLen + record2PayloadBytes

        // NDEF Type 2 Tag TLV overhead: `0x03` + (1 or 3 byte length) + `0xFE` terminator
        let messageBytes = record1Bytes + record2Bytes
        let tlvOverhead = messageBytes < 255 ? 3 : 5
        return messageBytes + tlvOverhead
    }

    static func evaluateStorageStrategy(
        for token: CashuTokenV4,
        record1URL: String,
        securityCodeProtected: Bool = false
    ) -> MoneyOrderStorageStrategy {
        let rawCBOR = CashuTokenV4Codec.encodeRawCBOR(token)
        let record2Mime = securityCodeProtected
            ? SaltExchangeSecurityCodeCodec.nfcEncryptedMimeType
            : v4MimeType
        let record2ByteCount = rawCBOR.count + (securityCodeProtected ? SaltExchangeSecurityCodeCodec.envelopeOverheadBytes : 0)
        let totalInlineBytes = estimateTwoRecordNDEFBytes(
            record1URL: record1URL,
            record2MimeType: record2Mime,
            record2PayloadBytes: record2ByteCount
        )

        if totalInlineBytes <= safeNDEFPayloadCeilingBytes {
            return .inlineNTAG215(
                estimatedBytes: totalInlineBytes,
                freeBytes: max(0, usableUserMemoryBytes - totalInlineBytes)
            )
        } else {
            // Compact check pointer Record 2 carries raw UTF-8 UUID/URL reference (~56 bytes total)
            let pointerURL = "\(record1URL)?check=\(UUID().uuidString.lowercased())"
            let pointerTotal = estimateTwoRecordNDEFBytes(
                record1URL: pointerURL,
                record2MimeType: overflowPointerMimeType,
                record2PayloadBytes: 36
            )
            return .encryptedRelayOverflow(
                estimatedInlineBytes: totalInlineBytes,
                pointerRecordBytes: pointerTotal
            )
        }
    }
}

// MARK: - NUT-10 / NUT-11 P2PK Check Helper

struct NUT11CheckMetadata: Codable, Equatable, Sendable {
    let nonce: String
    let recipientPubkeyHex: String
    let locktimeUnix: UInt64?
    let refundPubkeyHex: String?
    let sigflag: String?
}

enum CashuNUT11Helper {
    /// Builds canonical NUT-10/11 well-known P2PK secret JSON:
    /// `["P2PK",{"nonce":"...","data":"02...","tags":[["sigflag","SIG_INPUTS"],...]}]`
    static func buildP2PKSecretJSON(
        nonce: String,
        recipientPubkeyHex: String,
        locktimeUnix: UInt64? = nil,
        refundPubkeyHex: String? = nil,
        sigAll: Bool = false
    ) -> String {
        var tags: [[String]] = []
        if sigAll {
            tags.append(["sigflag", "SIG_ALL"])
        } else {
            tags.append(["sigflag", "SIG_INPUTS"])
        }
        if let locktimeUnix {
            tags.append(["locktime", String(locktimeUnix)])
        }
        if let refundPubkeyHex, !refundPubkeyHex.isEmpty {
            tags.append(["refund", refundPubkeyHex.lowercased()])
        }

        var dataObj: [String: Any] = [
            "nonce": nonce,
            "data": recipientPubkeyHex.lowercased()
        ]
        if !tags.isEmpty {
            dataObj["tags"] = tags
        }

        let topArray: [Any] = ["P2PK", dataObj]
        guard let encoded = try? JSONSerialization.data(withJSONObject: topArray, options: [.sortedKeys, .withoutEscapingSlashes]),
              let string = String(data: encoded, encoding: .utf8) else {
            return "[\"P2PK\",{\"data\":\"\(recipientPubkeyHex.lowercased())\",\"nonce\":\"\(nonce)\"}]"
        }
        return string
    }

    static func parseP2PKSecret(_ secret: String) -> NUT11CheckMetadata? {
        guard let data = secret.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [Any],
              array.count >= 2,
              let kind = array[0] as? String,
              kind == "P2PK",
              let dict = array[1] as? [String: Any],
              let pubkey = dict["data"] as? String else {
            return nil
        }

        let nonce = dict["nonce"] as? String ?? ""
        var locktime: UInt64?
        var refund: String?
        var sigflag: String?

        if let tags = dict["tags"] as? [[String]] {
            for tag in tags where tag.count >= 2 {
                switch tag[0] {
                case "locktime":
                    locktime = UInt64(tag[1])
                case "refund":
                    refund = tag[1].lowercased()
                case "sigflag":
                    sigflag = tag[1]
                default:
                    break
                }
            }
        }

        return NUT11CheckMetadata(
            nonce: nonce,
            recipientPubkeyHex: pubkey.lowercased(),
            locktimeUnix: locktime,
            refundPubkeyHex: refund,
            sigflag: sigflag
        )
    }
}

// MARK: - Universal Link & Multi-Record NDEF Money Order Packaging

enum CashuNFCRecipientMode: Equatable, Sendable {
    /// P2PK-locked to this device's own sovereign receiving public key (enables single-iPhone
    /// local redemption testing and self-only physical cold checks).
    case selfDevice
    /// Unconditional bearer Cashu proofs ("Salt Cash"): redeemable by anyone who scans the card
    /// (unless protected by an optional Salt Exchange Security Code), mirroring physical fiat cash.
    case unlockedBearer
    /// Standard NUT-10/11 P2PK check locked to a verified recipient in the Contact Book.
    case trustedContact(TrustedContact)

    var displayLabel: String {
        switch self {
        case .selfDevice: return "Self (This Device)"
        case .unlockedBearer: return "Salt Cash (Unlocked Bearer)"
        case .trustedContact(let contact): return contact.displayName
        }
    }

    var isBearer: Bool {
        if case .unlockedBearer = self { return true }
        return false
    }
}

enum CashuMoneyOrderDecodedPayload: Equatable, Sendable {
    case inlineV4Token(CashuTokenV4, lockMetadata: NUT11CheckMetadata?)
    case encryptedWithSecurityCode(envelopeData: Data)
    case rawTokenString(String)
    case paymentRequest(String)
    case encryptedOverflowCheck(checkId: UUID)
}

struct CashuMoneyOrderEnvelope: Equatable, Sendable {
    let checkId: UUID
    let universalLinkURL: String
    let record2MimeType: String
    let record2Data: Data
    let lockMetadata: NUT11CheckMetadata?
    let strategy: MoneyOrderStorageStrategy
    let isTestnetSandboxDemo: Bool
    let cdkOperationId: String?
    let encodedTokenString: String?
    let isSecurityCodeProtected: Bool
    let recipientModeLabel: String

    init(
        checkId: UUID,
        universalLinkURL: String,
        record2MimeType: String,
        record2Data: Data,
        lockMetadata: NUT11CheckMetadata?,
        strategy: MoneyOrderStorageStrategy,
        isTestnetSandboxDemo: Bool,
        cdkOperationId: String? = nil,
        encodedTokenString: String? = nil,
        isSecurityCodeProtected: Bool = false,
        recipientModeLabel: String = ""
    ) {
        self.checkId = checkId
        self.universalLinkURL = universalLinkURL
        self.record2MimeType = record2MimeType
        self.record2Data = record2Data
        self.lockMetadata = lockMetadata
        self.strategy = strategy
        self.isTestnetSandboxDemo = isTestnetSandboxDemo
        self.cdkOperationId = cdkOperationId
        self.encodedTokenString = encodedTokenString
        self.isSecurityCodeProtected = isSecurityCodeProtected
        self.recipientModeLabel = recipientModeLabel
    }
}

enum CashuMoneyOrderCodec {
    static let baseReceivePath = "https://\(SaltBackendConfig.defaultUniversalLinkHost)/ecash/receive"

    static func buildUniversalLink(checkId: UUID? = nil) -> String {
        guard let checkId else { return baseReceivePath }
        return "\(baseReceivePath)?check=\(checkId.uuidString.lowercased())"
    }

    static func parseUniversalLink(_ url: URL) -> UUID? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let pathLower = components.path.lowercased()
        let isReceivePath = pathLower.contains("ecash") || components.host?.lowercased() == "ecash"
        guard isReceivePath else { return nil }

        if let checkValue = components.queryItems?.first(where: { $0.name == "check" || $0.name == "id" })?.value,
           let uuid = UUID(uuidString: checkValue) {
            return uuid
        }
        return nil
    }

    static func decodeNDEFPayload(mimeType: String?, payload: Data, uriStrings: [String]) -> CashuMoneyOrderDecodedPayload? {
        if let mimeLower = mimeType?.lowercased(),
           mimeLower == SaltExchangeSecurityCodeCodec.nfcEncryptedMimeType || SaltExchangeSecurityCodeCodec.isEncryptedEnvelope(payload) {
            return .encryptedWithSecurityCode(envelopeData: payload)
        }

        if let mimeLower = mimeType?.lowercased(), mimeLower.contains("cashu.v4") {
            if let token = try? CashuTokenV4Codec.decodeRawCBOR(payload) {
                let p2pk = token.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first
                return .inlineV4Token(token, lockMetadata: p2pk)
            }
        }

        if let asUTF8 = String(data: payload, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) {
            if let sealedEnvelope = SaltExchangeSecurityCodeCodec.decodeTransportString(asUTF8) {
                return .encryptedWithSecurityCode(envelopeData: sealedEnvelope)
            }
            if asUTF8.hasPrefix("cashuB") || asUTF8.hasPrefix("cashuA"),
               let decoded = try? CashuTokenV4Codec.decodeTokenString(asUTF8) {
                let p2pk = decoded.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first
                return .inlineV4Token(decoded, lockMetadata: p2pk)
            }
            if asUTF8.lowercased().hasPrefix("creqa") || asUTF8.lowercased().hasPrefix("creqb") {
                return .paymentRequest(asUTF8)
            }
            if let directUUID = UUID(uuidString: asUTF8) {
                return .encryptedOverflowCheck(checkId: directUUID)
            }
            if let url = URL(string: asUTF8), let checkId = parseUniversalLink(url) {
                return .encryptedOverflowCheck(checkId: checkId)
            }
        }

        for uri in uriStrings {
            if let sealedEnvelope = SaltExchangeSecurityCodeCodec.decodeTransportString(uri) {
                return .encryptedWithSecurityCode(envelopeData: sealedEnvelope)
            }
            if let url = URL(string: uri), let checkId = parseUniversalLink(url) {
                return .encryptedOverflowCheck(checkId: checkId)
            }
            if uri.hasPrefix("cashuB") || uri.hasPrefix("cashuA") {
                if let decoded = try? CashuTokenV4Codec.decodeTokenString(uri) {
                    let p2pk = decoded.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first
                    return .inlineV4Token(decoded, lockMetadata: p2pk)
                }
                return .rawTokenString(uri)
            }
            if uri.lowercased().hasPrefix("creqa") || uri.lowercased().hasPrefix("creqb") {
                return .paymentRequest(uri)
            }
        }

        return nil
    }

    /// Decrypts a `SENC` v1 security-code-protected NFC/BLE/overflow envelope back into a
    /// standard decoded Cashu V4 token payload.
    static func unlockSecurityCodeEnvelope(
        _ envelopeData: Data,
        code: String
    ) throws -> CashuMoneyOrderDecodedPayload {
        let plaintext = try SaltExchangeSecurityCodeCodec.decrypt(envelopeData, code: code)
        if let token = try? CashuTokenV4Codec.decodeRawCBOR(plaintext) {
            let p2pk = token.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first
            return .inlineV4Token(token, lockMetadata: p2pk)
        }
        if let asUTF8 = String(data: plaintext, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let token = try? CashuTokenV4Codec.decodeTokenString(asUTF8) {
            let p2pk = token.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first
            return .inlineV4Token(token, lockMetadata: p2pk)
        }
        throw SaltExchangeSecurityCodeError.invalidEnvelope
    }
}

// MARK: - Cashu Wallet State & Backend Check Relay

enum CashuWalletError: LocalizedError, Equatable, Sendable {
    case insufficientSpendableProofs(availableSats: UInt64, requestedSats: UInt64)
    case cdkNotLinkedForLiveMintSwap
    case checkLockedToDifferentContact(expectedPubkeyPrefix: String)
    case invalidTokenOrMint
    case mintDoesNotSupportSpendingConditions(mintURL: String)
    case timelockMissingRefundKey
    case mintExposureCapExceeded(currentSats: UInt64, incomingSats: UInt64, capSats: UInt64)
    case receiptNotFound
    case proofsAlreadySpent
    case cdkOperationFailed(String)

    var errorDescription: String? {
        switch self {
        case .insufficientSpendableProofs(let available, let requested):
            return "Need \(requested) sats of spendable eCash proofs (currently hold \(available) sats)."
        case .cdkNotLinkedForLiveMintSwap:
            return "Add `cashubtc/cdk-swift` (`Cdk >= 0.18.8`) and define `SALT_ENABLE_CDK` for live BDHKE mint swaps, or use Local Mock / Testnet Hardware Check mode."
        case .checkLockedToDifferentContact(let prefix):
            return "This eCash Check is P2PK-locked to key \(prefix)… and does not belong to your Salt receiving key."
        case .invalidTokenOrMint:
            return "Invalid Cashu token or unreachable mint."
        case .mintDoesNotSupportSpendingConditions(let mintURL):
            return "Mint \(mintURL) does not advertise NUT-10 & NUT-11 P2PK spending conditions. Salt refuses to issue recipient-locked checks on incompatible mints."
        case .timelockMissingRefundKey:
            return "Timelocked eCash checks require a verified sender refund public key so expiry cannot degrade the check into an unrestricted bearer token."
        case .mintExposureCapExceeded(let current, let incoming, let cap):
            return "Accepting +\(incoming) sats would raise this mint's custodial balance to \(current + incoming) sats, exceeding your \(cap)-sat exposure cap."
        case .receiptNotFound:
            return "Pending offline eCash receipt could not be found."
        case .proofsAlreadySpent:
            return "These eCash proofs have already been spent at the issuing mint (possible copied card / double-spend)."
        case .cdkOperationFailed(let detail):
            return "Cashu CDK operation failed: \(detail)"
        }
    }
}

private struct EncryptedCheckUploadRequest: Encodable, Sendable {
    let checkId: String
    let recipientPubkeyHex: String
    let mintURL: String
    let unit: String
    let amount: UInt64
    let ciphertextB64: String
    let locktimeUnix: UInt64?
}

private struct EncryptedCheckUploadResponse: Decodable, Sendable {
    let checkId: String
    let stored: Bool
}

struct RemoteEncryptedCheckRecord: Decodable, Equatable, Sendable {
    let check_id: String
    let recipient_pubkey_hex: String
    let mint_url: String
    let unit: String
    let amount: UInt64
    let ciphertext_b64: String
    let locktime_unix: UInt64?
    let claimed_at: UInt64?
}

@MainActor
@Observable
final class CashuWalletService: ECashEngineProtocol {
    static let shared = CashuWalletService()

    private static let proofFileName = "salt_cashu_proofs.sealed.bin"
    private static let identityFileName = "salt_cashu_p2pk.sealed.bin"
    private static let mnemonicFileName = "salt_cashu_mnemonic.sealed.bin"
    private static let receiptsFileName = "salt_cashu_pending_receipts.sealed.bin"
    private static let policiesFileName = "salt_cashu_mint_policies.sealed.bin"
    private static let spentSecretsFileName = "salt_cashu_mock_spent.sealed.bin"
    private static let selectedEnvDefaultsKey = "salt.cashu.activeEnvironment.v1"

    private static let vaultContext = Data("salt.cashu.vault.v1".utf8)
    private static let identityContext = Data("salt.cashu.p2pk.v1".utf8)
    private static let mnemonicContext = Data("salt.cashu.mnemonic.v1".utf8)
    private static let receiptsContext = Data("salt.cashu.receipts.v1".utf8)
    private static let policiesContext = Data("salt.cashu.policies.v1".utf8)
    private static let mockSpentContext = Data("salt.cashu.mockspent.v1".utf8)

    let custodyModel: ECashCustodyModel = .custodialSingleMint

    private(set) var activeEnvironment: CashuMintEnvironment
    var activeMintURL: String
    private(set) var storedProofs: [CashuMintProof] = []
    private(set) var cdkSettledBalanceSats: UInt64?
    private(set) var pendingOfflineReceipts: [PendingOfflineCashuReceipt] = []
    private(set) var mintPolicies: [String: CashuMintPolicy] = [:]
    private(set) var ownReceivingPubkeyHex: String?
    private(set) var statusMessage: String?

    private var mockSpentSecrets: Set<String> = []
    private let customStorageRoot: URL?
    private let persistSelectionToDefaults: Bool
    private var inFlightLoadTask: Task<Void, Never>?

    #if SALT_ENABLE_CDK && canImport(Cdk)
    private var cdkWalletCache: [String: Cdk.Wallet] = [:]
    #endif

    var isCdkLinked: Bool {
        #if SALT_ENABLE_CDK && canImport(Cdk)
        return true
        #else
        return false
        #endif
    }

    var custodyRiskDisclosure: String {
        Self.mintCustodialRiskDisclosure
    }

    /// Settled, spendable balance ONLY. Never includes `.received`, `.verifiedOffline`,
    /// or `.awaitingSettlement` pending offline receipts.
    var totalBalanceSats: UInt64 {
        if activeEnvironment != .localMock, let cdkSettledBalanceSats {
            return cdkSettledBalanceSats
        }
        return storedProofs.reduce(0) { $0 + $1.amount }
    }

    /// Total value held in offline/unsettled receipts awaiting mint swap.
    var unsettledPendingSats: UInt64 {
        pendingOfflineReceipts
            .filter { !$0.status.isSettledSpendable }
            .reduce(0) { $0 + $1.amountSats }
    }

    var activeMintPolicy: CashuMintPolicy {
        policy(for: activeMintURL)
    }

    private struct SealedP2PKKey: Codable, Sendable {
        let privateKeyHex: String
        let compressedPubkeyHex: String
    }

    private struct SealedMnemonic: Codable, Sendable {
        let phrase: String
        let createdAt: Date
    }

    private convenience init() {
        let initialEnv: CashuMintEnvironment
        if let raw = UserDefaults.standard.string(forKey: Self.selectedEnvDefaultsKey),
           let parsed = CashuMintEnvironment(rawValue: raw) {
            initialEnv = parsed
        } else {
            initialEnv = SaltBackendConfig.networkEnvironment == .mainnet ? .production : .testnut
        }
        self.init(storageDirectory: nil, environment: initialEnv, persistSelection: true)
    }

    /// Designated initializer supporting isolated temporary directories for automated tests.
    internal init(
        storageDirectory: URL?,
        environment: CashuMintEnvironment = .localMock,
        persistSelection: Bool = false
    ) {
        self.customStorageRoot = storageDirectory
        self.activeEnvironment = environment
        self.activeMintURL = environment.defaultMintURL
        self.persistSelectionToDefaults = persistSelection

        let defaultPolicy = CashuMintPolicy.defaultPolicy(for: environment, mintURL: environment.defaultMintURL)
        self.mintPolicies[environment.defaultMintURL] = defaultPolicy

        if persistSelection {
            Task {
                await loadVaultState()
            }
        }
    }

    // MARK: - Environment & Mint Policy Management

    func switchEnvironment(to environment: CashuMintEnvironment, customMintURL: String? = nil) async {
        activeEnvironment = environment
        activeMintURL = customMintURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? customMintURL!.trimmingCharacters(in: .whitespacesAndNewlines)
            : environment.defaultMintURL

        if persistSelectionToDefaults {
            UserDefaults.standard.set(environment.rawValue, forKey: Self.selectedEnvDefaultsKey)
        }

        // Reset in-memory state cleanly before loading the target environment's isolated store
        storedProofs = []
        cdkSettledBalanceSats = nil
        pendingOfflineReceipts = []
        mintPolicies = [:]
        ownReceivingPubkeyHex = nil
        mockSpentSecrets = []
        #if SALT_ENABLE_CDK && canImport(Cdk)
        cdkWalletCache.removeAll()
        #endif

        await loadVaultState()
        statusMessage = "Switched Cashu engine to \(environment.displayName) (\(activeMintURL))."
    }

    func syncWithGlobalEnvironment(_ env: SaltNetworkEnvironment) {
        switch env {
        case .testnet:
            if activeEnvironment == .production {
                Task { await switchEnvironment(to: .testnut) }
            }
        case .mainnet:
            if activeEnvironment == .testnut {
                Task { await switchEnvironment(to: .production) }
            }
        }
    }

    func policy(for mintURL: String) -> CashuMintPolicy {
        let normalized = Self.normalizeMintURL(mintURL)
        if let existing = mintPolicies[normalized] {
            return existing
        }
        return CashuMintPolicy.defaultPolicy(for: activeEnvironment, mintURL: normalized)
    }

    func setMintPolicy(_ policy: CashuMintPolicy) async {
        let normalized = Self.normalizeMintURL(policy.mintURL)
        mintPolicies[normalized] = policy
        await persistPolicies()
    }

    func updateExposureCap(sats: UInt64, for mintURL: String? = nil) async {
        let target = Self.normalizeMintURL(mintURL ?? activeMintURL)
        var current = policy(for: target)
        current.maxExposureSats = max(1, sats)
        mintPolicies[target] = current
        await persistPolicies()
    }

    // MARK: - Vault Loading & Sovereign P2PK Key Generation

    func loadVaultState() async {
        if let existing = inFlightLoadTask {
            await existing.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performLoadVaultState()
        }
        inFlightLoadTask = task
        await task.value
        inFlightLoadTask = nil
    }

    private func performLoadVaultState() async {
        let proofURL = storageURL(Self.proofFileName)
        if let sealed = try? Data(contentsOf: proofURL),
           let decoded = try? await HybridPQVault.shared.unsealCodable(
               [CashuMintProof].self,
               from: sealed,
               context: Self.vaultContext
           ) {
            storedProofs = decoded
        } else {
            storedProofs = []
        }

        let receiptsURL = storageURL(Self.receiptsFileName)
        if let sealedReceipts = try? Data(contentsOf: receiptsURL),
           let decodedReceipts = try? await HybridPQVault.shared.unsealCodable(
               [PendingOfflineCashuReceipt].self,
               from: sealedReceipts,
               context: Self.receiptsContext
           ) {
            pendingOfflineReceipts = decodedReceipts
        } else {
            pendingOfflineReceipts = []
        }

        let policiesURL = storageURL(Self.policiesFileName)
        if let sealedPolicies = try? Data(contentsOf: policiesURL),
           let decodedPolicies = try? await HybridPQVault.shared.unsealCodable(
               [String: CashuMintPolicy].self,
               from: sealedPolicies,
               context: Self.policiesContext
           ) {
            mintPolicies = decodedPolicies
        }
        let normalizedActive = Self.normalizeMintURL(activeMintURL)
        if mintPolicies[normalizedActive] == nil {
            mintPolicies[normalizedActive] = CashuMintPolicy.defaultPolicy(
                for: activeEnvironment,
                mintURL: normalizedActive
            )
        }

        if activeEnvironment == .localMock {
            let spentURL = storageURL(Self.spentSecretsFileName)
            if let sealedSpent = try? Data(contentsOf: spentURL),
               let decodedSpent = try? await HybridPQVault.shared.unsealCodable(
                   [String].self,
                   from: sealedSpent,
                   context: Self.mockSpentContext
               ) {
                mockSpentSecrets = Set(decodedSpent)
            }
        }

        let idURL = storageURL(Self.identityFileName)
        if let sealedID = try? Data(contentsOf: idURL),
           let key = try? await HybridPQVault.shared.unsealCodable(
               SealedP2PKKey.self,
               from: sealedID,
               context: Self.identityContext
           ) {
            ownReceivingPubkeyHex = key.compressedPubkeyHex
        } else {
            _ = try? await ensureSovereignReceivingKeyIfPossible()
        }

        #if SALT_ENABLE_CDK && canImport(Cdk)
        if activeEnvironment != .localMock {
            await refreshCdkBalanceSilently(for: activeMintURL)
        }
        #endif
    }

    /// Generates and seals a sovereign secp256k1 P2PK receiving keypair using `Cdk`'s
    /// native Rust secp256k1 primitives (removing the broken unlinked `web3swift` gate).
    @discardableResult
    func ensureSovereignReceivingKeyIfPossible() async throws -> String? {
        if let ownReceivingPubkeyHex, Self.isValidCompressedPubkeyHex(ownReceivingPubkeyHex) {
            return ownReceivingPubkeyHex
        }

        #if SALT_ENABLE_CDK && canImport(Cdk)
        let secretHex = Cdk.nostrGenerateSecretKey().lowercased()
        let xOnlyPubkeyHex = try Cdk.nostrGetPubkey(nostrSecretKey: secretHex).lowercased()
        let compressedPubkeyHex = "02" + xOnlyPubkeyHex

        let record = SealedP2PKKey(
            privateKeyHex: secretHex,
            compressedPubkeyHex: compressedPubkeyHex
        )
        let sealed = try await HybridPQVault.shared.sealCodable(record, context: Self.identityContext)
        try sealed.write(to: storageURL(Self.identityFileName), options: [.atomic, .completeFileProtection])
        ownReceivingPubkeyHex = compressedPubkeyHex
        return compressedPubkeyHex
        #else
        return nil
        #endif
    }

    private func loadOwnP2PKSecretHex() async -> String? {
        let idURL = storageURL(Self.identityFileName)
        guard let sealedID = try? Data(contentsOf: idURL),
              let key = try? await HybridPQVault.shared.unsealCodable(
                  SealedP2PKKey.self,
                  from: sealedID,
                  context: Self.identityContext
              ) else {
            return nil
        }
        return key.privateKeyHex
    }

    // MARK: - Live Cdk.Wallet Lifecycle & Mint Capability Discovery

    #if SALT_ENABLE_CDK && canImport(Cdk)
    private func ensureEnvironmentMnemonic() async throws -> String {
        let url = storageURL(Self.mnemonicFileName)
        if let sealed = try? Data(contentsOf: url),
           let decoded = try? await HybridPQVault.shared.unsealCodable(
               SealedMnemonic.self,
               from: sealed,
               context: Self.mnemonicContext
           ),
           !decoded.phrase.isEmpty {
            return decoded.phrase
        }
        let phrase = try Cdk.generateMnemonic()
        let sealed = try await HybridPQVault.shared.sealCodable(
            SealedMnemonic(phrase: phrase, createdAt: Date()),
            context: Self.mnemonicContext
        )
        try sealed.write(to: url, options: [.atomic, .completeFileProtection])
        return phrase
    }

    private func cdkWallet(for mintURL: String) async throws -> Cdk.Wallet {
        let normalized = Self.normalizeMintURL(mintURL)
        if let cached = cdkWalletCache[normalized] {
            return cached
        }
        let mnemonic = try await ensureEnvironmentMnemonic()
        let hash = SHA256.hash(data: Data(normalized.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let dbPath = storageURL("cdk_\(hash).sqlite").path
        let wallet = try Cdk.Wallet(
            mintUrl: normalized,
            unit: .sat,
            mnemonic: mnemonic,
            store: .sqlite(path: dbPath),
            config: Cdk.WalletConfig(targetProofCount: nil)
        )
        cdkWalletCache[normalized] = wallet
        return wallet
    }

    private func refreshCdkBalanceSilently(for mintURL: String) async {
        guard let wallet = try? await cdkWallet(for: mintURL) else { return }
        if let bal = try? await wallet.totalBalance() {
            cdkSettledBalanceSats = bal.value
        }
        if let proofs = try? await wallet.getProofsByStates(states: [.unspent]) {
            storedProofs = proofs.map(Self.convertCdkProof)
        }
    }

    private static func convertCdkProof(_ proof: Cdk.Proof) -> CashuMintProof {
        let dleq: CashuDLEQProof? = proof.dleq.map {
            CashuDLEQProof(eHex: $0.e, sHex: $0.s, rHex: $0.r)
        }
        let witnessStr: String?
        switch proof.witness {
        case .p2pk(let signatures):
            witnessStr = signatures.first
        case .htlc(let preimage, _):
            witnessStr = preimage
        case nil:
            witnessStr = nil
        }
        return CashuMintProof(
            amount: proof.amount.value,
            keysetId: proof.keysetId,
            secret: proof.secret,
            cHex: proof.c,
            witness: witnessStr,
            dleq: dleq
        )
    }
    #endif

    /// Queries the mint's NUT-06 `/v1/info` metadata via `Cdk.Wallet.fetchMintInfo()` and
    /// persists a `MintCapabilitySnapshot` verifying NUT-10 & NUT-11 support before locking.
    @discardableResult
    func verifyMintCapabilities(for mintURL: String? = nil) async throws -> MintCapabilitySnapshot {
        let normalized = Self.normalizeMintURL(mintURL ?? activeMintURL)

        if activeEnvironment == .localMock {
            let existing = policy(for: normalized)
            let snap = existing.capabilities ?? .simulatedFullSupport(
                mintURL: normalized,
                name: "Salt Local Mock Mint"
            )
            var updated = existing
            updated.capabilities = snap
            mintPolicies[normalized] = updated
            await persistPolicies()
            return snap
        }

        #if SALT_ENABLE_CDK && canImport(Cdk)
        let wallet = try await cdkWallet(for: normalized)
        guard let info = try await wallet.fetchMintInfo() else {
            throw CashuWalletError.invalidTokenOrMint
        }
        let snapshot = MintCapabilitySnapshot(
            mintURL: normalized,
            mintName: info.name,
            nut07Supported: info.nuts.nut07Supported,
            nut10Supported: info.nuts.nut10Supported,
            nut11Supported: info.nuts.nut11Supported,
            nut12Supported: info.nuts.nut12Supported,
            nut14Supported: info.nuts.nut14Supported,
            verifiedAt: Date()
        )
        var current = policy(for: normalized)
        current.capabilities = snapshot
        mintPolicies[normalized] = current
        await persistPolicies()
        return snapshot
        #else
        throw CashuWalletError.cdkNotLinkedForLiveMintSwap
        #endif
    }

    // MARK: - $0 Testnut / Local Mock / Dev Mint Funding

    /// Requests a Bolt11 mint quote (`NUT-04`) after enforcing the mint's exposure cap.
    func requestSimulatedMintQuote(
        amountSats: UInt64,
        description: String? = "Salt Cashu Mint"
    ) async throws -> (quoteId: String, bolt11Request: String) {
        guard amountSats > 0 else {
            throw CashuWalletError.invalidTokenOrMint
        }
        try enforceExposureCap(incomingSats: amountSats, mintURL: activeMintURL)

        if activeEnvironment == .localMock {
            let quoteId = "mock_quote_\(UUID().uuidString.lowercased())"
            return (quoteId, "lnbc\(amountSats)n1mock_salt_\(quoteId.prefix(12))")
        }

        #if SALT_ENABLE_CDK && canImport(Cdk)
        let wallet = try await cdkWallet(for: activeMintURL)
        let quote = try await wallet.mintQuote(
            paymentMethod: .bolt11,
            amount: Cdk.Amount(value: amountSats),
            description: description,
            extra: nil
        )
        statusMessage = "Created mint quote \(quote.id.prefix(10))… for \(amountSats) sats."
        return (quote.id, quote.request)
        #else
        throw CashuWalletError.cdkNotLinkedForLiveMintSwap
        #endif
    }

    /// Claims a paid mint quote (`NUT-04`) and credits newly minted proofs to settled balance.
    @discardableResult
    func claimMintQuote(quoteId: String) async throws -> UInt64 {
        if activeEnvironment == .localMock {
            return 0
        }

        #if SALT_ENABLE_CDK && canImport(Cdk)
        let wallet = try await cdkWallet(for: activeMintURL)
        let proofs = try await wallet.mint(
            quoteId: quoteId,
            amountSplitTarget: .none,
            spendingConditions: nil
        )
        let minted = proofs.reduce(UInt64(0)) { $0 + $1.amount.value }
        await refreshCdkBalanceSilently(for: activeMintURL)
        statusMessage = "Minted +\(minted) sats on \(activeEnvironment.displayName)."
        return minted
        #else
        throw CashuWalletError.cdkNotLinkedForLiveMintSwap
        #endif
    }

    /// Convenience `$0` funding action for `.localMock`, `.testnut` (auto-paid simulated Lightning),
    /// and `.selfHostedDev` FakeWallet mints. Never bypasses exposure caps or runs on `.production`.
    @discardableResult
    func mintZeroValueTestSats(amountSats: UInt64) async throws -> UInt64 {
        guard activeEnvironment.isZeroValueTestEnvironment else {
            throw CashuWalletError.cdkOperationFailed("Zero-value test minting is disabled in Mainnet Custodial mode.")
        }
        guard amountSats > 0 else {
            throw CashuWalletError.invalidTokenOrMint
        }
        try enforceExposureCap(incomingSats: amountSats, mintURL: activeMintURL)

        if activeEnvironment == .localMock {
            let denoms = NTAG215BudgetCalculator.powerOf2Denominations(for: amountSats)
            let newProofs = denoms.map { denom -> CashuMintProof in
                let secret = "mock_bearer_\(UUID().uuidString.lowercased())_\(denom)"
                let cHex = "02" + SHA256.hash(data: Data(secret.utf8))
                    .map { String(format: "%02x", $0) }
                    .joined()
                return CashuMintProof(
                    amount: denom,
                    keysetId: "009a1f293253e41e",
                    secret: secret,
                    cHex: cHex,
                    witness: nil,
                    dleq: nil
                )
            }
            storedProofs.append(contentsOf: newProofs)
            try await persistProofs()
            statusMessage = "Minted +\(amountSats) simulated sats in Local Mock environment."
            return amountSats
        }

        let quote = try await requestSimulatedMintQuote(
            amountSats: amountSats,
            description: "Salt $0 Testnut Simulation"
        )
        return try await claimMintQuote(quoteId: quote.quoteId)
    }

    // MARK: - 4-State Offline Import & Online Mint Settlement

    /// Checks whether incoming P2PK-locked token belongs to this device's receiving public key.
    func isPayableToThisDevice(lock: NUT11CheckMetadata?) -> Bool {
        guard let lock else { return true } // Unlocked bearer token
        guard let ownReceivingPubkeyHex else { return false }
        return lock.recipientPubkeyHex.lowercased() == ownReceivingPubkeyHex.lowercased()
    }

    /// Imports an incoming token offline (`Received` → `Verified Offline`) WITHOUT crediting
    /// spendable settled balance until online mint settlement succeeds.
    @discardableResult
    func importIncomingTokenOffline(
        _ token: CashuTokenV4,
        lock: NUT11CheckMetadata?,
        sourceDescription: String = "NFC / Mesh"
    ) async throws -> PendingOfflineCashuReceipt {
        if let lock, !isPayableToThisDevice(lock: lock) {
            throw CashuWalletError.checkLockedToDifferentContact(
                expectedPubkeyPrefix: String(lock.recipientPubkeyHex.prefix(10))
            )
        }
        guard !token.allProofs.isEmpty, token.totalAmount > 0 else {
            throw CashuWalletError.invalidTokenOrMint
        }

        let encoded = CashuTokenV4Codec.encodeTokenString(token)
        var dleqOK = false

        #if SALT_ENABLE_CDK && canImport(Cdk)
        if activeEnvironment != .localMock,
           let cdkToken = try? Cdk.Token.decode(encodedToken: encoded),
           let wallet = try? await cdkWallet(for: token.mint) {
            if (try? await wallet.verifyTokenDleq(token: cdkToken)) != nil {
                dleqOK = true
            }
        }
        #endif

        // In local mock mode, treat well-formed proofs with valid P2PK lock match as offline-verified
        let initialStatus: CashuSettlementStatus
        if dleqOK || (lock != nil && isPayableToThisDevice(lock: lock)) {
            initialStatus = .verifiedOffline
        } else {
            initialStatus = .received
        }

        let now = Date()
        let receipt = PendingOfflineCashuReceipt(
            id: UUID(),
            receivedAt: now,
            updatedAt: now,
            mintURL: Self.normalizeMintURL(token.mint),
            environment: activeEnvironment,
            amountSats: token.totalAmount,
            encodedToken: encoded,
            isRecipientLocked: lock != nil,
            recipientPubkeyHex: lock?.recipientPubkeyHex,
            status: initialStatus,
            dleqVerifiedOffline: dleqOK,
            sourceDescription: sourceDescription
        )

        pendingOfflineReceipts.insert(receipt, at: 0)
        await persistReceipts()
        statusMessage = "Imported \(receipt.amountSats) sats (\(initialStatus.displayLabel)). Awaiting online mint settlement."
        return receipt
    }

    /// IDs of pending offline receipts eligible for automatic online mint settlement
    /// (excludes already-settled and permanently failed double-spend/wrong-key entries).
    var pendingUnsettledReceiptIDs: [UUID] {
        pendingOfflineReceipts.compactMap { receipt in
            switch receipt.status {
            case .received, .verifiedOffline:
                return receipt.id
            case .awaitingSettlement, .settled, .failed:
                return nil
            }
        }
    }

    /// Settles a pending offline receipt with the issuing mint (`Awaiting Settlement` → `Settled`),
    /// enforcing exposure limits, P2PK signing, and double-spend detection before crediting spendable funds.
    /// Transient offline/network failures keep the receipt safely on-device for automatic retry later.
    @discardableResult
    func settlePendingReceipt(id: UUID) async throws -> UInt64 {
        guard let idx = pendingOfflineReceipts.firstIndex(where: { $0.id == id }) else {
            throw CashuWalletError.receiptNotFound
        }
        let receipt = pendingOfflineReceipts[idx]
        let previousStatus = receipt.status
        if receipt.status == .settled {
            return 0
        }

        let decodedToken = try CashuTokenV4Codec.decodeTokenString(receipt.encodedToken)
        let lock = decodedToken.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first
        if let lock, !isPayableToThisDevice(lock: lock) {
            pendingOfflineReceipts[idx].status = .failed(reason: "Locked to another recipient key.")
            pendingOfflineReceipts[idx].updatedAt = Date()
            await persistReceipts()
            throw CashuWalletError.checkLockedToDifferentContact(
                expectedPubkeyPrefix: String(lock.recipientPubkeyHex.prefix(10))
            )
        }

        do {
            try enforceExposureCap(incomingSats: decodedToken.totalAmount, mintURL: receipt.mintURL)
        } catch {
            pendingOfflineReceipts[idx].status = .failed(reason: error.localizedDescription)
            pendingOfflineReceipts[idx].updatedAt = Date()
            await persistReceipts()
            throw error
        }

        pendingOfflineReceipts[idx].status = .awaitingSettlement
        pendingOfflineReceipts[idx].updatedAt = Date()
        await persistReceipts()

        if activeEnvironment == .localMock {
            // Detect copied-card / concurrent double-spend deterministically in Local Mock mode
            let incomingSecrets = Set(decodedToken.allProofs.map(\.secret))
            if !mockSpentSecrets.isDisjoint(with: incomingSecrets) {
                pendingOfflineReceipts[idx].status = .failed(reason: CashuWalletError.proofsAlreadySpent.localizedDescription)
                pendingOfflineReceipts[idx].updatedAt = Date()
                await persistReceipts()
                throw CashuWalletError.proofsAlreadySpent
            }

            // Mark original proofs consumed at mock mint and issue fresh unspent proofs
            mockSpentSecrets.formUnion(incomingSecrets)
            await persistMockSpentSecrets()

            let freshProofs = decodedToken.allProofs.map { oldProof -> CashuMintProof in
                let freshSecret = "mock_settled_\(UUID().uuidString.lowercased())_\(oldProof.amount)"
                let freshC = "02" + SHA256.hash(data: Data(freshSecret.utf8))
                    .map { String(format: "%02x", $0) }
                    .joined()
                return CashuMintProof(
                    amount: oldProof.amount,
                    keysetId: oldProof.keysetId,
                    secret: freshSecret,
                    cHex: freshC,
                    witness: nil,
                    dleq: oldProof.dleq
                )
            }
            storedProofs.append(contentsOf: freshProofs)
            try await persistProofs()

            pendingOfflineReceipts[idx].status = .settled
            pendingOfflineReceipts[idx].updatedAt = Date()
            await persistReceipts()

            let settledAmount = freshProofs.reduce(0) { $0 + $1.amount }
            statusMessage = "Settled +\(settledAmount) sats into Salt Cashu vault."
            return settledAmount
        }

        #if SALT_ENABLE_CDK && canImport(Cdk)
        do {
            let wallet = try await cdkWallet(for: receipt.mintURL)
            let cdkToken = try Cdk.Token.decode(encodedToken: receipt.encodedToken)
            var signingKeys: [Cdk.SecretKey] = []
            if var secretHex = await loadOwnP2PKSecretHex() {
                signingKeys.append(Cdk.SecretKey(hex: secretHex))
                var secretBytes = Data(secretHex.utf8)
                SaltSecretHygiene.zeroize(&secretBytes)
                secretHex = ""
            }
            let receiveOpts = Cdk.ReceiveOptions(
                amountSplitTarget: .none,
                p2pkSigningKeys: signingKeys,
                preimages: [],
                metadata: [:]
            )
            let receivedAmount = try await wallet.receive(token: cdkToken, options: receiveOpts)
            await refreshCdkBalanceSilently(for: receipt.mintURL)

            pendingOfflineReceipts[idx].status = .settled
            pendingOfflineReceipts[idx].updatedAt = Date()
            await persistReceipts()

            statusMessage = "Settled +\(receivedAmount.value) sats at \(receipt.mintURL)."
            return receivedAmount.value
        } catch {
            if Self.isTransientConnectivityError(error) {
                pendingOfflineReceipts[idx].status = previousStatus
                pendingOfflineReceipts[idx].updatedAt = Date()
                await persistReceipts()
                statusMessage = "Offline — kept \(receipt.amountSats) sats safely on-device for automatic redemption when online."
            } else {
                pendingOfflineReceipts[idx].status = .failed(reason: error.localizedDescription)
                pendingOfflineReceipts[idx].updatedAt = Date()
                await persistReceipts()
            }
            throw CashuWalletError.cdkOperationFailed(error.localizedDescription)
        }
        #else
        throw CashuWalletError.cdkNotLinkedForLiveMintSwap
        #endif
    }

    /// Claims an unlocked bearer token or P2PK check end-to-end (on-device auth → offline verification →
    /// online mint settlement).
    func claimMoneyOrderToken(
        _ token: CashuTokenV4,
        lock: NUT11CheckMetadata?,
        requireDeviceAuth: Bool = true
    ) async throws -> UInt64 {
        if requireDeviceAuth {
            try await BiometricSpendAuthorizer.authorizeIfRequired(
                action: .receiveOrClaim,
                reason: "Authenticate to claim \(token.totalAmount) sats of eCash into your Salt wallet."
            )
        }
        let receipt = try await importIncomingTokenOffline(token, lock: lock, sourceDescription: "Direct Claim")
        return try await settlePendingReceipt(id: receipt.id)
    }

    /// Transfers a scanned or Bluetooth-received token into the recipient's encrypted on-device vault
    /// AFTER enforcing on-device authentication, then automatically runs a Cashu Mint Swap into fresh
    /// settled satoshis if `autoRedeemECashWhenOnline` is enabled and connectivity is available.
    func receiveAndOptionallyAutoRedeemToken(
        _ token: CashuTokenV4,
        lock: NUT11CheckMetadata?,
        sourceDescription: String,
        requireDeviceAuth: Bool = true,
        preferences: SaltSecurityPreferences = .shared,
        monitor: CashuAutoRedemptionMonitor = .shared
    ) async throws -> (receipt: PendingOfflineCashuReceipt, settledSats: UInt64) {
        if requireDeviceAuth {
            try await BiometricSpendAuthorizer.authorizeIfRequired(
                action: .receiveOrClaim,
                reason: "Authenticate to transfer \(token.totalAmount) sats of eCash onto this device.",
                preferences: preferences
            )
        }

        let receipt = try await importIncomingTokenOffline(
            token,
            lock: lock,
            sourceDescription: sourceDescription
        )

        let canAutoSettle = preferences.autoRedeemECashWhenOnline
            && (monitor.isNetworkOnline || activeEnvironment == .localMock)
        if canAutoSettle {
            do {
                let settled = try await settlePendingReceipt(id: receipt.id)
                let updated = pendingOfflineReceipts.first(where: { $0.id == receipt.id }) ?? receipt
                return (updated, settled)
            } catch {
                if let current = pendingOfflineReceipts.first(where: { $0.id == receipt.id }),
                   case .failed = current.status {
                    throw error
                }
                let updated = pendingOfflineReceipts.first(where: { $0.id == receipt.id }) ?? receipt
                return (updated, 0)
            }
        }

        return (receipt, 0)
    }

    private static func isTransientConnectivityError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return true
        }
        let msg = error.localizedDescription.lowercased()
        let transientTokens = [
            "offline", "timed out", "timeout", "dns", "network",
            "connection refused", "could not connect", "not connected",
            "unreachable", "client error", "reqwest"
        ]
        return transientTokens.contains(where: { msg.contains($0) })
    }

    // MARK: - Recipient-Locked eCash Check Preparation (NUT-10/11 + Timelock Safety)

    /// Prepares a Cashu NFC card or P2P Bluetooth instrument supporting `.selfDevice`,
    /// `.unlockedBearer` ("Salt Cash"), and `.trustedContact`, with optional `SENC` v1
    /// Salt Exchange Security Code encryption and on-device auth BEFORE proofs leave the wallet.
    func prepareECashInstrument(
        recipientMode: CashuNFCRecipientMode,
        amountSats: UInt64,
        memo: String?,
        locktimeHours: Int?,
        securityCode: String? = nil,
        securityCodeProfile: SaltExchangeSecurityCodeCodec.Profile = .standardInteractive,
        allowTestnetHardwareDemo: Bool,
        authAction: SaltAuthAction = .nfcCardWrite,
        requireDeviceAuth: Bool = true,
        requireExplicitRefundKey: Bool = true,
        refundPubkeyOverride: String? = nil
    ) async throws -> CashuMoneyOrderEnvelope {
        guard amountSats > 0 else {
            throw CashuWalletError.invalidTokenOrMint
        }

        let cleanSecurityCode: String?
        if let rawCode = securityCode, !rawCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cleanSecurityCode = try SaltExchangeSecurityCodeCodec.normalizedCode(rawCode)
        } else {
            cleanSecurityCode = nil
        }

        if requireDeviceAuth {
            try await BiometricSpendAuthorizer.authorizeIfRequired(
                action: authAction,
                reason: "Authenticate to release \(amountSats) sats of eCash (\(recipientMode.displayLabel))."
            )
        }

        let mintURL: String
        let targetPubkeyHex: String?
        switch recipientMode {
        case .selfDevice:
            mintURL = Self.normalizeMintURL(activeMintURL)
            if let existing = ownReceivingPubkeyHex, Self.isValidCompressedPubkeyHex(existing) {
                targetPubkeyHex = existing
            } else {
                guard let provisioned = try await ensureSovereignReceivingKeyIfPossible(),
                      Self.isValidCompressedPubkeyHex(provisioned) else {
                    throw CashuWalletError.invalidTokenOrMint
                }
                targetPubkeyHex = provisioned
            }

        case .unlockedBearer:
            mintURL = Self.normalizeMintURL(activeMintURL)
            targetPubkeyHex = nil

        case .trustedContact(let contact):
            mintURL = Self.normalizeMintURL(contact.preferredMintURL ?? activeMintURL)
            targetPubkeyHex = contact.pubkeyHex
        }

        let denominations = NTAG215BudgetCalculator.powerOf2Denominations(for: amountSats)
        let effectiveLocktimeHours = (targetPubkeyHex != nil) ? locktimeHours : nil
        let locktimeUnix: UInt64? = effectiveLocktimeHours.map {
            UInt64(Date().timeIntervalSince1970) + UInt64(max(1, $0) * 3600)
        }

        var refundPubkey: String?
        if targetPubkeyHex != nil {
            if let refundPubkeyOverride {
                refundPubkey = refundPubkeyOverride
            } else {
                refundPubkey = ownReceivingPubkeyHex
                if refundPubkey == nil {
                    refundPubkey = try? await ensureSovereignReceivingKeyIfPossible()
                }
            }
            if locktimeUnix != nil && requireExplicitRefundKey {
                guard let validRefund = refundPubkey, Self.isValidCompressedPubkeyHex(validRefund) else {
                    throw CashuWalletError.timelockMissingRefundKey
                }
                refundPubkey = validRefund
            }

            let cachedPolicy = policy(for: mintURL)
            let capabilities: MintCapabilitySnapshot?
            if let existingCaps = cachedPolicy.capabilities {
                capabilities = existingCaps
            } else if activeEnvironment != .localMock && !allowTestnetHardwareDemo {
                capabilities = try await verifyMintCapabilities(for: mintURL)
            } else {
                capabilities = nil
            }
            if let capabilities, !capabilities.supportsRecipientLockedChecks {
                throw CashuWalletError.mintDoesNotSupportSpendingConditions(mintURL: mintURL)
            }
        }

        let cleanMemo: String? = {
            let trimmed = memo?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }()

        let token: CashuTokenV4
        let isDemo: Bool
        var cdkOpID: String?

        if activeEnvironment == .localMock && totalBalanceSats >= amountSats {
            let proofs: [CashuMintProof]
            if let targetPubkeyHex {
                proofs = try await swapLockedProofsInLocalMock(
                    amountSats: amountSats,
                    denominations: denominations,
                    recipientPubkeyHex: targetPubkeyHex,
                    locktimeUnix: locktimeUnix,
                    refundPubkeyHex: refundPubkey
                )
            } else {
                proofs = try await swapBearerProofsInLocalMock(
                    amountSats: amountSats,
                    denominations: denominations
                )
            }
            token = CashuTokenV4(
                mint: mintURL,
                unit: "sat",
                memo: cleanMemo,
                groups: [CashuKeysetProofGroup(keysetId: proofs.first?.keysetId ?? "009a1f293253e41e", proofs: proofs)]
            )
            isDemo = false
        } else if activeEnvironment != .localMock && totalBalanceSats >= amountSats && isCdkLinked {
            #if SALT_ENABLE_CDK && canImport(Cdk)
            let wallet = try await cdkWallet(for: mintURL)
            let spending: Cdk.SpendingConditions?
            if let targetPubkeyHex {
                let refundKeys = (locktimeUnix != nil && refundPubkey != nil) ? [refundPubkey!.lowercased()] : []
                let conditions = Cdk.Conditions(
                    locktime: locktimeUnix,
                    pubkeys: [],
                    refundKeys: refundKeys,
                    numSigs: 1,
                    sigFlag: 0,
                    numSigsRefund: locktimeUnix != nil ? 1 : nil
                )
                spending = Cdk.SpendingConditions.p2pk(
                    pubkey: targetPubkeyHex.lowercased(),
                    conditions: conditions
                )
            } else {
                spending = nil
            }

            var ownSecretKeys: [Cdk.SecretKey] = []
            if let ownHex = await loadOwnP2PKSecretHex() {
                ownSecretKeys.append(Cdk.SecretKey(hex: ownHex))
            }
            let sendMemo = cleanMemo.map { Cdk.SendMemo(memo: $0, includeMemo: true) }
            let sendOptions = Cdk.SendOptions(
                memo: sendMemo,
                conditions: spending,
                amountSplitTarget: .values(amounts: denominations.map { Cdk.Amount(value: $0) }),
                sendKind: .onlineExact,
                includeFee: false,
                useP2bk: false,
                maxProofs: nil,
                metadata: [:],
                p2pkSigningKeys: ownSecretKeys,
                p2pkLockedProofSendMode: .swap
            )
            let prepared = try await wallet.prepareSend(
                amount: Cdk.Amount(value: amountSats),
                options: sendOptions
            )
            cdkOpID = prepared.operationId()
            let cdkToken = try await prepared.confirm(memo: cleanMemo)
            let encodedV4 = cdkToken.encode()
            token = try CashuTokenV4Codec.decodeTokenString(encodedV4)
            await refreshCdkBalanceSilently(for: mintURL)
            isDemo = false
            #else
            throw CashuWalletError.cdkNotLinkedForLiveMintSwap
            #endif
        } else if allowTestnetHardwareDemo && (activeEnvironment.isZeroValueTestEnvironment || SaltBackendConfig.networkEnvironment == .testnet) {
            let demoProofs = denominations.map { denom -> CashuMintProof in
                let nonce = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).saltHexString
                let secret: String
                if let targetPubkeyHex {
                    secret = CashuNUT11Helper.buildP2PKSecretJSON(
                        nonce: nonce,
                        recipientPubkeyHex: targetPubkeyHex,
                        locktimeUnix: locktimeUnix,
                        refundPubkeyHex: refundPubkey
                    )
                } else {
                    secret = "salt_bearer_demo_\(nonce)_\(denom)"
                }
                let demoC = "02" + SHA256.hash(data: Data((secret + ":\(denom)").utf8))
                    .map { String(format: "%02x", $0) }
                    .joined()
                return CashuMintProof(
                    amount: denom,
                    keysetId: "009a1f293253e41e",
                    secret: secret,
                    cHex: demoC,
                    witness: nil,
                    dleq: nil
                )
            }
            token = CashuTokenV4(
                mint: mintURL,
                unit: "sat",
                memo: "TESTNET HARDWARE DEMO",
                groups: [CashuKeysetProofGroup(keysetId: "009a1f293253e41e", proofs: demoProofs)]
            )
            isDemo = true
        } else if !isCdkLinked {
            throw CashuWalletError.cdkNotLinkedForLiveMintSwap
        } else {
            throw CashuWalletError.insufficientSpendableProofs(
                availableSats: totalBalanceSats,
                requestedSats: amountSats
            )
        }

        let checkId = UUID()
        let baseURL = CashuMoneyOrderCodec.buildUniversalLink(checkId: nil)
        let isCodeProtected = (cleanSecurityCode != nil)
        let strategy = NTAG215BudgetCalculator.evaluateStorageStrategy(
            for: token,
            record1URL: baseURL,
            securityCodeProtected: isCodeProtected
        )
        let tokenString = CashuTokenV4Codec.encodeTokenString(token)
        let firstLock = token.allProofs.compactMap { CashuNUT11Helper.parseP2PKSecret($0.secret) }.first

        switch strategy {
        case .inlineNTAG215:
            let cbor = CashuTokenV4Codec.encodeRawCBOR(token)
            let finalData: Data
            let finalMime: String
            if let cleanSecurityCode {
                finalData = try SaltExchangeSecurityCodeCodec.encrypt(
                    cbor,
                    code: cleanSecurityCode,
                    profile: securityCodeProfile
                )
                finalMime = SaltExchangeSecurityCodeCodec.nfcEncryptedMimeType
            } else {
                finalData = cbor
                finalMime = NTAG215BudgetCalculator.v4MimeType
            }
            return CashuMoneyOrderEnvelope(
                checkId: checkId,
                universalLinkURL: baseURL,
                record2MimeType: finalMime,
                record2Data: finalData,
                lockMetadata: firstLock,
                strategy: strategy,
                isTestnetSandboxDemo: isDemo,
                cdkOperationId: cdkOpID,
                encodedTokenString: tokenString,
                isSecurityCodeProtected: isCodeProtected,
                recipientModeLabel: recipientMode.displayLabel
            )

        case .encryptedRelayOverflow:
            let innerPayload: Data
            if let cleanSecurityCode {
                innerPayload = try SaltExchangeSecurityCodeCodec.encrypt(
                    Data(tokenString.utf8),
                    code: cleanSecurityCode,
                    profile: securityCodeProfile
                )
            } else {
                innerPayload = Data(tokenString.utf8)
            }
            let sealedCiphertext = try await HybridPQVault.shared.exportXWingEncryptedPayload(
                innerPayload,
                recipientPublicKeyData: nil
            )
            if SaltBackendConfig.isConfigured && !isDemo && activeEnvironment != .localMock {
                let req = EncryptedCheckUploadRequest(
                    checkId: checkId.uuidString.lowercased(),
                    recipientPubkeyHex: targetPubkeyHex ?? "bearer",
                    mintURL: mintURL,
                    unit: "sat",
                    amount: amountSats,
                    ciphertextB64: sealedCiphertext.base64EncodedString(),
                    locktimeUnix: locktimeUnix
                )
                let bodyData = try JSONEncoder().encode(req)
                let intent = await IdempotentOutboxStore.shared.createIntent(
                    endpoint: "/v1/checks",
                    body: bodyData,
                    rail: "eCash",
                    summaryTitle: "eCash Check • \(amountSats) sats for \(recipientMode.displayLabel)"
                )
                let _: EncryptedCheckUploadResponse = try await SaltBackendClient.shared.executeIdempotentIntent(
                    intent,
                    responseType: EncryptedCheckUploadResponse.self
                )
            }

            let pointerURL = CashuMoneyOrderCodec.buildUniversalLink(checkId: checkId)
            let pointerData = Data(checkId.uuidString.lowercased().utf8)
            return CashuMoneyOrderEnvelope(
                checkId: checkId,
                universalLinkURL: pointerURL,
                record2MimeType: NTAG215BudgetCalculator.overflowPointerMimeType,
                record2Data: pointerData,
                lockMetadata: firstLock,
                strategy: strategy,
                isTestnetSandboxDemo: isDemo,
                cdkOperationId: cdkOpID,
                encodedTokenString: tokenString,
                isSecurityCodeProtected: isCodeProtected,
                recipientModeLabel: recipientMode.displayLabel
            )
        }
    }

    func prepareLockedECashCheck(
        contact: TrustedContact,
        amountSats: UInt64,
        memo: String?,
        locktimeHours: Int?,
        allowTestnetHardwareDemo: Bool,
        requireExplicitRefundKey: Bool = true,
        refundPubkeyOverride: String? = nil,
        requireDeviceAuth: Bool = false
    ) async throws -> CashuMoneyOrderEnvelope {
        try await prepareECashInstrument(
            recipientMode: .trustedContact(contact),
            amountSats: amountSats,
            memo: memo,
            locktimeHours: locktimeHours,
            securityCode: nil,
            allowTestnetHardwareDemo: allowTestnetHardwareDemo,
            authAction: .nfcCardWrite,
            requireDeviceAuth: requireDeviceAuth,
            requireExplicitRefundKey: requireExplicitRefundKey,
            refundPubkeyOverride: refundPubkeyOverride
        )
    }

    /// Reclaims funds from an interrupted NFC write recorded in `NFCTransactionJournal`
    /// via `Cdk.Wallet.revokeSend(operationId:)` (live mints) or deterministic mock reclaim.
    @discardableResult
    func recoverInterruptedNFCWrite(
        entry: NFCWriteJournalEntry,
        journal: NFCTransactionJournal = .shared
    ) async throws -> UInt64 {
        if activeEnvironment == .localMock {
            let decoded = try CashuTokenV4Codec.decodeTokenString(entry.encodedToken)
            let incomingSecrets = Set(decoded.allProofs.map(\.secret))
            guard mockSpentSecrets.isDisjoint(with: incomingSecrets) else {
                _ = await journal.updateState(id: entry.id, state: .abandoned, error: "Proofs already redeemed on mint.")
                throw CashuWalletError.proofsAlreadySpent
            }
            mockSpentSecrets.formUnion(incomingSecrets)
            await persistMockSpentSecrets()

            let reclaimedProofs = NTAG215BudgetCalculator.powerOf2Denominations(for: decoded.totalAmount).map { denom -> CashuMintProof in
                let secret = "mock_reclaimed_\(UUID().uuidString.lowercased())_\(denom)"
                let cHex = "02" + SHA256.hash(data: Data(secret.utf8)).map { String(format: "%02x", $0) }.joined()
                return CashuMintProof(amount: denom, keysetId: "009a1f293253e41e", secret: secret, cHex: cHex)
            }
            storedProofs.append(contentsOf: reclaimedProofs)
            try await persistProofs()
            _ = await journal.updateState(id: entry.id, state: .reclaimedToWallet)
            statusMessage = "Reclaimed \(decoded.totalAmount) sats from interrupted NFC write."
            return decoded.totalAmount
        }

        #if SALT_ENABLE_CDK && canImport(Cdk)
        if let opId = entry.cdkOperationId {
            let wallet = try await cdkWallet(for: entry.mintURL)
            let reclaimed = try await wallet.revokeSend(operationId: opId)
            await refreshCdkBalanceSilently(for: entry.mintURL)
            _ = await journal.updateState(id: entry.id, state: .reclaimedToWallet)
            statusMessage = "Revoked interrupted send and reclaimed \(reclaimed.value) sats."
            return reclaimed.value
        }
        #endif

        throw CashuWalletError.cdkOperationFailed("No revocable CDK operation ID recorded for this NFC journal entry.")
    }

    func fetchOverflowCheck(checkId: UUID) async throws -> RemoteEncryptedCheckRecord {
        try await SaltBackendClient.shared.fetchGET(
            path: "/v1/checks/\(checkId.uuidString.lowercased())",
            responseType: RemoteEncryptedCheckRecord.self
        )
    }

    /// Queries the Mint's NUT-07 `/v1/checkstate` endpoint directly over HTTPS (`URLSession`).
    func checkProofSpentStatesOnline(mintURL: String, ySecrets: [String]) async throws -> [String: String] {
        guard let url = URL(string: "\(mintURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/v1/checkstate") else {
            throw CashuWalletError.invalidTokenOrMint
        }
        struct CheckReq: Encodable { let Ys: [String] }
        struct CheckStateEntry: Decodable { let Y: String; let state: String }
        struct CheckResp: Decodable { let states: [CheckStateEntry] }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(CheckReq(Ys: ySecrets))

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw CashuWalletError.invalidTokenOrMint
        }
        let decoded = try JSONDecoder().decode(CheckResp.self, from: data)
        return Dictionary(decoded.states.map { ($0.Y, $0.state) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: - Internal Helpers & NUT-13 Metadata Export

    private func enforceExposureCap(incomingSats: UInt64, mintURL: String) throws {
        let mintPolicy = policy(for: mintURL)
        let projected = totalBalanceSats &+ incomingSats
        if projected > mintPolicy.maxExposureSats {
            throw CashuWalletError.mintExposureCapExceeded(
                currentSats: totalBalanceSats,
                incomingSats: incomingSats,
                capSats: mintPolicy.maxExposureSats
            )
        }
    }

    private func swapBearerProofsInLocalMock(
        amountSats: UInt64,
        denominations: [UInt64]
    ) async throws -> [CashuMintProof] {
        guard totalBalanceSats >= amountSats else {
            throw CashuWalletError.insufficientSpendableProofs(
                availableSats: totalBalanceSats,
                requestedSats: amountSats
            )
        }

        let sorted = storedProofs.sorted { $0.amount > $1.amount }
        var consumedSecrets = Set<String>()
        var consumedTotal: UInt64 = 0
        for p in sorted {
            if consumedTotal >= amountSats { break }
            consumedSecrets.insert(p.secret)
            consumedTotal += p.amount
        }

        storedProofs.removeAll { consumedSecrets.contains($0.secret) }
        mockSpentSecrets.formUnion(consumedSecrets)
        await persistMockSpentSecrets()

        let change = consumedTotal - amountSats
        if change > 0 {
            let changeProofs = NTAG215BudgetCalculator.powerOf2Denominations(for: change).map { denom -> CashuMintProof in
                let secret = "mock_change_\(UUID().uuidString.lowercased())_\(denom)"
                let cHex = "02" + SHA256.hash(data: Data(secret.utf8)).map { String(format: "%02x", $0) }.joined()
                return CashuMintProof(amount: denom, keysetId: "009a1f293253e41e", secret: secret, cHex: cHex)
            }
            storedProofs.append(contentsOf: changeProofs)
        }
        try await persistProofs()

        return denominations.map { denom in
            let nonce = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).saltHexString
            let secret = "salt_cash_bearer_\(nonce)_\(denom)"
            let cHex = "02" + SHA256.hash(data: Data((secret + ":\(denom)").utf8))
                .map { String(format: "%02x", $0) }
                .joined()
            return CashuMintProof(
                amount: denom,
                keysetId: "009a1f293253e41e",
                secret: secret,
                cHex: cHex,
                witness: nil,
                dleq: nil
            )
        }
    }

    private func swapLockedProofsInLocalMock(
        amountSats: UInt64,
        denominations: [UInt64],
        recipientPubkeyHex: String,
        locktimeUnix: UInt64?,
        refundPubkeyHex: String?
    ) async throws -> [CashuMintProof] {
        guard totalBalanceSats >= amountSats else {
            throw CashuWalletError.insufficientSpendableProofs(
                availableSats: totalBalanceSats,
                requestedSats: amountSats
            )
        }

        // Consume enough proofs to cover `amountSats` and return exact change to local vault
        let sorted = storedProofs.sorted { $0.amount > $1.amount }
        var consumedSecrets = Set<String>()
        var consumedTotal: UInt64 = 0
        for p in sorted {
            if consumedTotal >= amountSats { break }
            consumedSecrets.insert(p.secret)
            consumedTotal += p.amount
        }

        storedProofs.removeAll { consumedSecrets.contains($0.secret) }
        mockSpentSecrets.formUnion(consumedSecrets)
        await persistMockSpentSecrets()

        let change = consumedTotal - amountSats
        if change > 0 {
            let changeProofs = NTAG215BudgetCalculator.powerOf2Denominations(for: change).map { denom -> CashuMintProof in
                let secret = "mock_change_\(UUID().uuidString.lowercased())_\(denom)"
                let cHex = "02" + SHA256.hash(data: Data(secret.utf8)).map { String(format: "%02x", $0) }.joined()
                return CashuMintProof(amount: denom, keysetId: "009a1f293253e41e", secret: secret, cHex: cHex)
            }
            storedProofs.append(contentsOf: changeProofs)
        }
        try await persistProofs()

        return denominations.map { denom in
            let nonce = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).saltHexString
            let p2pkSecret = CashuNUT11Helper.buildP2PKSecretJSON(
                nonce: nonce,
                recipientPubkeyHex: recipientPubkeyHex,
                locktimeUnix: locktimeUnix,
                refundPubkeyHex: refundPubkeyHex
            )
            let cHex = "02" + SHA256.hash(data: Data((p2pkSecret + ":\(denom)").utf8))
                .map { String(format: "%02x", $0) }
                .joined()
            return CashuMintProof(
                amount: denom,
                keysetId: "009a1f293253e41e",
                secret: p2pkSecret,
                cHex: cHex,
                witness: nil,
                dleq: nil
            )
        }
    }

    nonisolated static let mintCustodialRiskDisclosure = "Cashu mints are custodial issuers. Your recovery phrase and NUT-13 counters can only restore eCash if the mint remains online and honors redemptions. Preserve mint URLs and withdraw large balances to self-custodial Bitcoin."

    func exportNUT13RecoveryMetadata() -> CashuNUT13RecoveryMetadata {
        var counters: [String: UInt32] = [:]
        for proof in storedProofs {
            counters[proof.keysetId, default: 0] += 1
        }
        let knownMints = Array(Set(([activeMintURL] + Array(mintPolicies.keys)).filter { !$0.isEmpty })).sorted()
        return CashuNUT13RecoveryMetadata(
            mintURLs: knownMints,
            keysetCounters: counters,
            trackedProofCount: storedProofs.count,
            trackedBalanceSats: totalBalanceSats,
            custodialRiskNotice: Self.mintCustodialRiskDisclosure
        )
    }

    func restoreMintMetadata(from metadata: CashuNUT13RecoveryMetadata) {
        if let firstMint = metadata.mintURLs.first, !firstMint.isEmpty {
            activeMintURL = Self.normalizeMintURL(firstMint)
        }
        statusMessage = "Restored Cashu mint metadata (\(metadata.mintURLs.first ?? activeMintURL)). Note: Mint balances remain custodial."
    }

    private static func normalizeMintURL(_ url: String) -> String {
        url.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    static func isValidCompressedPubkeyHex(_ hex: String) -> Bool {
        let lower = hex.lowercased()
        guard lower.count == 66, (lower.hasPrefix("02") || lower.hasPrefix("03")) else { return false }
        return lower.allSatisfy { $0.isHexDigit }
    }

    private func persistProofs() async throws {
        let url = storageURL(Self.proofFileName)
        let sealed = try await HybridPQVault.shared.sealCodable(storedProofs, context: Self.vaultContext)
        try sealed.write(to: url, options: [.atomic, .completeFileProtection])
    }

    private func persistReceipts() async {
        let url = storageURL(Self.receiptsFileName)
        if let sealed = try? await HybridPQVault.shared.sealCodable(pendingOfflineReceipts, context: Self.receiptsContext) {
            try? sealed.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    private func persistPolicies() async {
        let url = storageURL(Self.policiesFileName)
        if let sealed = try? await HybridPQVault.shared.sealCodable(mintPolicies, context: Self.policiesContext) {
            try? sealed.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    private func persistMockSpentSecrets() async {
        let url = storageURL(Self.spentSecretsFileName)
        if let sealed = try? await HybridPQVault.shared.sealCodable(Array(mockSpentSecrets), context: Self.mockSpentContext) {
            try? sealed.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    private func environmentDirectory() -> URL {
        let root: URL
        if let customStorageRoot {
            root = customStorageRoot
        } else {
            root = SaltSecretHygiene.ensureExcludedFromBackupDirectory()
                .appendingPathComponent("Cashu", isDirectory: true)
        }
        var envDir = root.appendingPathComponent(activeEnvironment.storageNamespace, isDirectory: true)
        try? FileManager.default.createDirectory(at: envDir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? envDir.setResourceValues(values)
        return envDir
    }

    private func storageURL(_ fileName: String) -> URL {
        environmentDirectory().appendingPathComponent(fileName)
    }
}

extension CashuWalletService: ECashAutoRedemptionTarget {}
