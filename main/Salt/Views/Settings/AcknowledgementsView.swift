//
//  AcknowledgementsView.swift
//  Salt
//
//  Created by Daniel Lee Austin on 11/14/26.
//

import SwiftUI

/// Attributions view preserving Salt's Data & Contributor credits alongside open-source frameworks.
struct AcknowledgementsView: View {
    @EnvironmentObject var appearance: Appearance

    private struct CreditItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let badge: String
        let badgeColor: Color
        let description: String
        let attributionNote: String
        let linkLabel: String
        let linkURL: String
    }

    private let dataProviders: [CreditItem] = [
        CreditItem(
            id: "zerion",
            title: "Zerion",
            subtitle: "Portfolio & Transaction Stream API",
            badge: "Data Provider",
            badgeColor: .blue,
            description: "Real-time Ethereum token balances, historical pricing, and live address transaction feeds powering Salt's Home and Activity screens.",
            attributionNote: "Zerion Developer Documentation.",
            linkLabel: "Docs",
            linkURL: "https://docs.zerion.io"
        ),
        CreditItem(
            id: "opensea",
            title: "OpenSea",
            subtitle: "NFT & Digital Objects API v2",
            badge: "Data Provider",
            badgeColor: .indigo,
            description: "On-chain collectible metadata, artwork resolution, and trait indexing for Salt's Objects gallery.",
            attributionNote: "OpenSea Developer Documentation.",
            linkLabel: "Docs",
            linkURL: "https://docs.opensea.io"
        ),
        CreditItem(
            id: "ens",
            title: "Ethereum Name Service (ENS)",
            subtitle: "Decentralized Domain Resolution",
            badge: "Open Standard",
            badgeColor: .teal,
            description: "Human-readable .eth name resolution mapping readable handles to Ethereum wallet addresses.",
            attributionNote: "Open ENS protocol specification.",
            linkLabel: "Website",
            linkURL: "https://ens.domains"
        )
    ]

    private let openSourceLibraries: [CreditItem] = [
        CreditItem(
            id: "socketio",
            title: "Socket.IO Client Swift",
            subtitle: "Socket.IO Contributors",
            badge: "MIT License",
            badgeColor: .green,
            description: "Real-time bidirectional event-based WebSocket client powering live Zerion portfolio and activity updates.",
            attributionNote: "Open-source Swift package.",
            linkLabel: "License",
            linkURL: "https://github.com/socketio/socket.io-client-swift"
        ),
        CreditItem(
            id: "starscream",
            title: "Starscream",
            subtitle: "Dalton Cherry",
            badge: "Apache 2.0",
            badgeColor: .orange,
            description: "Conforming WebSocket client library in Swift supporting RFC 6455 transport.",
            attributionNote: "Apache License 2.0.",
            linkLabel: "License",
            linkURL: "https://github.com/daltoniam/Starscream"
        ),
        CreditItem(
            id: "open-protocols",
            title: "Bitcoin, Cashu & Ethereum Specs",
            subtitle: "Open Protocol Communities",
            badge: "Open Standards",
            badgeColor: .purple,
            description: "Public specifications including Cashu NUTs, Bitcoin Core consensus documentation, and Ethereum ERC token standards.",
            attributionNote: "Public open-source specifications.",
            linkLabel: "Cashu",
            linkURL: "https://cashu.space"
        )
    ]

    private let contributors: [CreditItem] = [
        CreditItem(
            id: "daniel-austin",
            title: "Daniel Lee Austin",
            subtitle: "Creator & Lead Engineer",
            badge: "Contributor",
            badgeColor: .mint,
            description: "Designed and built Salt for fast, minimalist tracking of digital currencies and on-chain objects on iOS.",
            attributionNote: "@imdanielaustin",
            linkLabel: "Profile",
            linkURL: "https://twitter.com/imdanielaustin"
        )
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SettingsHeaderCard(
                    symbol: "checkmark.seal.fill",
                    symbolColor: .blue,
                    title: "Acknowledgements & Credits",
                    subtitle: "Data Providers • Open Source • Contributors"
                )

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(.green)
                        Text("Local-First & Zero Tracking Commitment")
                            .font(.subheadline.bold())
                            .foregroundStyle(Color.appPrimary)
                    }

                    Text("Salt runs locally on your device with zero third-party analytics or ad tracking SDKs, connecting only to the blockchain data APIs required to display your wallets.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                creditSection(title: "DATA & MARKET INFRASTRUCTURE", items: dataProviders)
                creditSection(title: "OPEN-SOURCE LIBRARIES & PROTOCOLS", items: openSourceLibraries)

                VStack(alignment: .leading, spacing: 12) {
                    Text("MEDIA ENGINE LEGAL")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    NavigationLink {
                        FFmpegLegalView()
                            .environmentObject(appearance)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.rectangle.on.rectangle.fill")
                                .foregroundStyle(.blue)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("FFmpeg 9 Legal & Source")
                                    .font(.headline)
                                    .foregroundStyle(Color.appPrimary)
                                Text("LGPL notices, source and relinking information")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                creditSection(title: "CONTRIBUTORS", items: contributors)

                Spacer(minLength: 24)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
        .fontDesign(appearance.getAppFont())
    }

    @ViewBuilder
    private func creditSection(title: String, items: [CreditItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            ForEach(items) { item in
                SettingsAttributionCard(
                    title: item.title,
                    subtitle: item.subtitle,
                    badge: item.badge,
                    badgeColor: item.badgeColor,
                    description: item.description,
                    attributionNote: item.attributionNote,
                    linkLabel: item.linkLabel,
                    linkURL: item.linkURL
                )
            }
        }
    }
}

/// Distribution notices and source/relinking information for the bundled media engine.
struct FFmpegLegalView: View {
    @EnvironmentObject private var appearance: Appearance

    private struct BundledComplianceDoc: Identifiable {
        let id: String
        let title: String
        let relativePath: String
    }

    private let primaryDocs: [BundledComplianceDoc] = [
        BundledComplianceDoc(id: "notice", title: "FFmpeg & FFmpegKitNext Notice", relativePath: "NOTICE.md"),
        BundledComplianceDoc(id: "build", title: "Build & Corresponding Source", relativePath: "BUILD-AND-SOURCE.md"),
        BundledComplianceDoc(id: "relink", title: "Relinking Instructions", relativePath: "RELINKING.md"),
        BundledComplianceDoc(id: "checklist", title: "Release Compliance Checklist", relativePath: "RELEASE-CHECKLIST.md"),
        BundledComplianceDoc(id: "lgpl21", title: "FFmpeg LGPL 2.1 License", relativePath: "Licenses/FFmpeg-LGPL-2.1.txt"),
        BundledComplianceDoc(id: "lgpl3", title: "FFmpeg LGPL 3.0 License", relativePath: "Licenses/FFmpeg-LGPL-3.0.txt"),
        BundledComplianceDoc(id: "kit-lgpl3", title: "FFmpegKitNext LGPL 3.0 License", relativePath: "Licenses/FFmpegKitNext-LGPL-3.0.txt"),
        BundledComplianceDoc(id: "gpl3", title: "GNU GPL 3.0 Reference Text", relativePath: "Licenses/GPL-3.0.txt")
    ]

    private let incorporatedLibraries = [
        "FFmpeg 9.0.2", "FFmpegKitNext 9.0.2", "dav1d", "SVT-AV1",
        "libvpx", "VVenc", "Opus", "libass", "zimg", "SoX Resampler",
        "OpenSSL", "SRT", "JPEG XL", "FreeType", "FriBidi", "HarfBuzz",
        "Fontconfig", "libpng", "Expat"
    ]

    var body: some View {
        List {
            Section {
                Label("FFmpeg 9.0.2", systemImage: "play.rectangle.on.rectangle.fill")
                    .font(.headline)
                Text("Salt uses FFmpeg and FFmpegKitNext for media inspection, playback, and transcoding. FFmpeg is copyright the FFmpeg developers.")
                LabeledContent("FFmpeg configuration", value: "LGPL v3 compatible")
                LabeledContent("GPL components", value: "Disabled")
                LabeledContent("Nonfree components", value: "Disabled")
            } header: {
                Text("Prominent Notice")
            }

            Section("License") {
                Text("FFmpeg is licensed under the GNU Lesser General Public License, version 2.1 or later. FFmpegKitNext is licensed under the GNU Lesser General Public License, version 3. Exact license texts accompany this application.")
                Link("FFmpeg licensing information", destination: URL(string: "https://ffmpeg.org/legal.html")!)
                Link("GNU LGPL version 2.1", destination: URL(string: "https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html")!)
                Link("GNU LGPL version 3", destination: URL(string: "https://www.gnu.org/licenses/lgpl-3.0.html")!)
            }

            Section("Source Code") {
                Text("The complete unmodified upstream source and Salt's reproducible build integration are available at these locations.")
                Link("FFmpeg 9.0.2 source archive", destination: URL(string: "https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz")!)
                Link("FFmpegKitNext 9.0.2 source", destination: URL(string: "https://github.com/arthenica/ffmpeg-kit-next/tree/v9.0.2")!)
                Link("Salt build and relinking materials", destination: URL(string: "https://github.com/IMDANIELAUSTIN/lil-wallet")!)
            }

            Section("Modification and Relinking") {
                Text("Salt links FFmpeg as separate XCFrameworks through its SaltFFmpeg Swift package. A modified compatible FFmpeg can be rebuilt with Scripts/build-ffmpeg-ios.sh, substituted in LocalPackages/SaltFFmpeg, and linked into a new Salt build.")
                Text("Apple requires the newly built application to be signed with your own Apple development or distribution identity before installation. Salt does not prohibit reverse engineering when needed to debug modifications to LGPL-covered libraries.")
            }

            Section("Incorporated Libraries") {
                ForEach(incorporatedLibraries, id: \.self) { library in
                    Text(library)
                }
            }

            Section("Codec and Patent Notice") {
                Text("Media codecs, container formats, transport protocols, and cryptographic implementations may be covered by patents or other rights in some territories. This distribution does not grant a patent license. Distributors should evaluate enabled features, intended uses, and distribution territories with qualified counsel or applicable licensing pools.")
            }

            Section {
                Text("Matching Salt source revisions and build/relinking scripts accompany each binary release. This implementation supports compliance but is not a substitute for jurisdiction-specific legal review.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Compliance & Legal Review")
            }

            Section("Bundled Notices & Exact License Texts") {
                ForEach(primaryDocs) { doc in
                    NavigationLink(doc.title) {
                        BundledComplianceTextView(title: doc.title, relativePath: doc.relativePath)
                    }
                }
            }
        }
        .navigationTitle("FFmpeg Legal")
        .navigationBarTitleDisplayMode(.inline)
        .fontDesign(appearance.getAppFont())
    }
}

private struct BundledComplianceTextView: View {
    let title: String
    let relativePath: String

    private var textContent: String {
        if let root = Bundle.main.url(forResource: "FFmpegCompliance", withExtension: nil) {
            let fileURL = root.appendingPathComponent(relativePath)
            if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                return text
            }
        }
        return "Bundled compliance file (\(relativePath)) is available in Documentation/FFmpegCompliance/ in the matching Salt source release."
    }

    var body: some View {
        ScrollView {
            Text(textContent)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
