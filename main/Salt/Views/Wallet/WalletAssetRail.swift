//
//  WalletAssetRail.swift
//  Salt
//
//  Shared asset rail switcher, QR generator, and payload parser for Home detent sheets.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
import CoreImage.CIFilterBuiltins
#endif

/// Payment asset rails selectable inside the Home detent sheets.
enum WalletAssetRail: String, CaseIterable, Identifiable, Codable, Sendable {
    case bitcoin = "Bitcoin"
    case ethereum = "Ethereum"
    case ecash = "eCash"

    var id: String { rawValue }
}

/// Segmented control styled identically to `ScanQRView` for switching between Bitcoin, Ethereum, and eCash.
struct WalletAssetSegmentedPicker: View {
    @Binding var selectedAsset: WalletAssetRail

    var body: some View {
        Picker("Asset", selection: $selectedAsset) {
            ForEach(WalletAssetRail.allCases) { asset in
                Text(asset.rawValue).tag(asset)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 24)
        .onChange(of: selectedAsset) { _, _ in
            OrchardMotion.HapticStyle.selection.fire()
        }
    }
}

#if canImport(UIKit)
enum QRCodeImageGenerator {
    static func generate(from string: String, scale: CGFloat = 10) -> UIImage? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(trimmed.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaledImage = outputImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = SharedQRContext.context.createCGImage(scaledImage, from: scaledImage.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
#endif

/// Parsed payment/address payload decoded from a QR code, pasted string, or NFC NDEF tag.
struct DecodedPaymentPayload: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case ethereumAddress(address: String, amountWei: String?, chainID: Int?)
        case ethereumENS(name: String)
        case walletConnect(uri: String)
        case bitcoinAddress(address: String, amountBTC: String?)
        case lightningInvoice(invoice: String)
        case cashuToken(token: String)
        case cashuEncryptedEnvelope(envelopeData: Data)
        case cashuPaymentRequest(request: String)
        case cashuMoneyOrderURL(url: String, checkId: UUID?)
        case saltMultiAddressPayCard(MultiAddressPayCardPayload)
    }

    let rawPayload: String
    let kind: Kind

    var suggestedRail: WalletAssetRail {
        switch kind {
        case .ethereumAddress, .ethereumENS, .walletConnect:
            return .ethereum
        case .bitcoinAddress, .lightningInvoice:
            return .bitcoin
        case .cashuToken, .cashuEncryptedEnvelope, .cashuPaymentRequest, .cashuMoneyOrderURL:
            return .ecash
        case .saltMultiAddressPayCard(let card):
            if card.enabledNetworks.contains(.bitcoin) && !card.enabledNetworks.contains(.ethereum) && !card.enabledNetworks.contains(.baseUSDC) {
                return .bitcoin
            }
            if card.enabledNetworks.contains(.ethereum) || card.enabledNetworks.contains(.baseUSDC) {
                return .ethereum
            }
            return .ecash
        }
    }

    var title: String {
        switch kind {
        case .ethereumAddress:
            return "Ethereum Address"
        case .ethereumENS:
            return "ENS Name"
        case .walletConnect:
            return "WalletConnect"
        case .bitcoinAddress:
            return "Bitcoin Address"
        case .lightningInvoice:
            return "Lightning Invoice"
        case .cashuToken:
            return "Cashu eCash Token"
        case .cashuEncryptedEnvelope:
            return "Protected Salt eCash Card"
        case .cashuPaymentRequest:
            return "Cashu Payment Request"
        case .cashuMoneyOrderURL:
            return "Salt eCash Money Order"
        case .saltMultiAddressPayCard(let card):
            return card.label.isEmpty ? "Salt Pay Card" : card.label
        }
    }

    var primaryDisplayValue: String {
        switch kind {
        case .ethereumAddress(let address, _, _):
            return address
        case .ethereumENS(let name):
            return name
        case .walletConnect(let uri):
            return uri
        case .bitcoinAddress(let address, _):
            return address
        case .lightningInvoice(let invoice):
            return invoice
        case .cashuToken(let token):
            return token
        case .cashuEncryptedEnvelope(let data):
            return "Salt Security Code Protected (\(data.count)B)"
        case .cashuPaymentRequest(let request):
            return request
        case .cashuMoneyOrderURL(let url, _):
            return url
        case .saltMultiAddressPayCard(let card):
            return card.orderedNetworks.map(\.shortBadge).joined(separator: " · ")
        }
    }

    var detailLine: String? {
        switch kind {
        case .ethereumAddress(_, let amountWei, let chainID):
            var parts: [String] = []
            if let amountWei, let ethFormatted = EthereumRequestBuilder.formatWeiAsETH(amountWei) {
                parts.append("\(ethFormatted) ETH")
            }
            if let chainID {
                parts.append("Chain ID \(chainID)")
            }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .bitcoinAddress(_, let amountBTC):
            return amountBTC.map { "\($0) BTC" }
        case .cashuEncryptedEnvelope:
            return "Requires sender's Salt Exchange Security Code to unlock"
        case .cashuMoneyOrderURL(_, let checkId):
            return checkId.map { "Encrypted Check #\($0.uuidString.prefix(8))" } ?? "Tap NTAG215 card to sweep"
        default:
            return nil
        }
    }

    var openURL: URL? {
        switch kind {
        case .ethereumAddress(let address, let amountWei, let chainID):
            var target = "ethereum:\(address)"
            if let chainID {
                target += "@\(chainID)"
            }
            if let amountWei {
                target += "?value=\(amountWei)"
            }
            return URL(string: target)
        case .walletConnect(let uri):
            return URL(string: uri)
        case .bitcoinAddress(let address, let amountBTC):
            if let amountBTC {
                return URL(string: "bitcoin:\(address)?amount=\(amountBTC)")
            }
            return URL(string: "bitcoin:\(address)")
        case .lightningInvoice(let invoice):
            return URL(string: "lightning:\(invoice)")
        case .ethereumENS, .cashuToken, .cashuEncryptedEnvelope, .cashuPaymentRequest, .saltMultiAddressPayCard:
            return nil
        case .cashuMoneyOrderURL(let url, _):
            return URL(string: url)
        }
    }

    var watchableEthereumAddress: String? {
        switch kind {
        case .ethereumAddress(let address, _, _):
            return address
        case .ethereumENS(let name):
            return name
        default:
            return nil
        }
    }
}

enum WalletQRPayloadParser {
    static func parse(_ input: String) -> DecodedPaymentPayload? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lowered = trimmed.lowercased()

        // 1. Salt Security-Code Encrypted eCash Envelopes & Cashu eCash tokens
        if let sealedEnvelope = SaltExchangeSecurityCodeCodec.decodeTransportString(trimmed) {
            return DecodedPaymentPayload(rawPayload: trimmed, kind: .cashuEncryptedEnvelope(envelopeData: sealedEnvelope))
        }
        if lowered.hasPrefix("cashu:") {
            let token = String(trimmed.dropFirst("cashu:".count))
            if isCashuToken(token) {
                return DecodedPaymentPayload(rawPayload: trimmed, kind: .cashuToken(token: token))
            }
        }
        if isCashuToken(trimmed) {
            return DecodedPaymentPayload(rawPayload: trimmed, kind: .cashuToken(token: trimmed))
        }
        if lowered.hasPrefix("creqa") || lowered.hasPrefix("creqb") {
            return DecodedPaymentPayload(rawPayload: trimmed, kind: .cashuPaymentRequest(request: trimmed))
        }
        if let url = URL(string: trimmed),
           let payCardPayload = MultiAddressNFCCardCodec.decodeUniversalLink(url) {
            return DecodedPaymentPayload(rawPayload: trimmed, kind: .saltMultiAddressPayCard(payCardPayload))
        }
        if let url = URL(string: trimmed),
           url.scheme?.lowercased() == "https",
           (url.path.lowercased().contains("/ecash") || url.host?.lowercased().contains("saltwallet") == true) {
            let checkId = CashuMoneyOrderCodec.parseUniversalLink(url)
            return DecodedPaymentPayload(rawPayload: trimmed, kind: .cashuMoneyOrderURL(url: trimmed, checkId: checkId))
        }

        // 2. WalletConnect URI
        if lowered.hasPrefix("wc:") {
            return DecodedPaymentPayload(rawPayload: trimmed, kind: .walletConnect(uri: trimmed))
        }

        // 3. EIP-681 Ethereum URI (ethereum:0x...[@chainId][?value=...])
        if lowered.hasPrefix("ethereum:") {
            let body = String(trimmed.dropFirst("ethereum:".count))
            let components = body.split(separator: "?", maxSplits: 1).map(String.init)
            let addressAndChain = components.first ?? ""
            let queryPart = components.count > 1 ? components[1] : nil

            let targetParts = addressAndChain.split(separator: "@", maxSplits: 1).map(String.init)
            let rawTarget = targetParts.first?.replacingOccurrences(of: "pay-", with: "") ?? ""
            let chainID = targetParts.count > 1 ? Int(targetParts[1].split(separator: "/").first ?? "") : nil

            let cleanAddress = String(rawTarget.split(separator: "/").first ?? "")
            let valueParam = extractQueryParameter(named: "value", from: queryPart)

            if isValidHexAddress(cleanAddress) {
                return DecodedPaymentPayload(
                    rawPayload: trimmed,
                    kind: .ethereumAddress(address: cleanAddress, amountWei: valueParam, chainID: chainID)
                )
            }
            if isValidENS(cleanAddress) {
                return DecodedPaymentPayload(rawPayload: trimmed, kind: .ethereumENS(name: cleanAddress.lowercased()))
            }
        }

        // 4. Raw Ethereum 0x address or ENS
        if isValidHexAddress(trimmed) {
            return DecodedPaymentPayload(
                rawPayload: trimmed,
                kind: .ethereumAddress(address: trimmed, amountWei: nil, chainID: nil)
            )
        }
        if isValidENS(trimmed) {
            return DecodedPaymentPayload(rawPayload: trimmed, kind: .ethereumENS(name: lowered))
        }

        // 5. Lightning URI / BOLT11 / LNURL
        if lowered.hasPrefix("lightning:") {
            let invoice = String(trimmed.dropFirst("lightning:".count))
            if !invoice.isEmpty {
                return DecodedPaymentPayload(rawPayload: trimmed, kind: .lightningInvoice(invoice: invoice))
            }
        }
        if isLightningInvoice(lowered) {
            return DecodedPaymentPayload(rawPayload: trimmed, kind: .lightningInvoice(invoice: trimmed))
        }

        // 6. BIP-21 Bitcoin URI or raw Bitcoin address
        if lowered.hasPrefix("bitcoin:") {
            let body = String(trimmed.dropFirst("bitcoin:".count))
            let parts = body.split(separator: "?", maxSplits: 1).map(String.init)
            let address = parts.first ?? ""
            let amount = parts.count > 1 ? extractQueryParameter(named: "amount", from: parts[1]) : nil
            if isValidBitcoinAddress(address) {
                return DecodedPaymentPayload(rawPayload: trimmed, kind: .bitcoinAddress(address: address, amountBTC: amount))
            }
        }
        if isValidBitcoinAddress(trimmed) {
            return DecodedPaymentPayload(rawPayload: trimmed, kind: .bitcoinAddress(address: trimmed, amountBTC: nil))
        }

        return nil
    }

    private static func isValidHexAddress(_ value: String) -> Bool {
        guard value.count == 42, value.hasPrefix("0x") || value.hasPrefix("0X") else { return false }
        let hexBody = value.dropFirst(2)
        return hexBody.allSatisfy(\.isHexDigit)
    }

    private static func isValidENS(_ value: String) -> Bool {
        let lower = value.lowercased()
        guard lower.hasSuffix(".eth"), lower.count > 4, !lower.contains(" ") else { return false }
        let label = lower.dropLast(4)
        return !label.isEmpty && !label.hasPrefix(".") && !label.hasSuffix(".")
    }

    private static func isCashuToken(_ value: String) -> Bool {
        (value.hasPrefix("cashuA") || value.hasPrefix("cashuB")) && value.count >= 12
    }

    private static func isLightningInvoice(_ lowered: String) -> Bool {
        (lowered.hasPrefix("lnbc") || lowered.hasPrefix("lntb") || lowered.hasPrefix("lnbcrt") || lowered.hasPrefix("lnurl")) && lowered.count >= 16
    }

    private static func isValidBitcoinAddress(_ value: String) -> Bool {
        let lower = value.lowercased()
        if lower.hasPrefix("bc1") || lower.hasPrefix("tb1") {
            return value.count >= 14 && value.count <= 90 && !value.contains(" ")
        }
        if value.hasPrefix("1") || value.hasPrefix("3") || value.hasPrefix("m") || value.hasPrefix("n") || value.hasPrefix("2") {
            return value.count >= 26 && value.count <= 35 && !value.contains(" ")
        }
        return false
    }

    private static func extractQueryParameter(named name: String, from query: String?) -> String? {
        guard let query else { return nil }
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2, kv[0].caseInsensitiveCompare(name) == .orderedSame {
                return kv[1].removingPercentEncoding ?? kv[1]
            }
        }
        return nil
    }
}

enum EthereumRequestBuilder {
    private static let weiPerETH = Decimal(string: "1000000000000000000")!

    /// Builds an EIP-681 payment URI (`ethereum:<address>?value=<wei>`) when a positive ETH amount is entered,
    /// or returns the plain Ethereum address when `amountETH` is empty/nil.
    static func requestString(address: String, amountETH: String?) -> String {
        let cleanAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAddress.isEmpty else { return "" }

        let cleanedAmount = (amountETH ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")

        guard !cleanedAmount.isEmpty,
              let decimalAmount = Decimal(string: cleanedAmount),
              decimalAmount > 0 else {
            return cleanAddress
        }

        var weiDecimal = decimalAmount * weiPerETH
        var roundedWei = Decimal()
        NSDecimalRound(&roundedWei, &weiDecimal, 0, .plain)
        let weiString = NSDecimalNumber(decimal: roundedWei).stringValue
        return "ethereum:\(cleanAddress)?value=\(weiString)"
    }

    static func formatWeiAsETH(_ weiString: String) -> String? {
        guard let weiDecimal = Decimal(string: weiString), weiDecimal > 0 else { return nil }
        let ethDecimal = weiDecimal / weiPerETH
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 6
        return formatter.string(from: NSDecimalNumber(decimal: ethDecimal))
    }
}
