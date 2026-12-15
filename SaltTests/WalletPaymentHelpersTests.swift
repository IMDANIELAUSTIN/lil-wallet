//
//  WalletPaymentHelpersTests.swift
//  SaltTests
//
//  Swift Testing suite for WalletTab, WalletAssetRail, EIP-681 builder, QR generation, and QR/NFC payload parsing.
//

import Foundation
import Testing
import UIKit
@testable import Salt

@Suite("Salt Home Wallet Controls & Payment Payload Parsing")
struct WalletPaymentHelpersTests {

    @Test("WalletTab exposes Pay, QR, and Receive in Orchard order")
    func walletTabCases() {
        #expect(WalletTab.allCases == [.pay, .qrCode, .receive])
        #expect(WalletTab.pay.rawValue == "Pay")
        #expect(WalletTab.qrCode.rawValue == "qrcode")
        #expect(WalletTab.receive.rawValue == "Receive")
    }

    @Test("WalletAssetRail exposes Bitcoin, Ethereum, and eCash")
    func assetRailCases() {
        #expect(WalletAssetRail.allCases == [.bitcoin, .ethereum, .ecash])
        #expect(WalletAssetRail.ethereum.rawValue == "Ethereum")
    }

    @Test("Parses raw Ethereum 0x address and ENS names")
    func parsesEthereumAddressAndENS() {
        let addr = "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045"
        let parsedAddr = WalletQRPayloadParser.parse(addr)
        #expect(parsedAddr?.suggestedRail == .ethereum)
        #expect(parsedAddr?.primaryDisplayValue == addr)
        #expect(parsedAddr?.watchableEthereumAddress == addr)

        let parsedENS = WalletQRPayloadParser.parse("vitalik.eth")
        #expect(parsedENS?.suggestedRail == .ethereum)
        #expect(parsedENS?.kind == .ethereumENS(name: "vitalik.eth"))
        #expect(parsedENS?.watchableEthereumAddress == "vitalik.eth")
    }

    @Test("Parses EIP-681 Ethereum payment URI with chain ID and wei value")
    func parsesEIP681URI() {
        let uri = "ethereum:0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045@1?value=50000000000000000"
        let parsed = WalletQRPayloadParser.parse(uri)
        #expect(parsed?.suggestedRail == .ethereum)
        #expect(parsed?.kind == .ethereumAddress(
            address: "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045",
            amountWei: "50000000000000000",
            chainID: 1
        ))
        #expect(parsed?.detailLine?.contains("0.05 ETH") == true)
        #expect(parsed?.detailLine?.contains("Chain ID 1") == true)
    }

    @Test("Parses WalletConnect, Bitcoin, Lightning, and Cashu eCash payloads")
    func parsesOtherRails() {
        let wc = WalletQRPayloadParser.parse("wc:00e46b69-d0cc-4b3e-b6a2-cee442f97188@1?bridge=https%3A%2F%2Fbridge.walletconnect.org&key=abc")
        #expect(wc?.suggestedRail == .ethereum)

        let btc = WalletQRPayloadParser.parse("bitcoin:bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh?amount=0.015")
        #expect(btc?.suggestedRail == .bitcoin)
        #expect(btc?.kind == .bitcoinAddress(address: "bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh", amountBTC: "0.015"))

        let ln = WalletQRPayloadParser.parse("lnbc10u1p3exampleinvoicepayloaddata")
        #expect(ln?.suggestedRail == .bitcoin)
        #expect(ln?.kind == .lightningInvoice(invoice: "lnbc10u1p3exampleinvoicepayloaddata"))

        let cashu = WalletQRPayloadParser.parse("cashuAeyJ0b2tlbiI6W119")
        #expect(cashu?.suggestedRail == .ecash)
        #expect(cashu?.kind == .cashuToken(token: "cashuAeyJ0b2tlbiI6W119"))
    }

    @Test("Rejects empty and invalid payment QR strings")
    func rejectsMalformedPayloads() {
        #expect(WalletQRPayloadParser.parse("") == nil)
        #expect(WalletQRPayloadParser.parse("   ") == nil)
        #expect(WalletQRPayloadParser.parse("0x1234") == nil)
        #expect(WalletQRPayloadParser.parse("hello world") == nil)
    }

    @Test("Builds exact EIP-681 request URIs using base-10 Decimal wei conversion")
    func buildsEIP681Requests() {
        let addr = "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045"
        #expect(EthereumRequestBuilder.requestString(address: addr, amountETH: "") == addr)
        #expect(EthereumRequestBuilder.requestString(address: addr, amountETH: "0.1") == "ethereum:\(addr)?value=100000000000000000")
        #expect(EthereumRequestBuilder.requestString(address: addr, amountETH: "1.25") == "ethereum:\(addr)?value=1250000000000000000")
    }

    @Test("Generates a non-nil QR UIImage for an Ethereum address")
    func generatesQRCodeImage() {
        let img = QRCodeImageGenerator.generate(from: "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045")
        #expect(img != nil)
        #expect((img?.size.width ?? 0) > 0)
    }
}
