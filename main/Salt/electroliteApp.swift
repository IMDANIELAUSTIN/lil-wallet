//
//  electroliteApp.swift
//  Salt
//
//  Created by Daniel Lee Austin on 11/28/21.
//

import SwiftUI
import CoreData

@main
struct SaltApp: App {
    @StateObject private var appearance = Appearance()
    @StateObject private var wallet = Wallet()
    @StateObject private var mediaPlayer = MediaPlayerManager()
    @StateObject private var mediaArchive = MediaArchiveStore()
    @StateObject private var transcodeManager = MediaTranscodeManager()
    let persistenceController = PersistenceController.shared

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
                    handleIncomingMediaURL(incomingURL)
                }
        }
    }

    private func handleIncomingMediaURL(_ url: URL) {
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
