//
//  SaltNFCAuthAndBluetoothTests.swift
//  SaltTests
//
//  End-to-end Swift Testing verification for:
//  - Self-written P2PK NFC checks (local single-iPhone redemption testing)
//  - Unlocked "Salt Cash" Bearer NFC cards & double-spend rejection
//  - Salt Exchange Security Code (`SENC` v1) Argon2id + ChaCha20-Poly1305 encryption & NTAG215 504B fit
//  - Universal On-Device Authentication preferences (Default ON, toggleable, mandatory recovery reveal)
//  - Automatic eCash Redemption monitor (holds offline, auto-redeems when online)
//  - Direct P2P Bluetooth transfer presence, encrypted transfer, auth gate, and signed ACK delivery
//

import Foundation
import CryptoKit
import Testing
import OrchardMesh
@testable import Salt

@Suite("Salt NFC Self/Bearer, Security Code, Auth Policy, Auto-Redemption & Bluetooth P2P", .serialized)
@MainActor
struct SaltNFCAuthAndBluetoothTests {

    private func makeIsolatedCashuService() async throws -> CashuWalletService {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("salt-nfc-bt-tests-\(UUID().uuidString)", isDirectory: true)
        let service = CashuWalletService(
            storageDirectory: dir,
            environment: .localMock,
            persistSelection: false
        )
        await service.loadVaultState()
        _ = try await service.ensureSovereignReceivingKeyIfPossible()
        return service
    }

    private func makeIsolatedPrefs() -> SaltSecurityPreferences {
        let suiteName = "com.astndsgn.salt.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return SaltSecurityPreferences(userDefaults: defaults)
    }

    @Test("Advanced Mode authentication is on by default and is stored independently")
    func advancedModeAuthenticationPreferenceDefaultsOnAndPersists() {
        let suiteName = "com.astndsgn.salt.tests.advanced-mode-auth.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let prefs = SaltSecurityPreferences(userDefaults: defaults)
        #expect(prefs.requireAuthForAdvancedModeAccess)

        prefs.requireAuthForAdvancedModeAccess = false
        #expect(prefs.requireAuthForAdvancedModeAccess == false)

        let restored = SaltSecurityPreferences(userDefaults: defaults)
        #expect(restored.requireAuthForAdvancedModeAccess == false)
    }

    @Test("Simple Mode restores the previous network unless the user selects one")
    func simpleModeNetworkRestoreAndManualSelection() {
        let suiteName = "com.astndsgn.salt.tests.experience-mode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(SaltExperienceMode.advanced.rawValue, forKey: SaltExperienceModeStore.defaultsKey)
        SaltBackendConfig.setNetworkEnvironment(.mainnet, defaults: defaults)
        let store = SaltExperienceModeStore(defaults: defaults)

        store.setMode(.simple)
        #expect(SaltBackendConfig.networkEnvironment(defaults: defaults) == .testnet)
        store.setMode(.advanced)
        #expect(SaltBackendConfig.networkEnvironment(defaults: defaults) == .mainnet)

        store.setMode(.simple)
        store.selectNetworkEnvironment(.testnet)
        #expect(SaltBackendConfig.networkEnvironment(defaults: defaults) == .testnet)
        store.setMode(.advanced)
        #expect(SaltBackendConfig.networkEnvironment(defaults: defaults) == .testnet)
    }

    @Test("Advanced Mode access uses mandatory device authentication")
    func advancedModeAccessAuthenticationUsesDedicatedAction() async throws {
        var receivedAction: SaltAuthAction?
        BiometricSpendAuthorizer.testAuthOverride = { action, _ in receivedAction = action }
        defer { BiometricSpendAuthorizer.testAuthOverride = nil }

        try await BiometricSpendAuthorizer.authenticateDeviceOwner(
            action: .advancedModeAccess,
            reason: "Test Advanced Mode access"
        )
        #expect(receivedAction == .advancedModeAccess)
    }

    // MARK: - 1. Self-Locked P2PK Card Local Redemption

    @Test("Writing eCash check to Self allows local single-device redemption and prevents replay")
    func selfWrittenP2PKCardLocalRedemption() async throws {
        BiometricSpendAuthorizer.testAuthOverride = { _, _ in }
        defer { BiometricSpendAuthorizer.testAuthOverride = nil }

        let wallet = try await makeIsolatedCashuService()
        let minted = try await wallet.mintZeroValueTestSats(amountSats: 2_048)
        #expect(minted == 2_048)
        #expect(wallet.totalBalanceSats == 2_048)

        let envelope = try await wallet.prepareECashInstrument(
            recipientMode: .selfDevice,
            amountSats: 512,
            memo: "Self Local Test",
            locktimeHours: 72,
            securityCode: nil,
            allowTestnetHardwareDemo: false,
            requireDeviceAuth: true
        )
        #expect(wallet.totalBalanceSats == 1_536)
        #expect(envelope.strategy.fitsDirectlyOnNTAG215 == true)
        #expect(envelope.lockMetadata?.recipientPubkeyHex == wallet.ownReceivingPubkeyHex?.lowercased())
        #expect(wallet.isPayableToThisDevice(lock: envelope.lockMetadata) == true)

        let decoded = CashuMoneyOrderCodec.decodeNDEFPayload(
            mimeType: envelope.record2MimeType,
            payload: envelope.record2Data,
            uriStrings: [envelope.universalLinkURL]
        )
        guard case .inlineV4Token(let token, let lock) = decoded else {
            Issue.record("Expected inline V4 token from Self card")
            return
        }

        let claimed = try await wallet.claimMoneyOrderToken(token, lock: lock, requireDeviceAuth: true)
        #expect(claimed == 512)
        #expect(wallet.totalBalanceSats == 2_048)

        // Second tap / replay must be rejected as already spent
        await #expect(throws: CashuWalletError.proofsAlreadySpent) {
            _ = try await wallet.claimMoneyOrderToken(token, lock: lock, requireDeviceAuth: false)
        }
    }

    // MARK: - 2. Unlocked "Salt Cash" Bearer Card & Double-Spend Rejection

    @Test("Unlocked Salt Cash bearer card fits NTAG215, redeems on any wallet, and rejects copied-card double-spend")
    func unlockedBearerSaltCashCard() async throws {
        BiometricSpendAuthorizer.testAuthOverride = { _, _ in }
        defer { BiometricSpendAuthorizer.testAuthOverride = nil }

        let sender = try await makeIsolatedCashuService()
        _ = try await sender.mintZeroValueTestSats(amountSats: 1_024)

        let envelope = try await sender.prepareECashInstrument(
            recipientMode: .unlockedBearer,
            amountSats: 256,
            memo: "Pocket Salt Cash",
            locktimeHours: nil,
            securityCode: nil,
            allowTestnetHardwareDemo: false,
            requireDeviceAuth: true
        )
        #expect(sender.totalBalanceSats == 768)
        #expect(envelope.lockMetadata == nil)
        #expect(envelope.strategy.fitsDirectlyOnNTAG215 == true)

        let decoded = CashuMoneyOrderCodec.decodeNDEFPayload(
            mimeType: envelope.record2MimeType,
            payload: envelope.record2Data,
            uriStrings: [envelope.universalLinkURL]
        )
        guard case .inlineV4Token(let token, let lock) = decoded else {
            Issue.record("Expected inline bearer V4 token")
            return
        }
        #expect(lock == nil)
        #expect(token.totalAmount == 256)

        // Any unrelated wallet with a different P2PK key can redeem unlocked Salt Cash
        let recipient = try await makeIsolatedCashuService()
        #expect(recipient.isPayableToThisDevice(lock: nil) == true)
        let claimed = try await recipient.claimMoneyOrderToken(token, lock: nil, requireDeviceAuth: true)
        #expect(claimed == 256)
        #expect(recipient.totalBalanceSats == 256)

        // Copied-card replay on the same mock mint is rejected
        await #expect(throws: CashuWalletError.proofsAlreadySpent) {
            _ = try await recipient.claimMoneyOrderToken(token, lock: nil, requireDeviceAuth: false)
        }
    }

    // MARK: - 3. Proprietary Salt Exchange Security Code (SENC v1)

    @Test("Salt Exchange Security Code encrypts Bearer & Self cards within 504B NTAG215 and rejects wrong codes")
    func saltExchangeSecurityCodeRoundTripAndBudget() async throws {
        BiometricSpendAuthorizer.testAuthOverride = { _, _ in }
        defer { BiometricSpendAuthorizer.testAuthOverride = nil }

        // Short codes must be rejected fail-fast
        #expect(throws: SaltExchangeSecurityCodeError.codeTooShort(minimum: 4)) {
            _ = try SaltExchangeSecurityCodeCodec.encrypt(Data("hello".utf8), code: "123", profile: .fastUnitTest)
        }

        // Exact 41-byte fixed overhead check
        let samplePlaintext = Data(repeating: 0xAB, count: 180)
        let sealed = try SaltExchangeSecurityCodeCodec.encrypt(
            samplePlaintext,
            code: "847291",
            profile: .fastUnitTest
        )
        #expect(sealed.count == samplePlaintext.count + SaltExchangeSecurityCodeCodec.envelopeOverheadBytes)
        #expect(SaltExchangeSecurityCodeCodec.isEncryptedEnvelope(sealed) == true)
        let decrypted = try SaltExchangeSecurityCodeCodec.decrypt(sealed, code: "847291")
        #expect(decrypted == samplePlaintext)

        #expect(throws: SaltExchangeSecurityCodeError.incorrectSecurityCode) {
            _ = try SaltExchangeSecurityCodeCodec.decrypt(sealed, code: "000000")
        }

        // Full Cashu NFC card with Security Code fits inside NTAG215 (<= 492B)
        let wallet = try await makeIsolatedCashuService()
        _ = try await wallet.mintZeroValueTestSats(amountSats: 2_048)

        let bearerEncrypted = try await wallet.prepareECashInstrument(
            recipientMode: .unlockedBearer,
            amountSats: 256,
            memo: nil,
            locktimeHours: nil,
            securityCode: "559102",
            securityCodeProfile: .fastUnitTest,
            allowTestnetHardwareDemo: false,
            requireDeviceAuth: true
        )
        #expect(bearerEncrypted.isSecurityCodeProtected == true)
        #expect(bearerEncrypted.record2MimeType == SaltExchangeSecurityCodeCodec.nfcEncryptedMimeType)
        #expect(bearerEncrypted.strategy.fitsDirectlyOnNTAG215 == true)

        // Decode from NDEF -> detects encrypted payload first
        let decodedNDEF = CashuMoneyOrderCodec.decodeNDEFPayload(
            mimeType: bearerEncrypted.record2MimeType,
            payload: bearerEncrypted.record2Data,
            uriStrings: [bearerEncrypted.universalLinkURL]
        )
        guard case .encryptedWithSecurityCode(let envelopeBytes) = decodedNDEF else {
            Issue.record("Expected encryptedWithSecurityCode NDEF payload")
            return
        }

        // Transport string (`saltenc:`) parses cleanly in WalletQRPayloadParser
        let transportString = SaltExchangeSecurityCodeCodec.encodeTransportString(envelopeBytes)
        let qrParsed = WalletQRPayloadParser.parse(transportString)
        #expect(qrParsed?.suggestedRail == .ecash)
        if case .cashuEncryptedEnvelope(let parsedBytes) = qrParsed?.kind {
            #expect(parsedBytes == envelopeBytes)
        } else {
            Issue.record("WalletQRPayloadParser did not decode saltenc: string")
        }

        // Unlock with wrong code fails; unlock with right code yields exact token
        #expect(throws: SaltExchangeSecurityCodeError.incorrectSecurityCode) {
            _ = try CashuMoneyOrderCodec.unlockSecurityCodeEnvelope(envelopeBytes, code: "999999")
        }
        let unlocked = try CashuMoneyOrderCodec.unlockSecurityCodeEnvelope(envelopeBytes, code: "559102")
        guard case .inlineV4Token(let unlockedToken, _) = unlocked else {
            Issue.record("Expected unlocked V4 token")
            return
        }
        #expect(unlockedToken.totalAmount == 256)

        // Generated numeric codes meet length & digit invariants
        let generated = SaltExchangeSecurityCodeCodec.generateNumericCode(digits: 6)
        #expect(generated.count == 6)
        let allDigits = generated.allSatisfy(\.isNumber)
        #expect(allDigits == true)
    }

    // MARK: - 4. Universal On-Device Auth Policy (Default ON, Toggleable, Mandatory Recovery)

    @Test("Universal On-Device Auth defaults ON, blocks failed auth, bypasses transactions when OFF, and always guards recovery")
    func universalAuthPreferencesAndEnforcement() async throws {
        let prefs = makeIsolatedPrefs()
        #expect(prefs.requireAuthForAllTransactions == true)
        #expect(prefs.autoRedeemECashWhenOnline == true)

        var invokedActions: [SaltAuthAction] = []
        BiometricSpendAuthorizer.testAuthOverride = { action, _ in
            invokedActions.append(action)
            throw BiometricAuthError.userCancelledOrFailed("Cancelled by user")
        }
        defer { BiometricSpendAuthorizer.testAuthOverride = nil }

        // Default ON -> blocks sends, writes, claims, bluetooth transfers
        await #expect(throws: BiometricAuthError.userCancelledOrFailed("Cancelled by user")) {
            try await BiometricSpendAuthorizer.authorizeIfRequired(action: .send, reason: "Test", preferences: prefs)
        }
        await #expect(throws: BiometricAuthError.userCancelledOrFailed("Cancelled by user")) {
            try await BiometricSpendAuthorizer.authorizeIfRequired(action: .nfcCardWrite, reason: "Test", preferences: prefs)
        }
        await #expect(throws: BiometricAuthError.userCancelledOrFailed("Cancelled by user")) {
            try await BiometricSpendAuthorizer.authorizeIfRequired(action: .receiveOrClaim, reason: "Test", preferences: prefs)
        }
        #expect(invokedActions == [.send, .nfcCardWrite, .receiveOrClaim])

        // Turning toggle OFF allows frictionless offline sends/claims
        prefs.requireAuthForAllTransactions = false
        invokedActions.removeAll()
        try await BiometricSpendAuthorizer.authorizeIfRequired(action: .send, reason: "Offline send", preferences: prefs)
        try await BiometricSpendAuthorizer.authorizeIfRequired(action: .receiveOrClaim, reason: "Offline claim", preferences: prefs)
        try await BiometricSpendAuthorizer.authorizeIfRequired(action: .bluetoothTransfer, reason: "BLE send", preferences: prefs)
        #expect(invokedActions.isEmpty)

        // Seed recovery reveal remains MANDATORY even when transaction auth toggle is OFF
        await #expect(throws: BiometricAuthError.userCancelledOrFailed("Cancelled by user")) {
            try await BiometricSpendAuthorizer.authorizeIfRequired(action: .recoveryReveal, reason: "Reveal seed", preferences: prefs)
        }
        #expect(invokedActions == [.recoveryReveal])
    }

    // MARK: - 5. Automatic eCash Redemption (Offline Hold -> Online Auto-Settle)

    @Test("Automatic Redemption holds tokens safely on-device while offline and settles automatically when online")
    func automaticECashRedemptionOfflineToOnline() async throws {
        BiometricSpendAuthorizer.testAuthOverride = { _, _ in }
        defer { BiometricSpendAuthorizer.testAuthOverride = nil }

        let sender = try await makeIsolatedCashuService()
        _ = try await sender.mintZeroValueTestSats(amountSats: 1_024)
        let envelope = try await sender.prepareECashInstrument(
            recipientMode: .unlockedBearer,
            amountSats: 512,
            memo: "Offline Auto-Redeem Test",
            locktimeHours: nil,
            allowTestnetHardwareDemo: false,
            requireDeviceAuth: false
        )
        let token = try CashuTokenV4Codec.decodeTokenString(envelope.encodedTokenString!)

        let recipient = try await makeIsolatedCashuService()
        let prefs = makeIsolatedPrefs()
        let monitor = CashuAutoRedemptionMonitor.shared
        monitor.setOnlineForTesting(false)

        // 1. Offline import with Auto-Redemption ON -> stays safely on-device while offline
        let receipt = try await recipient.importIncomingTokenOffline(token, lock: nil, sourceDescription: "Offline NFC")
        #expect(recipient.totalBalanceSats == 0)
        #expect(recipient.pendingUnsettledReceiptIDs == [receipt.id])

        // Monitor sees offline -> does NOT redeem yet
        let whileOffline = await monitor.attemptAutoRedemptionIfEligible(target: recipient, preferences: prefs)
        #expect(whileOffline == 0)
        #expect(recipient.totalBalanceSats == 0)

        // 2. When Auto-Redemption is OFF even if online -> keeps tokens on-device
        prefs.autoRedeemECashWhenOnline = false
        monitor.setOnlineForTesting(true)
        let whileDisabled = await monitor.attemptAutoRedemptionIfEligible(target: recipient, preferences: prefs)
        #expect(whileDisabled == 0)
        #expect(recipient.totalBalanceSats == 0)

        // 3. Re-enable Auto-Redemption while online -> automatically redeems into settled sats!
        prefs.autoRedeemECashWhenOnline = true
        let settled = await monitor.attemptAutoRedemptionIfEligible(target: recipient, preferences: prefs)
        #expect(settled == 512)
        #expect(recipient.totalBalanceSats == 512)
        #expect(recipient.pendingUnsettledReceiptIDs.isEmpty)
    }

    // MARK: - 6. Direct P2P Bluetooth Transfers (Discovery, Encrypted Receive, Auth & ACK)

    @Test("SaltMeshCoordinator discovers peers via presence, accepts Security Code Bluetooth eCash, and confirms ACK")
    func directBluetoothTransferPresenceReceiveAndAck() async throws {
        BiometricSpendAuthorizer.testAuthOverride = { _, _ in }
        defer { BiometricSpendAuthorizer.testAuthOverride = nil }

        let meshDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("salt-bt-mesh-test-\(UUID().uuidString)", isDirectory: true)
        let coordinator = SaltMeshCoordinator(storageDirectory: meshDir, persistToDefaults: false)
        await coordinator.bootstrapIfNeeded()
        defer { coordinator.shutdownForTesting() }

        // 1. Peer presence packet updates discoveredTransferPeers with alias & P2PK key
        let peerIdentity = MeshIdentityKeypair()
        let peerP2PK = "03" + String(repeating: "cd", count: 32)
        let announcement = MeshPeerAnnouncement(
            displayAlias: "Alex's Salt iPhone",
            appNamespace: "salt",
            nodeHash: peerIdentity.peerHash,
            cashuP2PKPubkeyHex: peerP2PK,
            acceptsDirectTransfers: true
        )
        let presencePacket = OrchardPacket(
            kind: .peerPresence,
            ttl: 1,
            senderId: announcement.nodeHash,
            recipientId: nil,
            encryptedPayload: try announcement.encodeData(),
            appNamespace: "salt"
        )
        await coordinator.ingestPacketForTesting(presencePacket, fromPeerID: "ble-peer-uuid-1", via: .bleGATT, rssi: -46)

        #expect(coordinator.discoveredTransferPeers.count == 1)
        #expect(coordinator.discoveredTransferPeers.first?.displayName == "Alex's Salt iPhone")
        #expect(coordinator.discoveredTransferPeers.first?.cashuP2PKPubkeyHex == peerP2PK)

        // 2. Prepare a Security Code-encrypted bearer Cashu payload and deliver it over BLE to coordinator
        let senderWallet = try await makeIsolatedCashuService()
        _ = try await senderWallet.mintZeroValueTestSats(amountSats: 1_024)
        let encryptedCard = try await senderWallet.prepareECashInstrument(
            recipientMode: .unlockedBearer,
            amountSats: 128,
            memo: "BLE Coffee",
            locktimeHours: nil,
            securityCode: "246810",
            securityCodeProfile: .fastUnitTest,
            allowTestnetHardwareDemo: false,
            requireDeviceAuth: false
        )

        let financialPayload = MeshFinancialPayload(
            kind: .encryptedCashuEnvelope(
                sealedBase64: encryptedCard.record2Data.base64EncodedString(),
                isRecipientLocked: false,
                mintURL: senderWallet.activeMintURL,
                amountSatsHint: 128
            ),
            status: .transmitted
        )
        let inboundPacket = OrchardPacket(
            id: financialPayload.id,
            kind: .financialPayload,
            ttl: 2,
            senderId: announcement.nodeHash,
            recipientId: coordinator.localMeshNodeID,
            encryptedPayload: try financialPayload.encodeData(),
            appNamespace: "salt"
        )
        await coordinator.ingestPacketForTesting(inboundPacket, fromPeerID: "ble-peer-uuid-1", via: .bleGATT, rssi: -46)

        #expect(coordinator.pendingInboundBluetoothTransfers.count == 1)
        #expect(coordinator.pendingInboundBluetoothTransfers.first?.senderDisplayName == "Alex's Salt iPhone")
        #expect(coordinator.pendingInboundBluetoothTransfers.first?.requiresSecurityCode == true)

        let recipientWallet = try await makeIsolatedCashuService()
        let prefs = makeIsolatedPrefs()
        let monitor = CashuAutoRedemptionMonitor.shared
        monitor.setOnlineForTesting(true)

        // Wrong Security Code fails without accepting
        await #expect(throws: SaltExchangeSecurityCodeError.incorrectSecurityCode) {
            _ = try await coordinator.acceptInboundBluetoothTransfer(
                id: financialPayload.id,
                securityCode: "000000",
                cashuService: recipientWallet,
                preferences: prefs,
                monitor: monitor,
                requireDeviceAuth: true
            )
        }
        #expect(recipientWallet.totalBalanceSats == 0)

        // Correct Security Code unlocks, authenticates, imports, and auto-redeems +128 sats!
        let summary = try await coordinator.acceptInboundBluetoothTransfer(
            id: financialPayload.id,
            securityCode: "246810",
            cashuService: recipientWallet,
            preferences: prefs,
            monitor: monitor,
            requireDeviceAuth: true
        )
        #expect(summary.contains("128"))
        #expect(recipientWallet.totalBalanceSats == 128)
        #expect(coordinator.pendingInboundBluetoothTransfers.first?.isAccepted == true)

        // 3. Outbound transfer + signed ACK confirmation marks transfer delivered
        let peer = coordinator.discoveredTransferPeers[0]
        let outboundAddressPayload = MeshFinancialPayload(
            kind: .bitcoinAddress(address: "tb1qtestbluetoothaddress1234567890", network: "Bitcoin Signet"),
            status: .transmitted
        )
        let outboundID = try await coordinator.sendDirectBluetoothTransfer(
            payload: outboundAddressPayload,
            toPeer: peer,
            requireDeviceAuth: true,
            preferences: prefs
        )

        // Simulate authenticated ACK coming back from the recipient peer
        var ackPacket = OrchardPacket(
            kind: .ack,
            ttl: 2,
            senderId: peerIdentity.peerHash,
            recipientId: outboundID.uuidString,
            appNamespace: "salt"
        )
        ackPacket.senderPublicKeyBase64 = peerIdentity.signingPublicKeyBase64
        ackPacket.signature = try peerIdentity.sign(ackPacket.canonicalSignableBytes())

        await coordinator.ingestPacketForTesting(ackPacket, fromPeerID: "ble-peer-uuid-1", via: .bleGATT)
        #expect(coordinator.confirmedAckCount == 1)
        #expect(coordinator.outboundTransferStates[outboundID] == .deliveredToPeer(.bleGATT))
    }
}
