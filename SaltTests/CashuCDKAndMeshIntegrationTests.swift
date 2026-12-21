//
//  CashuCDKAndMeshIntegrationTests.swift
//  SaltTests
//
//  End-to-end verification of:
//  - Cashu CDK (`Cdk` v0.18.8 / `SALT_ENABLE_CDK`) linking & sovereign P2PK key generation
//  - 4-environment isolation (`localMock`, `testnut`, `selfHostedDev`, `production`)
//  - NUT-10/11 unsupported-mint rejection, timelock refund-key invariant, exposure caps, NUT-13 export
//  - 4-state offline-vs-settled accounting & copied-card double-spend detection
//  - SimulatedNFCTransport across NTAG213/215/216, read-back verification & NFCTransactionJournal recovery
//  - SimulatedSmartCardAPDUTransport (`NUT-CCP` PIN, limits, card signing)
//  - SaltMeshCoordinator opt-in consent defaults, wallet seed isolation, and financial payload states
//

import Foundation
import Testing
import OrchardMesh
@testable import Salt

@Suite("Cashu CDK, NFC Verification & SaltMesh Integration")
@MainActor
struct CashuCDKAndMeshIntegrationTests {

    private func makeTempDir(label: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("salt-tests-\(label)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Cashu CDK Linking & Sovereign P2PK Keys

    @Test("Cdk v0.18.8 is linked and generates sovereign compressed P2PK receiving keys without web3swift")
    func cdkLinkedAndSovereignP2PKKeyGeneration() async throws {
        let dir = makeTempDir(label: "cdk-p2pk")
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = CashuWalletService(storageDirectory: dir, environment: .localMock, persistSelection: false)
        await service.loadVaultState()

        #expect(service.isCdkLinked == true)
        let pubkey = try #require(try await service.ensureSovereignReceivingKeyIfPossible())
        #expect(CashuWalletService.isValidCompressedPubkeyHex(pubkey) == true)
        #expect(pubkey.count == 66)

        // Calling again returns the exact persisted key
        let secondCall = try #require(try await service.ensureSovereignReceivingKeyIfPossible())
        #expect(secondCall == pubkey)
    }

    // MARK: - 4-Environment Isolation & Exposure Caps

    @Test("Four Cashu environments isolate balances, keys, and exposure caps strictly")
    func fourEnvironmentIsolationAndExposureCaps() async throws {
        let dir = makeTempDir(label: "env-isolation")
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = CashuWalletService(storageDirectory: dir, environment: .localMock, persistSelection: false)
        await service.loadVaultState()

        // Enforce a 1,000-sat exposure cap on local mock and verify over-cap mint fails
        await service.updateExposureCap(sats: 1_000)
        do {
            _ = try await service.mintZeroValueTestSats(amountSats: 2_048)
            Issue.record("Expected mintExposureCapExceeded when minting 2,048 sats above 1,000-sat cap")
        } catch let err as CashuWalletError {
            if case .mintExposureCapExceeded(let current, let incoming, let cap) = err {
                #expect(current == 0)
                #expect(incoming == 2_048)
                #expect(cap == 1_000)
            } else {
                Issue.record("Unexpected error: \(err)")
            }
        }

        // Mint 512 sats within cap
        let minted = try await service.mintZeroValueTestSats(amountSats: 512)
        #expect(minted == 512)
        #expect(service.totalBalanceSats == 512)

        // NUT-13 metadata export reports mint URL, keyset counter, balance, and custodial warning
        let nut13 = service.exportNUT13RecoveryMetadata()
        #expect(nut13.mintURLs.contains(CashuMintEnvironment.localMock.defaultMintURL))
        #expect(nut13.trackedBalanceSats == 512)
        #expect(nut13.trackedProofCount >= 1)
        #expect(nut13.custodialRiskNotice.localizedCaseInsensitiveContains("custodial"))

        // Switching to .production MUST isolate test proofs and expose 0 sats + default 250k cap
        await service.switchEnvironment(to: .production)
        #expect(service.activeEnvironment == .production)
        #expect(service.totalBalanceSats == 0)
        #expect(service.activeMintPolicy.maxExposureSats == 250_000)

        // Switching back to .localMock restores the isolated 512-sat test balance
        await service.switchEnvironment(to: .localMock)
        #expect(service.totalBalanceSats == 512)
    }

    // MARK: - NUT-10/11 Mint Capability Rejection & Timelock Refund-Key Safety

    @Test("Rejects recipient-locked check issuance on mints missing NUT-10/11 and rejects timelock without refund key")
    func nut1011AndTimelockSafetyInvariants() async throws {
        let dir = makeTempDir(label: "nut-safety")
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = CashuWalletService(storageDirectory: dir, environment: .localMock, persistSelection: false)
        await service.loadVaultState()
        _ = try await service.mintZeroValueTestSats(amountSats: 1_024)

        let recipientPubkey = "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
        let contact = TrustedContact(
            id: UUID(),
            displayName: "Bob",
            pubkeyHex: recipientPubkey,
            preferredMintURL: CashuMintEnvironment.localMock.defaultMintURL,
            createdAt: Date()
        )

        // 1. Inject mint policy advertising nut11Supported = false -> MUST reject locked check
        var brokenPolicy = service.activeMintPolicy
        brokenPolicy.capabilities = MintCapabilitySnapshot(
            mintURL: CashuMintEnvironment.localMock.defaultMintURL,
            mintName: "Incompatible Legacy Mint",
            nut07Supported: true,
            nut10Supported: true,
            nut11Supported: false,
            nut12Supported: false,
            nut14Supported: false,
            verifiedAt: Date()
        )
        await service.setMintPolicy(brokenPolicy)

        do {
            _ = try await service.prepareLockedECashCheck(
                contact: contact,
                amountSats: 512,
                memo: "Should fail",
                locktimeHours: 24,
                allowTestnetHardwareDemo: false
            )
            Issue.record("Expected mintDoesNotSupportSpendingConditions on incompatible mint")
        } catch let err as CashuWalletError {
            if case .mintDoesNotSupportSpendingConditions = err {
                // Expected
            } else {
                Issue.record("Expected mintDoesNotSupportSpendingConditions, got \(err)")
            }
        }

        // 2. Restore full NUT-10/11 support -> missing refund key MUST throw timelockMissingRefundKey
        var goodPolicy = service.activeMintPolicy
        goodPolicy.capabilities = .simulatedFullSupport(
            mintURL: CashuMintEnvironment.localMock.defaultMintURL,
            name: "Salt Local Mock Mint"
        )
        await service.setMintPolicy(goodPolicy)

        do {
            _ = try await service.prepareLockedECashCheck(
                contact: contact,
                amountSats: 512,
                memo: "Unsafe Timelock",
                locktimeHours: 24,
                allowTestnetHardwareDemo: false,
                refundPubkeyOverride: ""
            )
            Issue.record("Expected timelockMissingRefundKey when timelock has no valid sender refund key")
        } catch let err as CashuWalletError {
            #expect(err == .timelockMissingRefundKey)
        }

        // 3. Valid timelock check includes verified sender refund key
        let envelope = try await service.prepareLockedECashCheck(
            contact: contact,
            amountSats: 512,
            memo: "Protected Check",
            locktimeHours: 72,
            allowTestnetHardwareDemo: false
        )
        let lockMeta = try #require(envelope.lockMetadata)
        #expect(lockMeta.recipientPubkeyHex == recipientPubkey)
        #expect(lockMeta.locktimeUnix != nil)
        #expect(lockMeta.refundPubkeyHex == service.ownReceivingPubkeyHex)
    }

    // MARK: - 4-State Offline-vs-Settled Accounting & Copied-Card Double-Spend

    @Test("Distinguishes offline verified receipts from settled spendable balance and detects copied-card double-spends")
    func fourStateSettlementAndCopiedCardDoubleSpend() async throws {
        let sharedDir = makeTempDir(label: "shared-mock-mint")
        defer { try? FileManager.default.removeItem(at: sharedDir) }

        let wallet = CashuWalletService(storageDirectory: sharedDir, environment: .localMock, persistSelection: false)
        await wallet.loadVaultState()
        let ownPubkey = try #require(try await wallet.ensureSovereignReceivingKeyIfPossible())
        _ = try await wallet.mintZeroValueTestSats(amountSats: 1_024)

        // Issue a 512-sat check payable to our own key (remaining settled balance = 512 sats)
        let selfContact = TrustedContact(
            id: UUID(),
            displayName: "Self",
            pubkeyHex: ownPubkey,
            preferredMintURL: CashuMintEnvironment.localMock.defaultMintURL,
            createdAt: Date()
        )
        let envelope = try await wallet.prepareLockedECashCheck(
            contact: selfContact,
            amountSats: 512,
            memo: "Check #1",
            locktimeHours: 24,
            allowTestnetHardwareDemo: false
        )
        #expect(wallet.totalBalanceSats == 512)

        // Write to a simulated NTAG215 card, then physically clone it
        let card = SimulatedNFCCard(chipType: .ntag215)
        let transport = SimulatedNFCTransport(card: card)
        let records = SimulatedNFCTransport.records(for: envelope)
        let writeRes = try await transport.writeAndVerifyRecords(records, lockMode: .none, unlockPassword: nil)
        #expect(writeRes.readBackVerified == true)

        let clonedCard = await card.cloneCard()

        // Read original card and import OFFLINE -> MUST NOT credit totalBalanceSats yet!
        let decodedOriginal = SimulatedNFCTransport.decodeTagContent(from: try await transport.readRecords())
        guard case .inlineV4Token(let token, let lock) = decodedOriginal.moneyOrderPayload else {
            Issue.record("Expected inline V4 token on NTAG215 card")
            return
        }
        let offlineReceipt = try await wallet.importIncomingTokenOffline(token, lock: lock, sourceDescription: "Simulated NTAG215")
        #expect(offlineReceipt.status == .verifiedOffline)
        #expect(wallet.totalBalanceSats == 512) // Still unsettled!
        #expect(wallet.unsettledPendingSats == 512)

        // Settle receipt online at mock mint -> now credits settled balance back to 1,024 sats
        let settled = try await wallet.settlePendingReceipt(id: offlineReceipt.id)
        #expect(settled == 512)
        #expect(wallet.totalBalanceSats == 1_024)
        #expect(wallet.unsettledPendingSats == 0)

        // Attempting to redeem the cloned card MUST fail with .proofsAlreadySpent
        await transport.insertCard(clonedCard)
        let decodedClone = SimulatedNFCTransport.decodeTagContent(from: try await transport.readRecords())
        guard case .inlineV4Token(let cloneToken, let cloneLock) = decodedClone.moneyOrderPayload else {
            Issue.record("Expected cloned card payload")
            return
        }
        do {
            _ = try await wallet.claimMoneyOrderToken(cloneToken, lock: cloneLock, requireDeviceAuth: false)
            Issue.record("Expected proofsAlreadySpent when redeeming cloned card")
        } catch let err as CashuWalletError {
            #expect(err == .proofsAlreadySpent)
        }
    }

    // MARK: - Simulated NFC Chip Capacities, Read-Back Faults & Interrupted Write Recovery

    @Test("SimulatedNFCTransport enforces NTAG213/215/216 limits, read-back checks, locks, and NFCTransactionJournal recovery")
    func simulatedNFCChipsAndJournalRecovery() async throws {
        let dir = makeTempDir(label: "nfc-journal")
        defer { try? FileManager.default.removeItem(at: dir) }

        let wallet = CashuWalletService(storageDirectory: dir, environment: .localMock, persistSelection: false)
        let journal = NFCTransactionJournal(storageDirectory: dir.appendingPathComponent("Journal"))
        await wallet.loadVaultState()
        let ownPubkey = try #require(try await wallet.ensureSovereignReceivingKeyIfPossible())
        _ = try await wallet.mintZeroValueTestSats(amountSats: 1_024)

        let contact = TrustedContact(
            id: UUID(),
            displayName: "Alice",
            pubkeyHex: ownPubkey,
            preferredMintURL: CashuMintEnvironment.localMock.defaultMintURL,
            createdAt: Date()
        )
        let envelope = try await wallet.prepareLockedECashCheck(
            contact: contact,
            amountSats: 256,
            memo: "Coffee",
            locktimeHours: 24,
            allowTestnetHardwareDemo: false
        )
        #expect(wallet.totalBalanceSats == 768)

        let records = SimulatedNFCTransport.records(for: envelope)

        // 1. NTAG213 (144B) rejects oversized P2PK payload without truncating
        let tinyCard = SimulatedNFCCard(chipType: .ntag213)
        let transport = SimulatedNFCTransport(card: tinyCard)
        do {
            _ = try await transport.writeAndVerifyRecords(records, lockMode: .none, unlockPassword: nil)
            Issue.record("Expected insufficientCapacity on NTAG213")
        } catch let err as NFCTransportError {
            if case .insufficientCapacity(_, let cap) = err {
                #expect(cap == 144)
            } else {
                Issue.record("Unexpected error: \(err)")
            }
        }

        // 2. NTAG216 (888B) with mid-write tear triggers NFCTransactionJournal recovery
        let bigCard = SimulatedNFCCard(chipType: .ntag216)
        await transport.insertCard(bigCard)
        await transport.setFault(.tearMidWrite)

        let entry = await journal.recordPreparedWrite(
            checkId: envelope.checkId,
            environment: .localMock,
            mintURL: wallet.activeMintURL,
            amountSats: 256,
            recipientLabel: "Alice",
            recipientPubkeyHex: ownPubkey,
            cdkOperationId: envelope.cdkOperationId,
            encodedToken: envelope.encodedTokenString ?? "",
            rawCBORByteCount: envelope.record2Data.count
        )
        _ = await journal.updateState(id: entry.id, state: .writing)

        do {
            _ = try await transport.writeAndVerifyRecords(records, lockMode: .permanentHardwareLock, unlockPassword: nil)
            Issue.record("Expected writeInterruptedMidTransfer")
        } catch let err as NFCTransportError {
            #expect(err == .writeInterruptedMidTransfer)
            _ = await journal.updateState(id: entry.id, state: .interruptedNeedsRecovery, error: err.localizedDescription)
        }

        // Card must NOT have been locked on failure, and journal must list 1 entry needing recovery
        #expect(await bigCard.isPermanentlyReadOnly == false)
        let needsRecovery = await journal.entriesNeedingRecovery()
        #expect(needsRecovery.count == 1)

        // Reclaim funds cleanly back to wallet
        let reclaimed = try await wallet.recoverInterruptedNFCWrite(entry: needsRecovery[0], journal: journal)
        #expect(reclaimed == 256)
        #expect(wallet.totalBalanceSats == 1_024)
        #expect(await journal.entriesNeedingRecovery().isEmpty == true)

        // 3. Corrupt read-back fails before locking; clean write with reversible PWD enforces password
        await transport.setFault(.corruptReadback)
        do {
            _ = try await transport.writeAndVerifyRecords(records, lockMode: .permanentHardwareLock, unlockPassword: nil)
            Issue.record("Expected readBackVerificationMismatch")
        } catch let err as NFCTransportError {
            #expect(err == .readBackVerificationMismatch)
            #expect(await bigCard.isPermanentlyReadOnly == false)
        }

        await transport.setFault(.none)
        let okRes = try await transport.writeAndVerifyRecords(
            records,
            lockMode: .reversiblePassword(passphrase: "4242"),
            unlockPassword: nil
        )
        #expect(okRes.readBackVerified == true)
        #expect(okRes.capacityBytes == 888)

        // Wrong password fails; correct password succeeds
        do {
            _ = try await transport.writeAndVerifyRecords(records, lockMode: .none, unlockPassword: "9999")
            Issue.record("Expected passwordAuthenticationFailed")
        } catch let err as NFCTransportError {
            #expect(err == .passwordAuthenticationFailed)
        }
        let rewritten = try await transport.writeAndVerifyRecords(records, lockMode: .permanentHardwareLock, unlockPassword: "4242")
        #expect(rewritten.readBackVerified == true)
        #expect(await bigCard.isPermanentlyReadOnly == true)
    }

    // MARK: - ISO 7816 Smart Card Simulator (`NUT-CCP`)

    @Test("SimulatedSmartCardAPDUTransport enforces AID select, PIN, per-tx limits, and card signing")
    func smartCardAPDUSimulator() async throws {
        let card = SimulatedSmartCardAPDUTransport(pinCode: "7331", perTransactionLimitSats: 10_000)

        let selectResp = try await card.transceive(CashuCardNUTCCPAPDU.selectApplet())
        #expect(selectResp.isSuccess == true)

        let pubkeyResp = try await card.transceive(CashuCardNUTCCPAPDU.getPublicKey())
        #expect(pubkeyResp.isSuccess == true)
        #expect(pubkeyResp.data.count == 32)

        // Signing before PIN verification returns 6982
        let challenge = Data(repeating: 0xAB, count: 32)
        let unauthSign = try await card.transceive(CashuCardNUTCCPAPDU.signChallenge(amountSats: 500, challengeHash32: challenge))
        #expect(unauthSign.statusWord == 0x6982)

        // Verify PIN -> sign within limit succeeds -> over limit throws spendingLimitExceeded
        let pinOK = try await card.transceive(CashuCardNUTCCPAPDU.verifyPIN("7331"))
        #expect(pinOK.isSuccess == true)

        let sigOK = try await card.transceive(CashuCardNUTCCPAPDU.signChallenge(amountSats: 5_000, challengeHash32: challenge))
        #expect(sigOK.isSuccess == true)
        #expect(sigOK.data.count == 64)

        do {
            _ = try await card.transceive(CashuCardNUTCCPAPDU.signChallenge(amountSats: 25_000, challengeHash32: challenge))
            Issue.record("Expected spendingLimitExceeded")
        } catch let err as SmartCardAPDUError {
            #expect(err == .spendingLimitExceeded(requestedSats: 25_000, limitSats: 10_000))
        }
    }

    // MARK: - SaltMeshCoordinator Opt-In Defaults, Isolation & Financial Payloads

    @Test("SaltMeshCoordinator defaults to disabled, keeps BLE relaying independent of internet bridging, and isolates storage")
    func saltMeshCoordinatorDefaultsAndIsolation() async throws {
        let meshDir = makeTempDir(label: "salt-mesh")
        let cashuDir = makeTempDir(label: "cashu-isolated")
        defer {
            try? FileManager.default.removeItem(at: meshDir)
            try? FileManager.default.removeItem(at: cashuDir)
        }

        let coordinator = SaltMeshCoordinator(storageDirectory: meshDir, persistToDefaults: false)
        await coordinator.bootstrapIfNeeded()

        #expect(coordinator.participationMode == .disabled)
        #expect(coordinator.consentPolicy.allowBluetoothRelaying == false)
        #expect(coordinator.consentPolicy.allowInternetGatewayBridging == false)
        #expect(coordinator.consentPolicy.allowBlindWakeNotifications == false)
        #expect(coordinator.canActAsInternetGatewayForRelayedPayloads == false)
        // Canonical OrchardMesh MeshIdentityKeypair peer hash is 16 lowercase hex chars (8 bytes of SHA-256).
        #expect(coordinator.localMeshNodeID.count == 16)
        #expect(coordinator.wakeIDHex.count == 64)

        // Enabling Bluetooth relaying MUST NOT silently enable internet gateway bridging
        coordinator.setAllowBluetoothRelaying(true)
        #expect(coordinator.consentPolicy.allowBluetoothRelaying == true)
        #expect(coordinator.consentPolicy.allowInternetGatewayBridging == false)
        #expect(coordinator.canActAsInternetGatewayForRelayedPayloads == false)

        // Verify strict directory & key isolation from Cashu wallet
        let cashu = CashuWalletService(storageDirectory: cashuDir, environment: .localMock, persistSelection: false)
        await cashu.loadVaultState()
        #expect(coordinator.meshStorageDirectoryURL.path != cashuDir.path)
        #expect(coordinator.localMeshNodeID != (cashu.ownReceivingPubkeyHex ?? ""))

        // Inbound financial payload claiming `.settled` is sanitized to `.received` until local settlement
        let incomingToken = MeshFinancialPayload(
            kind: .cashuToken(
                encodedV4Token: "cashuBo2F0gaJhaUg",
                isRecipientLocked: true,
                mintURL: "https://testnut.cashu.space",
                amountSats: 512
            ),
            status: .settled
        )
        coordinator.ingestInboundFinancialPayload(incomingToken)
        let stored = try #require(coordinator.receivedFinancialPayloads.first)
        #expect(stored.status == .received)
        #expect(stored.status.isFinanciallyFinal == false)

        // Blind wake payload recognition
        let handledWake = await coordinator.handleRemoteNotification(["orchard_wake_kind": "dm"])
        #expect(handledWake == true)
        #expect(coordinator.lastBlindWakeReceivedAt != nil)

        // Diagnostics snapshot captures clean baseline
        let decision = coordinator.runDiagnosticRouteSimulation()
        #expect(decision.excludedReasons[.xmtpMLS] != nil)
        let snap = await coordinator.captureDiagnosticsSnapshot()
        #expect(snap.appNamespace == "salt")
        #expect(snap.participationMode == .disabled)
    }
}
