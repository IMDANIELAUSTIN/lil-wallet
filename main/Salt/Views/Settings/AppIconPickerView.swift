//
//  AppIconPickerView.swift
//  Salt
//
//  Created by Daniel Lee Austin on 12/15/26.
//

import SwiftUI

/// Visual app icon picker modeled after a 3-column grid with concentric selection ring.
struct AppIconPickerView: View {
    @EnvironmentObject var appearance: Appearance
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @AppStorage("isProVersionUnlocked") private var isProVersionUnlocked = false
    @State private var iconManager = AppIconManager.shared
    @State private var showingProFeaturesSheet = false
    @State private var showingErrorAlert = false
    @State private var errorAlertMessage = ""

    private var gridColumns: [GridItem] {
        let count = horizontalSizeClass == .regular ? 4 : 3
        return Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top), count: count)
    }

    var body: some View {
        let appFont = appearance.getAppFont()
        let accentColor = SaltAccessiblePalette.accessibleAccentText(
            for: appearance.currentAppColor,
            scheme: colorScheme,
            contrast: colorSchemeContrast
        )

        ScrollView {
            VStack(spacing: 24) {
                LazyVGrid(columns: gridColumns, spacing: 26) {
                    ForEach(SaltAppIcon.allCases) { icon in
                        let isSelected = iconManager.currentIcon == icon
                        let isPending = iconManager.pendingIcon == icon
                        let isLocked = iconManager.isLocked(icon, isProUnlocked: isProVersionUnlocked)

                        AppIconGridTile(
                            icon: icon,
                            isSelected: isSelected,
                            isPending: isPending,
                            isLocked: isLocked,
                            isUpdating: iconManager.isUpdating,
                            accentColor: accentColor,
                            appFont: appFont
                        ) {
                            handleSelection(of: icon)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)

                footerView(appFont: appFont, accentColor: accentColor)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 28)
            }
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .navigationTitle("Choose your app icon")
        .navigationBarTitleDisplayMode(.inline)
        .fontDesign(appFont)
        .onAppear {
            iconManager.syncWithSystem()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                iconManager.syncWithSystem()
            }
        }
        .sheet(isPresented: $showingProFeaturesSheet) {
            NavigationStack {
                ProFeaturesView(showsDismissButton: true)
            }
            .environmentObject(appearance)
            .tint(accentColor)
            .fontDesign(appFont)
            .presentationDragIndicator(.hidden)
        }
        .alert("Unable to Change App Icon", isPresented: $showingErrorAlert) {
            Button("OK", role: .cancel) {
                iconManager.clearError()
            }
        } message: {
            Text(errorAlertMessage)
        }
    }

    @ViewBuilder
    private func footerView(appFont: Font.Design, accentColor: Color) -> some View {
        if !iconManager.requiresProForAlternateIcons {
            Text("Alternate app icons are free to try while we refine them, and will be included with Salt Pro in a future update.")
                .font(.system(.footnote, design: appFont))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        } else if !isProVersionUnlocked {
            VStack(spacing: 12) {
                Text("Unlock Salt Pro to use custom alternate app icons on your Home Screen.")
                    .font(.system(.footnote, design: appFont))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Button("Unlock Salt Pro") {
                    showingProFeaturesSheet = true
                }
                .font(.system(.subheadline, design: appFont, weight: .semibold))
                .foregroundStyle(accentColor)
            }
        }
    }

    private func handleSelection(of icon: SaltAppIcon) {
        UISelectionFeedbackGenerator().selectionChanged()

        Task {
            let outcome = await iconManager.select(icon, isProUnlocked: isProVersionUnlocked)
            switch outcome {
            case .applied:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .requiresPro:
                showingProFeaturesSheet = true
            case .unsupported:
                errorAlertMessage = "Alternate app icons are not supported on this device."
                showingErrorAlert = true
            case .failed(let message):
                errorAlertMessage = message
                showingErrorAlert = true
            case .alreadyActive:
                break
            }
        }
    }
}

/// Exact iOS 26 app icon squircle shape traced from the system mask.
struct AppIconSquircleShape: InsettableShape {
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard r.width > 0, r.height > 0 else { return Path() }

        let s = min(r.width, r.height)
        let l = s * (348.05 / 1024.0)
        let d = s * (78.60 / 1024.0)
        let a = s * (74.30 / 1024.0)
        let b = s * (115.00 / 1024.0)

        var path = Path()
        path.move(to: CGPoint(x: r.minX + l, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX - l, y: r.minY))

        // Top-right corner
        path.addCurve(
            to: CGPoint(x: r.maxX - d, y: r.minY + d),
            control1: CGPoint(x: r.maxX - l + b, y: r.minY),
            control2: CGPoint(x: r.maxX - d - a, y: r.minY + d - a)
        )
        path.addCurve(
            to: CGPoint(x: r.maxX, y: r.minY + l),
            control1: CGPoint(x: r.maxX - d + a, y: r.minY + d + a),
            control2: CGPoint(x: r.maxX, y: r.minY + l - b)
        )

        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - l))

        // Bottom-right corner
        path.addCurve(
            to: CGPoint(x: r.maxX - d, y: r.maxY - d),
            control1: CGPoint(x: r.maxX, y: r.maxY - l + b),
            control2: CGPoint(x: r.maxX - d + a, y: r.maxY - d - a)
        )
        path.addCurve(
            to: CGPoint(x: r.maxX - l, y: r.maxY),
            control1: CGPoint(x: r.maxX - d - a, y: r.maxY - d + a),
            control2: CGPoint(x: r.maxX - l + b, y: r.maxY)
        )

        path.addLine(to: CGPoint(x: r.minX + l, y: r.maxY))

        // Bottom-left corner
        path.addCurve(
            to: CGPoint(x: r.minX + d, y: r.maxY - d),
            control1: CGPoint(x: r.minX + l - b, y: r.maxY),
            control2: CGPoint(x: r.minX + d + a, y: r.maxY - d + a)
        )
        path.addCurve(
            to: CGPoint(x: r.minX, y: r.maxY - l),
            control1: CGPoint(x: r.minX + d - a, y: r.maxY - d - a),
            control2: CGPoint(x: r.minX, y: r.maxY - l + b)
        )

        path.addLine(to: CGPoint(x: r.minX, y: r.minY + l))

        // Top-left corner
        path.addCurve(
            to: CGPoint(x: r.minX + d, y: r.minY + d),
            control1: CGPoint(x: r.minX, y: r.minY + l - b),
            control2: CGPoint(x: r.minX + d - a, y: r.minY + d + a)
        )
        path.addCurve(
            to: CGPoint(x: r.minX + l, y: r.minY),
            control1: CGPoint(x: r.minX + d + a, y: r.minY + d - a),
            control2: CGPoint(x: r.minX + l - b, y: r.minY)
        )

        path.closeSubpath()
        return path
    }
}

/// Places the SVG selection outline full-bleed and centers the inner icon at an exact inset ratio.
private struct ConcentricIconFrameLayout: Layout {
    let insetRatio: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let side = proposal.width ?? proposal.height ?? 112
        return CGSize(width: side, height: side)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let side = min(bounds.width, bounds.height)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)

        if subviews.indices.contains(0) {
            subviews[0].place(
                at: center,
                anchor: .center,
                proposal: ProposedViewSize(width: side, height: side)
            )
        }

        if subviews.indices.contains(1) {
            let innerSide = side * max(0, 1.0 - 2.0 * insetRatio)
            subviews[1].place(
                at: center,
                anchor: .center,
                proposal: ProposedViewSize(width: innerSide, height: innerSide)
            )
        }
    }
}

private struct AppIconGridTile: View {
    let icon: SaltAppIcon
    let isSelected: Bool
    let isPending: Bool
    let isLocked: Bool
    let isUpdating: Bool
    let accentColor: Color
    let appFont: Font.Design
    let action: () -> Void

    private let iconInsetRatio: CGFloat = 76.0 / 1024.0

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ConcentricIconFrameLayout(insetRatio: iconInsetRatio) {
                    Image("AppIconSelectionOutline")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(isSelected ? accentColor : .clear)
                        .opacity(isSelected ? 1 : 0)
                        .scaleEffect(isSelected ? 1 : 0.96)
                        .allowsHitTesting(false)

                    Image(icon.previewImageName)
                        .resizable()
                        .scaledToFit()
                        .clipShape(AppIconSquircleShape())
                        .accessibilityIgnoresInvertColors(true)
                        .overlay(
                            AppIconSquircleShape()
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                        )
                        .overlay {
                            if isPending {
                                AppIconSquircleShape()
                                    .fill(.black.opacity(0.45))
                                    .overlay {
                                        ProgressView()
                                            .tint(.white)
                                    }
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if isLocked {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .padding(6)
                                    .saltAdaptiveMaterial(.ultraThinMaterial, in: Circle())
                                    .padding(6)
                            }
                        }
                }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 112)

                Text(icon.displayName)
                    .font(.system(.footnote, design: appFont, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? accentColor : Color.appPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isUpdating && !isPending)
        .animation(.snappy(duration: 0.22), value: isSelected)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(icon.displayName)
        .accessibilityValue(isSelected ? "Selected" : (isLocked ? "Salt Pro required" : "Not selected"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(
            isLocked
                ? "Opens Salt Pro upgrade options"
                : "Sets \(icon.displayName) as your Salt app icon"
        )
    }
}

#Preview {
    NavigationStack {
        AppIconPickerView()
            .environmentObject(Appearance())
    }
}
