//
//  SupportCenterView.swift
//  Salt
//
//  Created by Daniel Lee Austin on 11/14/26.
//

import SwiftUI

/// Help and FAQ sheet tailored to Salt wallet management, objects, and appearance settings.
struct SupportCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var appearance: Appearance

    private let faqItems: [(question: String, answer: String)] = [
        (
            "How do I add or switch Ethereum wallets?",
            "Open Settings and tap the + button (or open Wallets) to enter any 0x Ethereum address or .eth ENS name. Tap any saved wallet inside Wallets to switch your active portfolio view."
        ),
        (
            "How do portfolio tokens and live activity update?",
            "Salt streams token balances, pricing, and transaction activity via Zerion. Pull to refresh on Home or Objects anytime to reload balances and recent transfers."
        ),
        (
            "Why do I see demo NFTs in Objects?",
            "When no OpenSea v2 API key is configured under Settings ▸ NFT API, Salt automatically displays sample digital objects. Paste your own OpenSea v2 API key to load your wallet's live collectibles."
        ),
        (
            "Does Salt store private keys or seed phrases?",
            "No. Salt operates as a read-only watch wallet using public Ethereum addresses and ENS names stored locally on your device. Private keys and seed phrases are never requested or stored."
        ),
        (
            "How can I customize appearance or remove a wallet?",
            "Choose your preferred accent Color and Font design (Regular, Rounded, Monospaced, or Serif) in Settings ▸ Appearance. Swipe left on any wallet row in Settings or Wallets to delete it."
        ),
        (
            "Where can I find FFmpeg source code and LGPL relinking info?",
            "Salt bundles FFmpeg 9.0.2 (LGPL v2.1+) and FFmpegKitNext 9.0.2 (LGPL v3.0) as dynamic XCFrameworks with GPL/nonfree disabled. Matching Salt source revisions and relinking scripts are published alongside every release."
        )
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SettingsHeaderCard(
                        symbol: "questionmark.circle.fill",
                        symbolColor: .blue,
                        title: "Support Center",
                        subtitle: "Help, Documentation & FAQs",
                        badgeText: "Wallet & Digital Objects Guide",
                        badgeColor: .blue
                    )

                    ForEach(faqItems, id: \.question) { item in
                        SettingsFAQCard(question: item.question, answer: item.answer)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Label("FFmpeg 9.0.2 & Open-Source Source Notice", systemImage: "play.rectangle.on.rectangle.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(Color.appPrimary)

                        Text("Salt uses FFmpeg 9.0.2 (LGPL v2.1+) and FFmpegKitNext 9.0.2 (LGPL v3.0) with GPL and nonfree components disabled. Matching Salt source revisions and relinking materials are published alongside every binary release.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        NavigationLink {
                            FFmpegLegalView()
                                .environmentObject(appearance)
                        } label: {
                            Label("View Bundled Licenses & Relinking Guide", systemImage: "doc.text.fill")
                                .font(.caption.weight(.semibold))
                        }

                        Link("Matching Salt Source Releases", destination: URL(string: "https://github.com/IMDANIELAUSTIN/lil-wallet/releases")!)
                            .font(.caption.weight(.semibold))

                        Link("Official FFmpeg Compliance Checklist", destination: URL(string: "https://ffmpeg.org/legal.html")!)
                            .font(.caption.weight(.semibold))

                        Text("This implementation supports compliance but is not a substitute for jurisdiction-specific legal review.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    Spacer(minLength: 24)
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Support Center")
            .navigationBarTitleDisplayMode(.inline)
            .fontDesign(appearance.getAppFont())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.appPrimary)
                }
            }
        }
    }
}
