//
//  SettingsCardComponents.swift
//  Salt
//
//  Created by Daniel Lee Austin on 11/14/26.
//

import SwiftUI

/// Shared header banner card used across Salt App Information views.
struct SettingsHeaderCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    let symbol: String
    let symbolColor: Color
    let title: String
    let subtitle: String
    var badgeText: String? = nil
    var badgeColor: Color = .blue

    var body: some View {
        let accessibleSymbol = SaltAccessiblePalette.accessibleBadgeText(
            for: symbolColor,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )
        let accessibleBadge = SaltAccessiblePalette.accessibleBadgeText(
            for: badgeColor,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )

        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(accessibleSymbol.opacity(0.14))
                    .frame(width: 52, height: 52)

                Image(systemName: symbol)
                    .font(.system(size: 26))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(accessibleSymbol)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.appPrimary)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let badgeText {
                    Text(badgeText)
                        .font(.caption2.bold())
                        .foregroundStyle(accessibleBadge)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            if colorSchemeContrast == .increased {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(SaltAccessiblePalette.borderColor(scheme: colorScheme, contrast: colorSchemeContrast), lineWidth: 1.25)
            }
        }
    }
}

/// Shared question-and-answer card used in Support Center.
struct SettingsFAQCard: View {
    let question: String
    let answer: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.appPrimary)

            Text(answer)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Shared detail section card used in Privacy Policy and Terms of Service.
struct SettingsDetailCard: View {
    let icon: String
    let title: String
    let content: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.appPrimary)

                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.appPrimary)
            }

            Text(content)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Shared credit and open-source attribution card used in Acknowledgements.
struct SettingsAttributionCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    let title: String
    let subtitle: String
    let badge: String
    let badgeColor: Color
    let description: String
    let attributionNote: String
    var linkLabel: String = "Learn More"
    let linkURL: String

    var body: some View {
        let accessibleBadge = SaltAccessiblePalette.accessibleBadgeText(
            for: badgeColor,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.appPrimary)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text(badge)
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(accessibleBadge.opacity(0.15), in: Capsule())
                    .overlay {
                        if colorSchemeContrast == .increased {
                            Capsule().strokeBorder(accessibleBadge.opacity(0.6), lineWidth: 1)
                        }
                    }
                    .foregroundStyle(accessibleBadge)
            }

            Text(description)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider().background(.quaternary)

            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(attributionNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Spacer()

                if let url = URL(string: linkURL) {
                    Link(destination: url) {
                        HStack(spacing: 2) {
                            Text(linkLabel)
                            Image(systemName: "arrow.up.right")
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.blue)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Full-width capsule button style matching Orchard's primary CTA styling.
struct PrimaryCapsuleButtonStyle: ButtonStyle {
    var appColor: AppColor = .monochrome

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = SaltAccessiblePalette.prominentFill(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)
        let ink = SaltAccessiblePalette.onProminentFill(for: appColor, scheme: colorScheme, contrast: colorSchemeContrast)
        let disabledFill: Color = reduceTransparency
            ? (colorScheme == .dark ? Color(uiColor: .systemGray4) : Color(uiColor: .systemGray5))
            : Color(uiColor: .tertiarySystemFill)

        configuration.label
            .font(.headline.weight(.semibold))
            .foregroundStyle(isEnabled ? ink : Color(uiColor: .secondaryLabel))
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(isEnabled ? fill : disabledFill, in: .capsule)
            .overlay {
                if colorSchemeContrast == .increased || !isEnabled {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            SaltAccessiblePalette.borderColor(
                                scheme: colorScheme,
                                contrast: colorSchemeContrast,
                                emphasized: isEnabled && colorSchemeContrast == .increased
                            ),
                            lineWidth: SaltAccessiblePalette.borderWidth(
                                contrast: colorSchemeContrast,
                                emphasized: isEnabled && colorSchemeContrast == .increased
                            )
                        )
                }
            }
            .contentShape(.capsule)
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.97 : 1.0))
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(reduceMotion ? nil : .spring(duration: 0.16, bounce: 0), value: configuration.isPressed)
    }
}
            .animation(.snappy(duration: 0.15, extraBounce: 0.1), value: configuration.isPressed)
    }
}
