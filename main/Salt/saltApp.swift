//
//  SaltApp.swift
//  Salt
//
//  Created by Daniel Lee Austin on 11/28/21.
//

import SwiftUI
import CoreData
import UIKit
import UserNotifications

final class SaltAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        application.registerForRemoteNotifications()
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let tokenHex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task {
            await SaltBackendClient.shared.registerAPNsToken(tokenHex)
            await SaltMeshCoordinator.shared.registerAPNsTokenIfAuthorized(tokenHex)
        }
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        let txId = userInfo["txId"] as? String
        let status = userInfo["status"] as? String
        let chainTxHash = userInfo["chainTxHash"] as? String

        if let status {
            var payload: [String: String] = ["status": status]
            if let txId { payload["txId"] = txId }
            if let chainTxHash { payload["chainTxHash"] = chainTxHash }
            NotificationCenter.default.post(
                name: .saltRemoteTransferUpdate,
                object: nil,
                userInfo: payload
            )
            completionHandler(.newData)
            return
        }

        let isBlindWake = (userInfo["orchard_wake_kind"] as? String) == "dm" ||
            ((userInfo["wake"] as? [AnyHashable: Any])?["kind"] as? String) == "encrypted_message"
        if isBlindWake {
            let wakeSnapshot: [String: String] = ["orchard_wake_kind": "dm"]
            Task { @MainActor in
                let handled = await SaltMeshCoordinator.shared.handleRemoteNotification(wakeSnapshot)
                completionHandler(handled ? .newData : .noData)
            }
        } else {
            completionHandler(.noData)
        }
    }
}

@main
struct SaltApp: App {
    @UIApplicationDelegateAdaptor(SaltAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var appearance = Appearance()
    @StateObject private var wallet = Wallet()
    @StateObject private var mediaPlayer = MediaPlayerManager()
    @StateObject private var mediaArchive = MediaArchiveStore()
    @StateObject private var transcodeManager = MediaTranscodeManager()
    let persistenceController = PersistenceController.shared

    init() {
        SaltTipCoordinator.shared.configureTipKit()
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            CashuAutoRedemptionMonitor.shared.startMonitoring()
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(wallet)
                .environmentObject(appearance)
                .environmentObject(mediaPlayer)
                .environmentObject(mediaArchive)
                .environmentObject(transcodeManager)
                .environment(\.managedObjectContext, persistenceController.container.viewContext)
                .onAppear {
                    transcodeManager.archiveStore = mediaArchive
                }
                .onOpenURL { incomingURL in
                    handleIncomingURL(incomingURL)
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let webURL = activity.webpageURL {
                        handleIncomingURL(webURL)
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task { @MainActor in
                            _ = await CashuAutoRedemptionMonitor.shared.attemptAutoRedemptionIfEligible()
                        }
                    }
                }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "salt", url.host?.lowercased() == "plaid-callback" {
            Task { @MainActor in
                await PlaidPortfolioService.shared.handlePlaidCallbackURL(url)
            }
            return
        }
        if let payCardPayload = MultiAddressNFCCardCodec.decodeUniversalLink(url) {
            NotificationCenter.default.post(name: .saltTapToPayCardLink, object: payCardPayload)
            return
        }
        let lowerPath = url.path.lowercased()
        let lowerHost = url.host?.lowercased() ?? ""
        if lowerPath.contains("/ecash") || lowerHost.contains("saltwallet") || url.scheme?.lowercased() == "salt" {
            NotificationCenter.default.post(name: .saltMoneyOrderUniversalLink, object: url)
            return
        }

        Task { @MainActor in
            if url.isFileURL {
                if let record = try? await mediaArchive.importLocalFile(from: url, origin: .importedFile, markArchived: true),
                   let playable = mediaArchive.mediaItem(for: record) {
                    mediaPlayer.play(playable, queue: mediaArchive.playableMediaItems, autoExpand: true)
                }
            } else {
                let raw = url.absoluteString
                if let record = try? await mediaArchive.importStreamURL(raw),
                   let playable = mediaArchive.mediaItem(for: record) {
                    mediaPlayer.play(playable, queue: mediaArchive.playableMediaItems, autoExpand: true)
                }
            }
        }
    }
}
