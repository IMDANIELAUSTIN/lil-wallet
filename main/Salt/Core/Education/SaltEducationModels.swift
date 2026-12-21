//
//  SaltEducationModels.swift
//  Salt
//
//  Data models for Salt Academy lessons, Mastery Checks, Salt Points, and redeemable NFT Medals.
//

import Foundation
import CryptoKit

enum SaltLessonTrack: String, CaseIterable, Identifiable, Codable, Sendable {
    case foundations = "Foundations"
    case digitalRails = "Digital Rails"
    case crossAssetUtility = "Cross-Asset Utility"

    var id: String { rawValue }
}

struct SaltComparisonRow: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let label: String
    let harborRole: String
    let utilityScope: String
    let example: String
}

struct SaltLessonChapter: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let number: Int
    let title: String
    let summary: String
    let paragraphs: [String]
    let harborAllegory: String
    let comparisonRows: [SaltComparisonRow]
    let utilitarianTakeaway: String
}

struct SaltQuizQuestion: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let prompt: String
    let options: [String]
    let correctIndex: Int
    let explanation: String
}

struct SaltLesson: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let track: SaltLessonTrack
    let readingMinutes: Int
    let pointReward: Int
    let symbolName: String
    let accentAppColor: AppColor
    let allegoryBanner: String
    let keyTakeaways: [String]
    let chapters: [SaltLessonChapter]
    let quiz: [SaltQuizQuestion]
}

enum SaltMedalTier: String, Codable, Hashable, Sendable {
    case bronze = "Bronze"
    case silver = "Silver"
    case gold = "Gold"
    case obsidian = "Obsidian"
}

struct SaltMedalDefinition: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let symbolName: String
    let primaryHex: String
    let secondaryHex: String
    let pointCost: Int
    let requiredLessonIDs: [String]
    let tier: SaltMedalTier
    let description: String
}

enum MedalMintStatus: String, Codable, Hashable, Sendable {
    case localCollectible
    case minting
    case mintedOnChain
    case standbyReceipt

    var displayLabel: String {
        switch self {
        case .localCollectible: return "Gallery Collectible"
        case .minting: return "Minting…"
        case .mintedOnChain: return "Minted On-Chain"
        case .standbyReceipt: return "Attested Receipt (Standby)"
        }
    }
}

struct EarnedSaltMedal: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let definitionID: String
    let title: String
    let subtitle: String
    let description: String
    let earnedAt: Date
    let verificationDigestHex: String
    let svgDataURL: String
    var onChainStatus: MedalMintStatus
    var chainTxHash: String?
    var network: String

    func toOpenSeaAsset() -> OpenSeaAsset {
        let stableId = Self.deterministicNumericID(from: definitionID)
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "MM/dd/yyyy"
        let formattedDate = dateFormatter.string(from: earnedAt)
        let shortDigest = String(verificationDigestHex.prefix(12))

        var traits: [OpenSeaAssetTrait] = [
            OpenSeaAssetTrait(trait_type: "Issuer", value: "Salt Academy"),
            OpenSeaAssetTrait(trait_type: "Status", value: onChainStatus.displayLabel),
            OpenSeaAssetTrait(trait_type: "Verification", value: "sha256:\(shortDigest)…"),
            OpenSeaAssetTrait(trait_type: "Earned", value: formattedDate)
        ]
        if let chainTxHash, !chainTxHash.isEmpty {
            traits.append(OpenSeaAssetTrait(trait_type: "Tx Hash", value: String(chainTxHash.prefix(14)) + "…"))
        }

        return OpenSeaAsset(
            id: stableId,
            image_url: svgDataURL,
            name: title,
            external_link: "https://saltwallet.app/academy",
            traits: traits,
            description: "\(description) Verified by Salt Academy (\(subtitle)).",
            permalink: "https://saltwallet.app/medals/\(definitionID)",
            creator_name: "Salt Academy",
            release_date: formattedDate,
            collection_name: "Salt Academy Medals",
            token_standard: "ERC-721",
            contract_address: "0x5A17AcaDe1000000000000000000000000000001",
            network: network
        )
    }

    private static func deterministicNumericID(from key: String) -> Int {
        let digest = SHA256.hash(data: Data(key.utf8))
        let bytes = Array(digest.prefix(4))
        let raw = (Int(bytes[0]) << 24) | (Int(bytes[1]) << 16) | (Int(bytes[2]) << 8) | Int(bytes[3])
        return 50_000 + abs(raw % 900_000)
    }
}

enum SaltMedalSVGGenerator {
    static func makeDataURL(
        title: String,
        subtitle: String,
        primaryHex: String,
        secondaryHex: String,
        tierLabel: String
    ) -> String {
        let safeTitle = xmlEscaped(title)
        let safeSubtitle = xmlEscaped(subtitle)
        let safeTier = xmlEscaped(tierLabel.uppercased())
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400" width="400" height="400">
          <defs>
            <linearGradient id="bg" x1="0%" y1="0%" x2="100%" y2="100%">
              <stop offset="0%" stop-color="\(primaryHex)"/>
              <stop offset="100%" stop-color="\(secondaryHex)"/>
            </linearGradient>
          </defs>
          <rect width="400" height="400" rx="48" fill="url(#bg)"/>
          <circle cx="200" cy="175" r="96" fill="none" stroke="#ffffff" stroke-opacity="0.9" stroke-width="10"/>
          <rect x="148" y="123" width="104" height="104" rx="22" fill="#ffffff" fill-opacity="0.16" stroke="#ffffff" stroke-width="4"/>
          <text x="200" y="185" font-family="-apple-system, sans-serif" font-size="22" font-weight="700" fill="#ffffff" text-anchor="middle">\(safeTier)</text>
          <text x="200" y="318" font-family="-apple-system, sans-serif" font-size="24" font-weight="700" fill="#ffffff" text-anchor="middle">\(safeTitle)</text>
          <text x="200" y="348" font-family="-apple-system, sans-serif" font-size="15" font-weight="500" fill="#ffffff" fill-opacity="0.82" text-anchor="middle">\(safeSubtitle)</text>
        </svg>
        """
        let encoded = svg.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        return "data:image/svg+xml;utf8,\(encoded)"
    }

    private static func xmlEscaped(_ input: String) -> String {
        input
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
