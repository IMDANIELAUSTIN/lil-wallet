//
//  CashuNTAG215BudgetTests.swift
//  SaltTests
//

import Foundation
import Testing
@testable import Salt

@Suite("Cashu V4 CBOR, NUT-11 P2PK & NTAG215 504B Budget")
struct CashuNTAG215BudgetTests {
    @Test("V4 CBOR raw and cashuB string round-trip preserve proofs, DLEQ, and P2PK secret")
    func v4CBORRoundTrip() throws {
        let pubkey = "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        let p2pkSecret = CashuNUT11Helper.buildP2PKSecretJSON(
            nonce: "a1b2c3d4e5f60718",
            recipientPubkeyHex: pubkey,
            locktimeUnix: 1_900_000_000,
            refundPubkeyHex: pubkey
        )
        let token = CashuTokenV4(
            mint: "https://testnut.cashu.space",
            unit: "sat",
            memo: "Lunch Check",
            groups: [
                CashuKeysetProofGroup(
                    keysetId: "009a1f293253e41e",
                    proofs: [
                        CashuMintProof(
                            amount: 512,
                            keysetId: "009a1f293253e41e",
                            secret: p2pkSecret,
                            cHex: pubkey,
                            witness: nil,
                            dleq: CashuDLEQProof(
                                eHex: String(repeating: "aa", count: 32),
                                sHex: String(repeating: "bb", count: 32),
                                rHex: nil
                            )
                        )
                    ]
                )
            ]
        )

        let encodedString = CashuTokenV4Codec.encodeTokenString(token)
        #expect(encodedString.hasPrefix("cashuB"))

        let decodedFromString = try CashuTokenV4Codec.decodeTokenString(encodedString)
        #expect(decodedFromString == token)
        #expect(decodedFromString.totalAmount == 512)

        let rawCBOR = CashuTokenV4Codec.encodeRawCBOR(token)
        let decodedFromCBOR = try CashuTokenV4Codec.decodeRawCBOR(rawCBOR)
        #expect(decodedFromCBOR == token)

        let parsedLock = try #require(CashuNUT11Helper.parseP2PKSecret(decodedFromCBOR.allProofs[0].secret))
        #expect(parsedLock.recipientPubkeyHex == pubkey)
        #expect(parsedLock.locktimeUnix == 1_900_000_000)
        #expect(parsedLock.refundPubkeyHex == pubkey)
    }

    @Test("NTAG215 504B calculator distinguishes direct card fit vs encrypted overflow relay")
    func ntag215BudgetStrategy() {
        #expect(NTAG215BudgetCalculator.minimumPowerOf2ProofCount(for: 1024) == 1)
        #expect(NTAG215BudgetCalculator.minimumPowerOf2ProofCount(for: 1300) == 4)
        #expect(NTAG215BudgetCalculator.powerOf2Denominations(for: 1300) == [1024, 256, 16, 4])

        let pubkey = "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        let singleProofToken = CashuTokenV4(
            mint: "https://testnut.cashu.space",
            unit: "sat",
            memo: nil,
            groups: [
                CashuKeysetProofGroup(
                    keysetId: "009a1f293253e41e",
                    proofs: [
                        CashuMintProof(
                            amount: 1024,
                            keysetId: "009a1f293253e41e",
                            secret: CashuNUT11Helper.buildP2PKSecretJSON(
                                nonce: "0011223344556677",
                                recipientPubkeyHex: pubkey
                            ),
                            cHex: pubkey
                        )
                    ]
                )
            ]
        )

        let url = CashuMoneyOrderCodec.buildUniversalLink()
        let singleStrategy = NTAG215BudgetCalculator.evaluateStorageStrategy(for: singleProofToken, record1URL: url)
        #expect(singleStrategy.fitsDirectlyOnNTAG215 == true)

        let manyProofs = (0..<6).map { idx in
            CashuMintProof(
                amount: UInt64(1 << idx),
                keysetId: "009a1f293253e41e",
                secret: CashuNUT11Helper.buildP2PKSecretJSON(
                    nonce: "001122334455667\(idx)",
                    recipientPubkeyHex: pubkey,
                    locktimeUnix: 1_900_000_000,
                    refundPubkeyHex: pubkey
                ),
                cHex: pubkey
            )
        }
        let oversizedToken = CashuTokenV4(
            mint: "https://testnut.cashu.space",
            unit: "sat",
            memo: "Too many proofs for 504B",
            groups: [CashuKeysetProofGroup(keysetId: "009a1f293253e41e", proofs: manyProofs)]
        )
        let overflowStrategy = NTAG215BudgetCalculator.evaluateStorageStrategy(for: oversizedToken, record1URL: url)
        #expect(overflowStrategy.fitsDirectlyOnNTAG215 == false)
    }

    @Test("Universal Link & 4-byte NTAG215 hardware password helpers work deterministically")
    func universalLinkAndPasswordHelpers() throws {
        let checkID = UUID()
        let link = CashuMoneyOrderCodec.buildUniversalLink(checkId: checkID)
        let url = try #require(URL(string: link))
        #expect(CashuMoneyOrderCodec.parseUniversalLink(url) == checkID)

        let decodedPayload = WalletQRPayloadParser.parse(link)
        #expect(decodedPayload?.suggestedRail == .ecash)
        #expect(decodedPayload?.kind == .cashuMoneyOrderURL(url: link, checkId: checkID))

        #expect(NTAG215HardwareLockMode.fourBytePassword(from: "42") == [0x34, 0x32, 0x30, 0x30])
        #expect(NTAG215HardwareLockMode.fourBytePassword(from: "123456").count == 4)
    }
}
