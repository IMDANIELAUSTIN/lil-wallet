//
//  MultiAddressNFCCardCodec.swift
//  Salt
//
//  Compact binary + Base64URL Universal Link codec for Multi-Address NTAG215 (504B)
//  Tap-to-Pay Cards holding Bitcoin, Ethereum, Base USDC, Cashu eCash, and forward-compatible
//  slots for Polygon ($MATIC), Solana ($SOL), and XRP ($XRP).
//

import Foundation

enum SaltCardSupportedNetwork: UInt16, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case bitcoin = 1        // bit 0
    case ethereum = 2       // bit 1
    case baseUSDC = 4       // bit 2 (Base Network USDC via Circle Unified Balance / Paymaster)
    case cashuECash = 8     // bit 3
    case polygonMatic = 16  // bit 4 (card storage ready; broadcast upcoming)
    case solana = 32        // bit 5 (card storage ready; broadcast upcoming)
    case xrp = 64           // bit 6 (card storage ready; broadcast upcoming)

    var id: UInt16 { rawValue }

    var displayName: String {
        switch self {
        case .bitcoin: return "Bitcoin"
        case .ethereum: return "Ethereum"
        case .baseUSDC: return "Base (USDC)"
        case .cashuECash: return "Cashu eCash"
        case .polygonMatic: return "Polygon ($MATIC)"
        case .solana: return "Solana ($SOL)"
        case .xrp: return "XRP ($XRP)"
        }
    }

    var shortBadge: String {
        switch self {
        case .bitcoin: return "BTC"
        case .ethereum: return "ETH"
        case .baseUSDC: return "Base USDC"
        case .cashuECash: return "eCash"
        case .polygonMatic: return "MATIC"
        case .solana: return "SOL"
        case .xrp: return "XRP"
        }
    }

    var symbolImage: String {
        switch self {
        case .bitcoin: return "bitcoinsign.circle.fill"
        case .ethereum: return "diamond.fill"
        case .baseUSDC: return "dollarsign.circle.fill"
        case .cashuECash: return "banknote.fill"
        case .polygonMatic: return "hexagon.fill"
        case .solana: return "sparkles"
        case .xrp: return "xmark.circle.fill"
        }
    }

    var isBroadcastSupportedToday: Bool {
        switch self {
        case .bitcoin, .ethereum, .baseUSDC, .cashuECash:
            return true
        case .polygonMatic, .solana, .xrp:
            return false
        }
    }

    var usesSharedEVMAddress: Bool {
        self == .ethereum || self == .baseUSDC || self == .polygonMatic
    }
}

struct MultiAddressPayCardPayload: Identifiable, Equatable, Hashable, Sendable {
    var id: Int { hashValue }
    static let currentVersion: UInt8 = 1
    static let maxLabelUTF8Bytes = 24

    var label: String
    var enabledNetworks: Set<SaltCardSupportedNetwork>
    var bitcoinAddress: String?
    var evmAddress: String?
    var cashuMintURL: String?
    var cashuP2PKPubkeyHex: String?
    var solanaAddress: String?
    var xrpAddress: String?
    var xrpDestinationTag: UInt32?

    var orderedNetworks: [SaltCardSupportedNetwork] {
        SaltCardSupportedNetwork.allCases.filter { enabledNetworks.contains($0) }
    }

    func recipientAddress(for network: SaltCardSupportedNetwork) -> String? {
        switch network {
        case .bitcoin: return bitcoinAddress
        case .ethereum, .baseUSDC, .polygonMatic: return evmAddress
        case .cashuECash: return cashuP2PKPubkeyHex ?? cashuMintURL
        case .solana: return solanaAddress
        case .xrp: return xrpAddress
        }
    }
}

enum MultiAddressCardCodecError: LocalizedError, Sendable {
    case noSupportedNetworksEnabled
    case invalidAddress(String)
    case payloadTooLargeForNTAG215(actualBytes: Int, limitBytes: Int)
    case malformedBinaryOrURL

    var errorDescription: String? {
        switch self {
        case .noSupportedNetworksEnabled:
            return "Select at least one network with a valid receive address before writing the card."
        case .invalidAddress(let detail):
            return detail
        case .payloadTooLargeForNTAG215(let actual, let limit):
            return "Card URI (\(actual) bytes) exceeds NTAG215 NDEF limit (\(limit) bytes). Shorten the label or remove unused chains."
        case .malformedBinaryOrURL:
            return "Unable to decode Salt Multi-Address NFC card payload."
        }
    }
}

enum MultiAddressNFCCardCodec {
    private static let hasXRPDestTagBit: UInt16 = 0x8000
    static let payBaseURL = "https://\(SaltBackendConfig.defaultUniversalLinkHost)/pay"

    static func encodeBinary(_ payload: MultiAddressPayCardPayload) throws -> Data {
        guard !payload.enabledNetworks.isEmpty else {
            throw MultiAddressCardCodecError.noSupportedNetworksEnabled
        }

        var flags: UInt16 = payload.enabledNetworks.reduce(0) { $0 | $1.rawValue }
        if payload.enabledNetworks.contains(.xrp), payload.xrpDestinationTag != nil {
            flags |= hasXRPDestTagBit
        }

        var out = Data()
        out.append(MultiAddressPayCardPayload.currentVersion)
        var beFlags = flags.bigEndian
        withUnsafeBytes(of: &beFlags) { out.append(contentsOf: $0) }

        let labelData = Data(payload.label.trimmingCharacters(in: .whitespacesAndNewlines).utf8.prefix(MultiAddressPayCardPayload.maxLabelUTF8Bytes))
        out.append(UInt8(labelData.count))
        out.append(labelData)

        // 1. Bitcoin address
        if payload.enabledNetworks.contains(.bitcoin) {
            let btc = (payload.bitcoinAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !btc.isEmpty, btc.utf8.count <= 255 else {
                throw MultiAddressCardCodecError.invalidAddress("Enter a valid Bitcoin receive address.")
            }
            let btcData = Data(btc.utf8)
            out.append(UInt8(btcData.count))
            out.append(btcData)
        }

        // 2. Shared 20-byte EVM address (covers Ethereum, Base USDC, and Polygon $MATIC)
        if payload.enabledNetworks.contains(where: \.usesSharedEVMAddress) {
            let rawEVM = (payload.evmAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let stripped = rawEVM.lowercased().hasPrefix("0x") ? String(rawEVM.dropFirst(2)) : rawEVM
            guard stripped.count == 40, let evmBytes = Data(saltHexString: stripped), evmBytes.count == 20 else {
                throw MultiAddressCardCodecError.invalidAddress("Enter a valid 0x40-character EVM address for Ethereum / Base / Polygon.")
            }
            out.append(evmBytes)
        }

        // 3. Cashu eCash Mint (+ optional compressed 33-byte P2PK key)
        if payload.enabledNetworks.contains(.cashuECash) {
            var mint = (payload.cashuMintURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if mint.lowercased().hasPrefix("https://") {
                mint = String(mint.dropFirst("https://".count))
            }
            let mintData = Data(mint.utf8)
            guard !mintData.isEmpty, mintData.count <= 255 else {
                throw MultiAddressCardCodecError.invalidAddress("Enter a valid Cashu Mint URL.")
            }
            out.append(UInt8(mintData.count))
            out.append(mintData)

            if let rawP2PK = payload.cashuP2PKPubkeyHex?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawP2PK.isEmpty {
                guard let normalized = ContactKeyParser.normalizeSecp256k1CompressedHex(rawP2PK),
                      let keyBytes = Data(saltHexString: normalized),
                      keyBytes.count == 33 else {
                    throw MultiAddressCardCodecError.invalidAddress("Invalid Cashu P2PK public key.")
                }
                out.append(1)
                out.append(keyBytes)
            } else {
                out.append(0)
            }
        }

        // 4. Optional Solana address
        if payload.enabledNetworks.contains(.solana) {
            let sol = (payload.solanaAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let solData = Data(sol.utf8)
            guard solData.count >= 24 && solData.count <= 64 else {
                throw MultiAddressCardCodecError.invalidAddress("Enter a valid Solana Base58 address.")
            }
            out.append(UInt8(solData.count))
            out.append(solData)
        }

        // 5. Optional XRP address (+ optional 4-byte destination tag)
        if payload.enabledNetworks.contains(.xrp) {
            let xrp = (payload.xrpAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let xrpData = Data(xrp.utf8)
            guard xrpData.count >= 24 && xrpData.count <= 64 else {
                throw MultiAddressCardCodecError.invalidAddress("Enter a valid XRP Classic address (r...).")
            }
            out.append(UInt8(xrpData.count))
            out.append(xrpData)
            if let tag = payload.xrpDestinationTag {
                var beTag = tag.bigEndian
                withUnsafeBytes(of: &beTag) { out.append(contentsOf: $0) }
            }
        }

        return out
    }

    static func encodeUniversalLink(_ payload: MultiAddressPayCardPayload) throws -> String {
        let binary = try encodeBinary(payload)
        let b64 = CashuTokenV4Codec.base64URLEncode(binary)
        let fullURL = "\(payBaseURL)?d=\(b64)"
        let totalNDEF = estimateRecord1NDEFBytes(urlString: fullURL)
        guard totalNDEF <= NTAG215BudgetCalculator.safeNDEFPayloadCeilingBytes else {
            throw MultiAddressCardCodecError.payloadTooLargeForNTAG215(
                actualBytes: totalNDEF,
                limitBytes: NTAG215BudgetCalculator.safeNDEFPayloadCeilingBytes
            )
        }
        return fullURL
    }

    static func estimateRecord1NDEFBytes(urlString: String) -> Int {
        let stripped = urlString.hasPrefix("https://")
            ? String(urlString.dropFirst("https://".count))
            : urlString
        // Record 1 framing (5B) + URI body + NDEF Type 2 TLV wrapper (3-5B)
        let recordBytes = 5 + stripped.utf8.count
        return recordBytes + (recordBytes < 255 ? 3 : 5)
    }

    static func decodeUniversalLink(_ url: URL) -> MultiAddressPayCardPayload? {
        let pathLower = url.path.lowercased()
        let isPayCardPath = pathLower == "/pay" || pathLower == "/p" || url.host?.lowercased() == "pay"
        guard isPayCardPath,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let dParam = components.queryItems?.first(where: { $0.name == "d" })?.value,
              let rawBinary = CashuTokenV4Codec.base64URLDecode(dParam) else {
            return nil
        }
        return try? decodeBinary(rawBinary)
    }

    static func decodeBinary(_ data: Data) throws -> MultiAddressPayCardPayload {
        let bytes = [UInt8](data)
        var idx = 0

        func readByte() throws -> UInt8 {
            guard idx < bytes.count else { throw MultiAddressCardCodecError.malformedBinaryOrURL }
            defer { idx += 1 }
            return bytes[idx]
        }

        func readSlice(_ count: Int) throws -> Data {
            guard count >= 0, idx + count <= bytes.count else { throw MultiAddressCardCodecError.malformedBinaryOrURL }
            let slice = bytes[idx..<(idx + count)]
            idx += count
            return Data(slice)
        }

        let version = try readByte()
        guard version == MultiAddressPayCardPayload.currentVersion else {
            throw MultiAddressCardCodecError.malformedBinaryOrURL
        }

        let f0 = UInt16(try readByte())
        let f1 = UInt16(try readByte())
        let flags = (f0 << 8) | f1
        let hasXRPTag = (flags & hasXRPDestTagBit) != 0

        var enabled: Set<SaltCardSupportedNetwork> = []
        for net in SaltCardSupportedNetwork.allCases where (flags & net.rawValue) != 0 {
            enabled.insert(net)
        }
        guard !enabled.isEmpty else {
            throw MultiAddressCardCodecError.malformedBinaryOrURL
        }

        let labelLen = Int(try readByte())
        guard let label = String(data: try readSlice(labelLen), encoding: .utf8) else {
            throw MultiAddressCardCodecError.malformedBinaryOrURL
        }

        var btcAddress: String?
        if enabled.contains(.bitcoin) {
            let len = Int(try readByte())
            btcAddress = String(data: try readSlice(len), encoding: .utf8)
        }

        var evmAddress: String?
        if enabled.contains(where: \.usesSharedEVMAddress) {
            let evmData = try readSlice(20)
            evmAddress = "0x" + evmData.saltHexString
        }

        var cashuMintURL: String?
        var cashuP2PK: String?
        if enabled.contains(.cashuECash) {
            let mintLen = Int(try readByte())
            if let mintHost = String(data: try readSlice(mintLen), encoding: .utf8) {
                cashuMintURL = mintHost.contains("://") ? mintHost : "https://\(mintHost)"
            }
            let hasP2PK = try readByte()
            if hasP2PK == 1 {
                cashuP2PK = try readSlice(33).saltHexString
            }
        }

        var solAddress: String?
        if enabled.contains(.solana) {
            let len = Int(try readByte())
            solAddress = String(data: try readSlice(len), encoding: .utf8)
        }

        var xrpAddress: String?
        var xrpTag: UInt32?
        if enabled.contains(.xrp) {
            let len = Int(try readByte())
            xrpAddress = String(data: try readSlice(len), encoding: .utf8)
            if hasXRPTag {
                let t = try readSlice(4)
                xrpTag = t.reduce(0) { ($0 << 8) | UInt32($1) }
            }
        }

        return MultiAddressPayCardPayload(
            label: label,
            enabledNetworks: enabled,
            bitcoinAddress: btcAddress,
            evmAddress: evmAddress,
            cashuMintURL: cashuMintURL,
            cashuP2PKPubkeyHex: cashuP2PK,
            solanaAddress: solAddress,
            xrpAddress: xrpAddress,
            xrpDestinationTag: xrpTag
        )
    }
}
