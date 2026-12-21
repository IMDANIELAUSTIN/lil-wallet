//
//  FFmpegComplianceBundleTests.swift
//  SaltTests
//
//  Verifies that FFmpeg/LGPL compliance notices, relinking instructions, and exact license texts
//  are bundled inside `Salt.app/FFmpegCompliance` at runtime.
//

import Foundation
import Testing
@testable import Salt

@Suite("FFmpeg & LGPL Bundle Compliance")
struct FFmpegComplianceBundleTests {
    @Test("Salt.app bundles FFmpegCompliance notices, relinking docs, and exact LGPL texts")
    func bundledComplianceFilesExist() throws {
        let root = try #require(Bundle.main.url(forResource: "FFmpegCompliance", withExtension: nil))

        let requiredRelativePaths = [
            "NOTICE.md",
            "BUILD-AND-SOURCE.md",
            "RELINKING.md",
            "RELEASE-CHECKLIST.md",
            "Licenses/FFmpeg-LGPL-2.1.txt",
            "Licenses/FFmpeg-LGPL-3.0.txt",
            "Licenses/FFmpegKitNext-LGPL-3.0.txt",
            "Licenses/GPL-3.0.txt"
        ]

        for relPath in requiredRelativePaths {
            let fileURL = root.appendingPathComponent(relPath)
            #expect(FileManager.default.fileExists(atPath: fileURL.path), "Missing bundled file: \(relPath)")
            let contents = try String(contentsOf: fileURL, encoding: .utf8)
            #expect(!contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty bundled file: \(relPath)")
        }

        let noticeText = try String(contentsOf: root.appendingPathComponent("NOTICE.md"), encoding: .utf8)
        #expect(noticeText.contains("CONFIG_GPL=0"))
        #expect(noticeText.contains("CONFIG_NONFREE=0"))
        #expect(noticeText.contains("CONFIG_VERSION3=1"))
    }
}
