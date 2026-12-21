//
//  SaltAcademyAndMedalsTests.swift
//  SaltTests
//

import Foundation
import Testing
@testable import Salt

@Suite("Salt Academy Curriculum, Points & NFT Medals")
struct SaltAcademyAndMedalsTests {
    @Test("Curriculum catalog includes all 7 lessons and the 4-chapter Portfolio Core Lesson")
    func curriculumCatalogStructure() {
        #expect(SaltCurriculumCatalog.allLessons.count == 7)
        #expect(SaltCurriculumCatalog.allMedals.count == 4)

        let portfolio = SaltCurriculumCatalog.lesson(id: SaltCurriculumCatalog.portfolioLessonID)
        #expect(portfolio != nil)
        #expect(portfolio?.chapters.count == 4)
        #expect(portfolio?.chapters[0].title.localizedCaseInsensitiveContains("Blockchain") == true)
        #expect(portfolio?.chapters[1].title.localizedCaseInsensitiveContains("Bitcoin") == true)
        #expect(portfolio?.chapters[2].comparisonRows.count == 4)
        #expect(portfolio?.chapters[3].title.localizedCaseInsensitiveContains("US Treasury") == true)
    }

    @Test("SaltAcademyStore awards points idempotently and redeems verifiable Gallery NFT Medals")
    @MainActor
    func academyPointsAndMedalRedemption() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("salt-academy-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = SaltAcademyStore(storageURL: tempURL)
        #expect(store.availablePoints == 0)

        let firstAward = store.awardMilestone(key: "onboarding.completed", points: 50)
        let duplicateAward = store.awardMilestone(key: "onboarding.completed", points: 50)
        #expect(firstAward == true)
        #expect(duplicateAward == false)
        #expect(store.availablePoints == 50)

        let portfolioLesson = try #require(SaltCurriculumCatalog.lesson(id: SaltCurriculumCatalog.portfolioLessonID))
        let quizOutcome = store.submitQuizResult(lesson: portfolioLesson, correctCount: portfolioLesson.quiz.count)
        #expect(quizOutcome.passed == true)
        #expect(quizOutcome.pointsAwarded == portfolioLesson.pointReward)
        #expect(store.availablePoints == 50 + portfolioLesson.pointReward)

        let apprenticeMedal = try #require(SaltCurriculumCatalog.allMedals.first { $0.id == "medal-harbor-apprentice" })
        let earned = try store.redeemMedal(apprenticeMedal)
        #expect(store.availablePoints == 50 + portfolioLesson.pointReward - apprenticeMedal.pointCost)
        #expect(earned.verificationDigestHex.count == 64)
        #expect(earned.svgDataURL.hasPrefix("data:image/svg+xml;utf8,"))

        let asset = earned.toOpenSeaAsset()
        #expect(asset.name == apprenticeMedal.title)
        #expect(asset.collection_name == "Salt Academy Medals")
        #expect(asset.token_standard == "ERC-721")
        #expect(store.earnedMedalAssets.count == 1)
    }
}
