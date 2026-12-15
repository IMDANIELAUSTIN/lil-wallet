//
//  MultiAddressNFCCardTests.swift
//  SaltTests
//

import Foundation
import Testing
@testable import Salt

@Suite("Multi-Address NTAG215 Pay Card Codec & Universal Links")
struct MultiAddressNFCCardTests {
    @Test("Full BTC + ETH + Base USDC + Cashu card fits in NTAG215 492B single-tap Universal Link")
    func multiAddressCardFitsNTAG215SingleTap() throws {
        let payload = MultiAddressPayCardPayload(
            label: "Salt Coffee",
            enabledNetworks: [.bitcoin, .ethereum, .baseUSDC, .polygonMatic, .cashuECash],
            bitcoinAddress: "bc1p5cyxnuxmeuwuvkwfem96lqzszd02n6xdcjrs20cac6yqjjwudpxqkedrcr",
            evmAddress: "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045",
            cashuMintURL: "https://testnut.cashu.space",
            cashuP2PKPubkeyHex: "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798",
            solanaAddress: nil,
            xrpAddress: nil,
            xrpDestinationTag: nil
        )

        let urlString = try MultiAddressNFCCardCodec.encodeUniversalLink(payload)
        #expect(urlString.hasPrefix("https://pay.saltwallet.app/pay?d="))

        let ndefBytes = MultiAddressNFCCardCodec.estimateRecord1NDEFBytes(urlString: urlString)
        #expect(ndefBytes <= NTAG215BudgetCalculator.safeNDEFPayloadCeilingBytes)

        let parsedURL = try #require(URL(string: urlString))
        let decoded = try #require(MultiAddressNFCCardCodec.decodeUniversalLink(parsedURL))
        #expect(decoded.label == "Salt Coffee")
        #expect(decoded.enabledNetworks == [.bitcoin, .ethereum, .baseUSDC, .polygonMatic, .cashuECash])
        #expect(decoded.bitcoinAddress == payload.bitcoinAddress)
        #expect(decoded.evmAddress?.lowercased() == payload.evmAddress?.lowercased())
        #expect(decoded.cashuMintURL == "https://testnut.cashu.space")
        #expect(decoded.cashuP2PKPubkeyHex == payload.cashuP2PKPubkeyHex)
    }

    @Test("Reserved Solana and XRP + Destination Tag round-trip cleanly alongside WalletQRPayloadParser")
    func reservedSolanaAndXRPRoundTrip() throws {
        let payload = MultiAddressPayCardPayload(
            label: "POS #4",
            enabledNetworks: [.baseUSDC, .solana, .xrp],
            bitcoinAddress: nil,
            evmAddress: "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045",
            cashuMintURL: nil,
            cashuP2PKPubkeyHex: nil,
            solanaAddress: "9xQeWvG816bUx9EPjHmaT23yvVM2ZWbrrpZb9PusVFin",
            xrpAddress: "rHb9CJAWyB4rj91VRWn96DkukG4bwdtyTh",
            xrpDestinationTag: 123_456
        )

        let urlString = try MultiAddressNFCCardCodec.encodeUniversalLink(payload)
        let qrParsed = try #require(WalletQRPayloadParser.parse(urlString))

        guard case .saltMultiAddressPayCard(let card) = qrParsed.kind else {
            Issue.record("Expected .saltMultiAddressPayCard payload kind")
            return
        }
        #expect(card.solanaAddress == payload.solanaAddress)
        #expect(card.xrpAddress == payload.xrpAddress)
        #expect(card.xrpDestinationTag == 123_456)
        #expect(SaltCardSupportedNetwork.baseUSDC.isBroadcastSupportedToday == true)
        #expect(SaltCardSupportedNetwork.solana.isBroadcastSupportedToday == false)
        #expect(SaltCardSupportedNetwork.xrp.isBroadcastSupportedToday == false)
    }

    @Test("Corrupted card URI returns nil cleanly")
    func invalidCardURIFailsGracefully() throws {
        let badURL = try #require(URL(string: "https://pay.saltwallet.app/pay?d=not_valid_binary"))
        #expect(MultiAddressNFCCardCodec.decodeUniversalLink(badURL) == nil)
    }
}
