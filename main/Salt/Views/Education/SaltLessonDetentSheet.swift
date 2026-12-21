//
//  SaltLessonDetentSheet.swift
//  Salt
//
//  Expandable .medium -> .large detent sheet with a NavigationStack hosting
//  the Salt Harbor lesson overview, deep-dive chapters, comparison matrices,
//  and non-punitive Mastery Check quizzes that award Salt Points.
//

import SwiftUI

struct SaltLessonDetentSheet: View {
    let lesson: SaltLesson

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance

    @State private var selectedDetent: PresentationDetent = .medium
    @State private var academyStore = SaltAcademyStore.shared

    var body: some View {
        let appFont = appearance.getAppFont()
        let appColor = appearance.currentAppColor
        let accentInk = SaltAccessiblePalette.accessibleAccentText(
            for: lesson.accentAppColor,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    lessonHeroHeader(appFont: appFont, accentInk: accentInk)

                    if selectedDetent == .medium {
                        Button {
                            OrchardMotion.perform(.selection, animation: OrchardMotion.standard) {
                                selectedDetent = .large
                            }
                        } label: {
                            Label("Expand Full Lesson", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.system(.subheadline, design: appFont).weight(.semibold))
                        }
                        .buttonStyle(SaltProminentButtonStyle(appColor: appColor, fullWidth: true))
                    }

                    allegoryCard(appFont: appFont, accentInk: accentInk)

                    keyTakeawaysCard(appFont: appFont, accentInk: accentInk)

                    chaptersSection(appFont: appFont, accentInk: accentInk)

                    masteryCheckCard(appFont: appFont, accentInk: accentInk)

                    Button {
                        dismiss()
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(200))
                            SaltTipCoordinator.shared.showAcademyHub = true
                        }
                    } label: {
                        HStack {
                            Label("View Salt Points & NFT Medals", systemImage: "medal.fill")
                                .font(.system(.subheadline, design: appFont).weight(.semibold))
                            Spacer()
                            Text("\(academyStore.availablePoints) pts")
                                .font(.system(.caption, design: .rounded).weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, fullWidth: true))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(lesson.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.system(.body, design: appFont).weight(.semibold))
                }
            }
            .navigationDestination(for: SaltLessonChapter.self) { chapter in
                SaltLessonChapterDetailView(
                    lesson: lesson,
                    chapter: chapter,
                    onRequestExpand: {
                        selectedDetent = .large
                    }
                )
                .environmentObject(appearance)
            }
            .navigationDestination(for: String.self) { destinationID in
                if destinationID == "quiz-\(lesson.id)" {
                    SaltLessonQuizView(lesson: lesson)
                        .environmentObject(appearance)
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $selectedDetent)
        .presentationDragIndicator(.visible)
        .asymmetricSheetCorners()
        .fontDesign(appFont)
    }

    @ViewBuilder
    private func lessonHeroHeader(appFont: Font.Design, accentInk: Color) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(accentInk.opacity(0.14))
                    .frame(width: 48, height: 48)
                Image(systemName: lesson.symbolName)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accentInk)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(lesson.track.rawValue)
                        .font(.system(.caption2, design: appFont).weight(.bold))
                        .foregroundStyle(accentInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(accentInk.opacity(0.12), in: Capsule())

                    Text("\(lesson.readingMinutes) min")
                        .font(.system(.caption2, design: appFont).weight(.medium))
                        .foregroundStyle(.secondary)

                    Text("+\(lesson.pointReward) pts")
                        .font(.system(.caption2, design: .rounded).weight(.bold))
                        .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                }

                Text(lesson.subtitle)
                    .font(.system(.subheadline, design: appFont))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private func allegoryCard(appFont: Font.Design, accentInk: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("The Salt Harbor Allegory", systemImage: "sailboat.fill")
                .font(.system(.caption, design: appFont).weight(.bold))
                .foregroundStyle(accentInk)

            Text(lesson.allegoryBanner)
                .font(.system(.footnote, design: appFont))
                .foregroundStyle(Color.appPrimary)
                .lineSpacing(3)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accentInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(accentInk.opacity(0.22), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func keyTakeawaysCard(appFont: Font.Design, accentInk: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Key Takeaways")
                .font(.system(.subheadline, design: appFont).weight(.bold))
                .foregroundStyle(Color.appPrimary)

            ForEach(lesson.keyTakeaways, id: \.self) { point in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(accentInk)
                        .padding(.top, 2)
                    Text(point)
                        .font(.system(.footnote, design: appFont))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func chaptersSection(appFont: Font.Design, accentInk: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Chapters")
                .font(.system(.subheadline, design: appFont).weight(.bold))
                .foregroundStyle(Color.appPrimary)

            ForEach(lesson.chapters) { chapter in
                let isDone = academyStore.completedChapterIDs.contains(chapter.id)
                NavigationLink(value: chapter) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(isDone ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast).opacity(0.16) : accentInk.opacity(0.12))
                                .frame(width: 32, height: 32)
                            if isDone {
                                Image(systemName: "checkmark")
                                    .font(.caption.bold())
                                    .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                            } else {
                                Text("\(chapter.number)")
                                    .font(.system(.caption, design: .rounded).weight(.bold))
                                    .foregroundStyle(accentInk)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(chapter.title)
                                .font(.system(.subheadline, design: appFont).weight(.semibold))
                                .foregroundStyle(Color.appPrimary)
                                .multilineTextAlignment(.leading)
                            Text(chapter.summary)
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func masteryCheckCard(appFont: Font.Design, accentInk: Color) -> some View {
        let passed = academyStore.passedQuizLessonIDs.contains(lesson.id)
        let positive = SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)

        NavigationLink(value: "quiz-\(lesson.id)") {
            HStack(spacing: 12) {
                Image(systemName: passed ? "checkmark.seal.fill" : "sparkles")
                    .font(.title2)
                    .foregroundStyle(passed ? positive : accentInk)

                VStack(alignment: .leading, spacing: 2) {
                    Text(passed ? "Mastery Check Passed" : "Complete Mastery Check")
                        .font(.system(.subheadline, design: appFont).weight(.bold))
                        .foregroundStyle(Color.appPrimary)
                    Text(passed ? "Earned +\(lesson.pointReward) Salt Points" : "Answer \(lesson.quiz.count) quick questions to earn +\(lesson.pointReward) Salt Points")
                        .font(.system(.caption, design: appFont))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder((passed ? positive : accentInk).opacity(0.35), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct SaltLessonChapterDetailView: View {
    let lesson: SaltLesson
    let chapter: SaltLessonChapter
    let onRequestExpand: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance
    @State private var academyStore = SaltAcademyStore.shared

    var body: some View {
        let appFont = appearance.getAppFont()
        let accentInk = SaltAccessiblePalette.accessibleAccentText(
            for: lesson.accentAppColor,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )
        let isCompleted = academyStore.completedChapterIDs.contains(chapter.id)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Chapter \(chapter.number) of \(lesson.chapters.count)")
                    .font(.system(.caption, design: appFont).weight(.bold))
                    .foregroundStyle(accentInk)

                Text(chapter.title)
                    .font(.system(.title2, design: appFont).weight(.bold))
                    .foregroundStyle(Color.appPrimary)

                ForEach(chapter.paragraphs, id: \.self) { paragraph in
                    Text(paragraph)
                        .font(.system(.body, design: appFont))
                        .foregroundStyle(Color.appPrimary)
                        .lineSpacing(4)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Label("Harbor Allegory", systemImage: "sailboat.fill")
                        .font(.system(.caption, design: appFont).weight(.bold))
                        .foregroundStyle(accentInk)
                    Text(chapter.harborAllegory)
                        .font(.system(.footnote, design: appFont))
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(accentInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if !chapter.comparisonRows.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Side-by-Side Comparison")
                            .font(.system(.subheadline, design: appFont).weight(.bold))
                            .foregroundStyle(Color.appPrimary)

                        ForEach(chapter.comparisonRows) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(row.label)
                                        .font(.system(.subheadline, design: appFont).weight(.bold))
                                        .foregroundStyle(Color.appPrimary)
                                    Spacer()
                                    Text(row.harborRole)
                                        .font(.system(.caption2, design: appFont).weight(.semibold))
                                        .foregroundStyle(accentInk)
                                }
                                Text(row.utilityScope)
                                    .font(.system(.caption, design: appFont))
                                    .foregroundStyle(.secondary)
                                Text("Examples: \(row.example)")
                                    .font(.system(.caption2, design: appFont).weight(.medium))
                                    .foregroundStyle(Color.appPrimary.opacity(0.85))
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Label("Utilitarian Principle", systemImage: "scale.3d")
                        .font(.system(.caption, design: appFont).weight(.bold))
                        .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                    Text(chapter.utilitarianTakeaway)
                        .font(.system(.footnote, design: appFont))
                        .foregroundStyle(Color.appPrimary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                Button {
                    OrchardMotion.HapticStyle.success.fire()
                    academyStore.markChapterCompleted(lessonID: lesson.id, chapterID: chapter.id)
                    dismiss()
                } label: {
                    Label(isCompleted ? "Completed — Back to Overview" : "Mark Chapter Complete", systemImage: "checkmark.circle.fill")
                        .font(.system(.body, design: appFont).weight(.semibold))
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, fullWidth: true))
                .padding(.top, 6)
            }
            .padding(18)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Chapter \(chapter.number)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            onRequestExpand()
        }
    }
}

private struct SaltLessonQuizView: View {
    let lesson: SaltLesson

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance

    @State private var selectedAnswers: [String: Int] = [:]
    @State private var submittedResult: (passed: Bool, awarded: Int)?
    @State private var academyStore = SaltAcademyStore.shared

    private var allAnswered: Bool {
        lesson.quiz.allSatisfy { selectedAnswers[$0.id] != nil }
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let positive = SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Answer each question to check your understanding. Every option explains the reasoning—no stress.")
                    .font(.system(.footnote, design: appFont))
                    .foregroundStyle(.secondary)

                ForEach(lesson.quiz) { question in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(question.prompt)
                            .font(.system(.subheadline, design: appFont).weight(.bold))
                            .foregroundStyle(Color.appPrimary)

                        ForEach(Array(question.options.enumerated()), id: \.offset) { idx, option in
                            let isChosen = selectedAnswers[question.id] == idx
                            Button {
                                OrchardMotion.HapticStyle.selection.fire()
                                selectedAnswers[question.id] = idx
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isChosen ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(isChosen ? appearance.getAppColor() : .secondary)
                                    Text(option)
                                        .font(.system(.footnote, design: appFont))
                                        .foregroundStyle(Color.appPrimary)
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                }
                                .padding(10)
                                .background(
                                    Color(uiColor: isChosen ? .tertiarySystemGroupedBackground : .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if selectedAnswers[question.id] != nil {
                            Text(question.explanation)
                                .font(.system(.caption, design: appFont))
                                .foregroundStyle(positive)
                                .padding(.top, 2)
                        }
                    }
                    .padding(14)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if let result = submittedResult {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(
                            result.passed ? "Mastery Check Passed!" : "Review & Try Again",
                            systemImage: result.passed ? "checkmark.seal.fill" : "arrow.clockwise"
                        )
                        .font(.system(.headline, design: appFont).weight(.bold))
                        .foregroundStyle(result.passed ? positive : SaltAccessiblePalette.warningText(scheme: colorScheme, contrast: colorSchemeContrast))

                        Text(
                            result.passed
                                ? (result.awarded > 0
                                   ? "+\(result.awarded) Salt Points added to your Academy balance. Redeem them for NFT Medals in the Vault."
                                   : "You already earned points for this lesson—great review!")
                                : "Revisit the explanations above and select the utility-focused answers."
                        )
                        .font(.system(.footnote, design: appFont))
                        .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                Button {
                    let correctCount = lesson.quiz.reduce(0) { count, q in
                        count + (selectedAnswers[q.id] == q.correctIndex ? 1 : 0)
                    }
                    let outcome = academyStore.submitQuizResult(lesson: lesson, correctCount: correctCount)
                    submittedResult = (outcome.passed, outcome.pointsAwarded)
                    if outcome.passed {
                        OrchardMotion.HapticStyle.success.fire()
                    } else {
                        OrchardMotion.HapticStyle.warning.fire()
                    }
                } label: {
                    Text(submittedResult?.passed == true ? "Submitted" : "Check Answers")
                        .font(.system(.body, design: appFont).weight(.semibold))
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appearance.currentAppColor, fullWidth: true))
                .disabled(!allAnswered)

                if submittedResult?.passed == true {
                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appearance.currentAppColor, fullWidth: true))
                }
            }
            .padding(18)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Mastery Check")
        .navigationBarTitleDisplayMode(.inline)
    }
}
