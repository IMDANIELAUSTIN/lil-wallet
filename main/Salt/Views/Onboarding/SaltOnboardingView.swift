//
//  SaltOnboardingView.swift
//  Salt
//
//  Concise, modern 5-page onboarding educating newcomers on the Evolution of Money,
//  Bitcoin, Stablecoins & Cashu eCash, Ethereum, and Simple vs. Advanced Mode.
//

import SwiftUI

struct SaltOnboardingView: View {
    @EnvironmentObject private var appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentPage = 0
    @State private var selectedMode: SaltExperienceMode = .simple
    @State private var securityPrefs = SaltSecurityPreferences.shared

    private let totalPages = 6

    var body: some View {
        let appFont = appearance.getAppFont()
        let appColor = appearance.currentAppColor

        ZStack {
            Color(uiColor: .systemGroupedBackground)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topProgressBar(appFont: appFont, appColor: appColor)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                TabView(selection: $currentPage) {
                    onboardingCard(
                        appFont: appFont,
                        symbol: "sailboat.fill",
                        accentColor: .blue,
                        kicker: "Welcome to Salt",
                        title: "Money Built on Real Utility",
                        body: "From ancient salt allowances ('salarium') to US Treasury dollars and open digital ledgers, lasting value comes from usefulness—not get-rich-quick hype.",
                        highlights: [
                            ("books.vertical.fill", "Free Salt Academy", "Learn at your own pace and earn Salt Points & NFT Medals."),
                            ("graduationcap.fill", "Zero-Risk Practice", "Start with simulated Universal Basic Income before risking real funds.")
                        ]
                    )
                    .tag(0)

                    onboardingCard(
                        appFont: appFont,
                        symbol: "bitcoinsign.circle.fill",
                        accentColor: .orange,
                        kicker: "Digital Sound Money",
                        title: "Bitcoin",
                        body: "A decentralized monetary network with a fixed 21 million cap, divisible into 100 million satoshis ('sats') for borderless, verifiable settlement.",
                        highlights: [
                            ("lock.shield.fill", "Hardware Custody", "Your keys live in Apple Secure Enclave—never on a server."),
                            ("calendar", "Steady Utility", "Designed for patient long-term saving, not short-term gambling.")
                        ]
                    )
                    .tag(1)

                    onboardingCard(
                        appFont: appFont,
                        symbol: "dollarsign.arrow.circlepath",
                        accentColor: .green,
                        kicker: "Everyday Digital Dollars & Cash",
                        title: "Stablecoins & Cashu eCash",
                        body: "Regulated 1:1 digital dollars (USDC & EURC) move with zero gas fees, while Cashu eCash gives you instant, private digital pocket cash—even over NFC.",
                        highlights: [
                            ("fuelpump.slash.fill", "0-Gas Unified USDC", "Spend and bridge dollars across chains without managing gas tokens."),
                            ("wave.3.right.circle.fill", "NTAG215 Money Orders", "Write P2PK-locked eCash checks onto physical NFC cards.")
                        ]
                    )
                    .tag(2)

                    onboardingCard(
                        appFont: appFont,
                        symbol: "square.stack.3d.up.fill",
                        accentColor: .indigo,
                        kicker: "Programmable Ownership",
                        title: "Ethereum & Digital Deeds",
                        body: "A programmable public ledger powering smart-contract tokens, playable digital media, and verifiable Salt Academy NFT Medals.",
                        highlights: [
                            ("medal.fill", "Earned NFT Medals", "Redeem free lesson points for verifiable Gallery collectibles."),
                            ("globe", "Interoperable Rails", "Connects seamlessly with traditional finance and stablecoins.")
                        ]
                    )
                    .tag(3)

                    securityAndAutoRedemptionPage(appFont: appFont, appColor: appColor)
                        .tag(4)

                    modeSelectionPage(appFont: appFont, appColor: appColor)
                        .tag(5)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(reduceMotion ? .easeInOut(duration: 0.18) : OrchardMotion.standard, value: currentPage)

                bottomControls(appFont: appFont, appColor: appColor)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
            }
        }
        .fontDesign(appFont)
    }

    @ViewBuilder
    private func topProgressBar(appFont: Font.Design, appColor: AppColor) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<totalPages, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(
                            index <= currentPage
                                ? SaltAccessiblePalette.prominentFill(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)
                                : Color.primary.opacity(0.12)
                        )
                        .frame(height: 5)
                }
            }

            Button("Skip") {
                finishOnboarding()
            }
            .font(.system(.subheadline, design: appFont).weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(minWidth: 44, minHeight: 36)
        }
    }

    @ViewBuilder
    private func onboardingCard(
        appFont: Font.Design,
        symbol: String,
        accentColor: AppColor,
        kicker: String,
        title: String,
        body: String,
        highlights: [(String, String, String)]
    ) -> some View {
        let accentInk = SaltAccessiblePalette.accessibleAccentText(
            for: accentColor,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Spacer(minLength: 12)

                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(accentInk.opacity(0.13))
                        .frame(width: 72, height: 72)
                    Image(systemName: symbol)
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(accentInk)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(kicker.uppercased())
                        .font(.system(.caption, design: appFont).weight(.bold))
                        .foregroundStyle(accentInk)

                    Text(title)
                        .font(.system(.largeTitle, design: appFont).weight(.bold))
                        .foregroundStyle(Color.appPrimary)

                    Text(body)
                        .font(.system(.body, design: appFont))
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                }

                VStack(spacing: 12) {
                    ForEach(highlights, id: \.1) { item in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: item.0)
                                .font(.title3)
                                .foregroundStyle(accentInk)
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.1)
                                    .font(.system(.subheadline, design: appFont).weight(.semibold))
                                    .foregroundStyle(Color.appPrimary)
                                Text(item.2)
                                    .font(.system(.footnote, design: appFont))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private func securityAndAutoRedemptionPage(appFont: Font.Design, appColor: AppColor) -> some View {
        let accentInk = SaltAccessiblePalette.accessibleAccentText(
            for: appColor == .monochrome ? .blue : appColor,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Spacer(minLength: 12)

                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(accentInk.opacity(0.13))
                        .frame(width: 72, height: 72)
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(accentInk)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("OFFLINE-READY PROTECTION")
                        .font(.system(.caption, design: appFont).weight(.bold))
                        .foregroundStyle(accentInk)

                    Text("Security & Auto-Redemption")
                        .font(.system(.largeTitle, design: appFont).weight(.bold))
                        .foregroundStyle(Color.appPrimary)

                    Text("Salt protects every digital asset transfer with on-device authentication and keeps your received eCash safe—even without an internet connection.")
                        .font(.system(.body, design: appFont))
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                }

                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { securityPrefs.autoRedeemECashWhenOnline },
                            set: { securityPrefs.autoRedeemECashWhenOnline = $0 }
                        )) {
                            Label("Automatic eCash Redemption", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                                .font(.system(.subheadline, design: appFont).weight(.semibold))
                                .foregroundStyle(Color.appPrimary)
                        }
                        .tint(SaltAccessiblePalette.prominentFill(for: appColor == .monochrome ? .blue : appColor, scheme: colorScheme, contrast: colorSchemeContrast))

                        Text("Automatically swaps received Cashu eCash tokens into fresh settled satoshis at the issuing mint whenever a data connection is available. While offline, received tokens stay safely encrypted on your device until connectivity returns.")
                            .font(.system(.footnote, design: appFont))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { securityPrefs.requireAuthForAllTransactions },
                            set: { securityPrefs.requireAuthForAllTransactions = $0 }
                        )) {
                            Label("Require On-Device Authentication", systemImage: "faceid")
                                .font(.system(.subheadline, design: appFont).weight(.semibold))
                                .foregroundStyle(Color.appPrimary)
                        }
                        .tint(SaltAccessiblePalette.prominentFill(for: appColor == .monochrome ? .blue : appColor, scheme: colorScheme, contrast: colorSchemeContrast))

                        Text("Requires Face ID, Touch ID, or device passcode before sending, exchanging, writing NFC cards, transferring over Bluetooth, or claiming tokens. Works 100% offline and can be adjusted anytime in Settings.")
                            .font(.system(.footnote, design: appFont))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private func modeSelectionPage(appFont: Font.Design, appColor: AppColor) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Spacer(minLength: 12)

                Text("Choose Your Mode")
                    .font(.system(.largeTitle, design: appFont).weight(.bold))
                    .foregroundStyle(Color.appPrimary)

                Text("Start in Simple Mode to practice allocating simulated Universal Basic Income, or jump into Advanced Mode for live wallets and Plaid accounts. You can switch anytime in Settings.")
                    .font(.system(.subheadline, design: appFont))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)

                ForEach(SaltExperienceMode.allCases) { option in
                    let isSelected = selectedMode == option
                    let accent = SaltAccessiblePalette.accessibleAccentText(
                        for: appColor == .monochrome ? .blue : appColor,
                        scheme: colorScheme,
                        contrast: colorSchemeContrast
                    )

                    Button {
                        OrchardMotion.perform(.selection, animation: OrchardMotion.snappy) {
                            selectedMode = option
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: option.symbolName)
                                .font(.title2)
                                .foregroundStyle(isSelected ? accent : .secondary)
                                .frame(width: 32)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(option.displayName)
                                        .font(.system(.headline, design: appFont).weight(.bold))
                                        .foregroundStyle(Color.appPrimary)
                                    Text(option.badgeLabel)
                                        .font(.system(.caption2, design: appFont).weight(.bold))
                                        .foregroundStyle(accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(accent.opacity(0.12), in: Capsule())
                                }

                                Text(option.subtitle)
                                    .font(.system(.footnote, design: appFont))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                            }

                            Spacer()

                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? accent : Color(uiColor: .tertiaryLabel))
                        }
                        .padding(16)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(
                                    isSelected ? accent : SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast),
                                    lineWidth: isSelected ? 2 : 0.75
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private func bottomControls(appFont: Font.Design, appColor: AppColor) -> some View {
        HStack(spacing: 12) {
            if currentPage > 0 {
                Button("Back") {
                    OrchardMotion.perform(.selection, animation: OrchardMotion.snappy) {
                        currentPage -= 1
                    }
                }
                .buttonStyle(SaltSecondaryButtonStyle(appColor: appColor, horizontalPadding: 18, minHeight: 50))
            }

            Button {
                if currentPage < totalPages - 1 {
                    OrchardMotion.perform(.selection, animation: OrchardMotion.snappy) {
                        currentPage += 1
                    }
                } else {
                    finishOnboarding()
                }
            } label: {
                Text(currentPage < totalPages - 1 ? "Continue" : "Start Exploring (+50 pts)")
            }
            .buttonStyle(PrimaryCapsuleButtonStyle(appColor: appColor))
        }
    }

    private func finishOnboarding() {
        OrchardMotion.HapticStyle.success.fire()
        SaltExperienceModeStore.shared.setMode(selectedMode)
        _ = SaltAcademyStore.shared.awardMilestone(key: "onboarding.completed", points: 50)
        SaltTipCoordinator.shared.completeOnboardingAndStartTour()
    }
}
