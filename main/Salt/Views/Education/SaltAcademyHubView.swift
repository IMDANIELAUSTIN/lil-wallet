//
//  SaltAcademyHubView.swift
//  Salt
//
//  Free Salt Academy curriculum hub, Salt Points ledger, and NFT Medal Vault.
//

import SwiftUI

struct SaltAcademyHubView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @EnvironmentObject private var appearance: Appearance
    @EnvironmentObject private var wallet: Wallet

    @State private var academyStore = SaltAcademyStore.shared
    @State private var selectedLesson: SaltLesson?
    @State private var statusBanner: String?

    private var activeEVMAddress: String {
        let watched = wallet.currentWalletAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        return watched.isEmpty ? (EthereumWalletService.shared.sovereignAddress ?? "") : watched
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let appColor = appearance.currentAppColor

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    academyStatsCard(appFont: appFont, appColor: appColor)

                    if let statusBanner {
                        Text(statusBanner)
                            .font(.system(.caption, design: appFont).weight(.medium))
                            .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    medalVaultSection(appFont: appFont, appColor: appColor)

                    ForEach(SaltLessonTrack.allCases) { track in
                        let lessons = SaltCurriculumCatalog.allLessons.filter { $0.track == track }
                        if !lessons.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(track.rawValue)
                                    .font(.system(.subheadline, design: appFont).weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 4)

                                ForEach(lessons) { lesson in
                                    lessonRow(lesson, appFont: appFont)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Salt Academy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(.body, design: appFont).weight(.semibold))
                }
            }
            .sheet(item: $selectedLesson) { lesson in
                SaltLessonDetentSheet(lesson: lesson)
                    .environmentObject(appearance)
                    .environmentObject(wallet)
                    .tint(appearance.getAppColor())
                    .fontDesign(appFont)
            }
        }
        .fontDesign(appFont)
    }

    @ViewBuilder
    private func academyStatsCard(appFont: Font.Design, appColor: AppColor) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Available Salt Points")
                    .font(.system(.caption, design: appFont).weight(.medium))
                    .foregroundStyle(.secondary)
                Text("\(academyStore.availablePoints) pts")
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .foregroundStyle(Color.appPrimary)
                Text("Free lessons · Redeem for Gallery NFT Medals")
                    .font(.system(.caption2, design: appFont))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(academyStore.completedLessonIDs.count)/\(SaltCurriculumCatalog.allLessons.count)")
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .foregroundStyle(Color.appPrimary)
                Text("Lessons")
                    .font(.system(.caption2, design: appFont))
                    .foregroundStyle(.secondary)
                Text("\(academyStore.earnedMedals.count)/\(SaltCurriculumCatalog.allMedals.count) Medals")
                    .font(.system(.caption2, design: appFont).weight(.semibold))
                    .foregroundStyle(SaltAccessiblePalette.accessibleAccentText(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast))
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func medalVaultSection(appFont: Font.Design, appColor: AppColor) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("NFT Medal Vault")
                .font(.system(.subheadline, design: appFont).weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            LazyVGrid(columns: [
                GridItem(.flexible(minimum: 120), spacing: 12),
                GridItem(.flexible(minimum: 120), spacing: 12)
            ], spacing: 12) {
                ForEach(SaltCurriculumCatalog.allMedals) { medalDef in
                    medalCard(medalDef, appFont: appFont, appColor: appColor)
                }
            }
        }
    }

    @ViewBuilder
    private func medalCard(_ definition: SaltMedalDefinition, appFont: Font.Design, appColor: AppColor) -> some View {
        let earned = academyStore.earnedMedals.first { $0.definitionID == definition.id }
        let canRedeem = academyStore.canRedeem(definition)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: definition.symbolName)
                    .font(.title2)
                    .foregroundStyle(
                        earned != nil
                            ? SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast)
                            : SaltAccessiblePalette.accessibleAccentText(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)
                    )
                Spacer()
                Text(earned != nil ? "Earned" : "\(definition.pointCost) pts")
                    .font(.system(.caption2, design: .rounded).weight(.bold))
                    .foregroundStyle(.secondary)
            }

            Text(definition.title)
                .font(.system(.subheadline, design: appFont).weight(.bold))
                .foregroundStyle(Color.appPrimary)
                .lineLimit(1)

            Text(definition.subtitle)
                .font(.system(.caption2, design: appFont))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            if let earned {
                if earned.onChainStatus == .localCollectible {
                    Button {
                        Task {
                            let targetAddress = activeEVMAddress.isEmpty ? "0x0000000000000000000000000000000000000000" : activeEVMAddress
                            let updated = try? await academyStore.mintMedalOnChain(
                                medalID: earned.id,
                                walletAddress: targetAddress,
                                environment: wallet.networkEnvironment
                            )
                            statusBanner = updated?.onChainStatus == .mintedOnChain
                                ? "\(earned.title) submitted on-chain!"
                                : "\(earned.title) attested in standby mode and visible in your Gallery."
                        }
                    } label: {
                        Text(activeEVMAddress.isEmpty ? "In Gallery · Attest" : "Mint On-Chain")
                            .font(.system(.caption2, design: appFont).weight(.semibold))
                    }
                    .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, horizontalPadding: 10, verticalPadding: 6, minHeight: 32, fullWidth: true))
                } else {
                    Text(earned.onChainStatus.displayLabel)
                        .font(.system(.caption2, design: appFont).weight(.semibold))
                        .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Button {
                    do {
                        let redeemed = try academyStore.redeemMedal(definition)
                        OrchardMotion.HapticStyle.success.fire()
                        statusBanner = "\(redeemed.title) added to your Home Gallery!"
                    } catch {
                        statusBanner = error.localizedDescription
                    }
                } label: {
                    Text(canRedeem ? "Redeem Medal" : "Need \(definition.pointCost) pts")
                        .font(.system(.caption2, design: appFont).weight(.semibold))
                }
                .buttonStyle(SaltProminentButtonStyle(appColor: appColor, horizontalPadding: 10, verticalPadding: 6, minHeight: 32, fullWidth: true))
                .disabled(!canRedeem)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func lessonRow(_ lesson: SaltLesson, appFont: Font.Design) -> some View {
        let passed = academyStore.passedQuizLessonIDs.contains(lesson.id)
        let accentInk = SaltAccessiblePalette.accessibleAccentText(
            for: lesson.accentAppColor,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )

        Button {
            selectedLesson = lesson
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(accentInk.opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: lesson.symbolName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(accentInk)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(lesson.title)
                        .font(.system(.subheadline, design: appFont).weight(.semibold))
                        .foregroundStyle(Color.appPrimary)
                        .multilineTextAlignment(.leading)
                    Text("\(lesson.readingMinutes) min · +\(lesson.pointReward) pts")
                        .font(.system(.caption2, design: appFont))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if passed {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(SaltAccessiblePalette.positiveText(scheme: colorScheme, contrast: colorSchemeContrast))
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
