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
        let accentColor = appearance.getAppColor()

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

private struct AppIconGridTile: View {
    let icon: SaltAppIcon
    let isSelected: Bool
    let isPending: Bool
    let isLocked: Bool
    let isUpdating: Bool
    let accentColor: Color
    let appFont: Font.Design
    let action: () -> Void

    private let innerCornerRadius: CGFloat = 20
    private let ringPadding: CGFloat = 6

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(icon.previewImageName)
                    .resizable()
                    .scaledToFit()
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: innerCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: innerCornerRadius, style: .continuous)
                            .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
                    )
                    .overlay {
                        if isPending {
                            RoundedRectangle(cornerRadius: innerCornerRadius, style: .continuous)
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
                                .background(.ultraThinMaterial, in: Circle())
                                .padding(6)
                        }
                    }
                    .padding(ringPadding)
                    .overlay(
                        RoundedRectangle(cornerRadius: innerCornerRadius + ringPadding, style: .continuous)
                            .strokeBorder(isSelected ? accentColor : .clear, lineWidth: 3)
                    )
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
        .animation(.snappy(duration: 0.2), value: isSelected)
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
