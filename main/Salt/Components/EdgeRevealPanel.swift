/*
 MODULE: EdgeRevealPanel
 VERSION: 1.0.0
 LICENSE: Replace this placeholder with your commercial license terms.

 OVERVIEW
 - Reveals a customizable leading-side panel from a deliberate swipe beginning
   at the leading screen edge.
 - Moves the host content aside with configurable scale, corner-radius, scrim,
   and spring behavior.
 - Supports store-driven and Binding-driven integration, programmatic control,
   interactive drag projection, a background-tap dismissal, and accessibility
   dismissal actions.

 COMPATIBILITY & PROGRESSIVE ENHANCEMENTS
 | Platform | Support |
 | --- | --- |
 | iOS 17+ | Full behavior using SwiftUI and Observation only. |
 | Reduced Motion | Uses a short ease-out transition with no spring bounce. |
 | Reduced Transparency | Replaces the material panel surface with an opaque adaptive surface. |
 | Increased Contrast | Raises the panel border contrast. |
 | Dynamic Type | Scales the leading-edge activation region. |

 PUBLIC API MAP
 - EdgeRevealPanelWidth: Chooses a fractional or fixed panel width.
 - EdgeRevealPanelSurface: Selects the built-in material or opaque panel surface.
 - EdgeRevealPresentationReason / EdgeRevealDismissalReason: Explain a state change.
 - EdgeRevealEvent: Reports a presentation or dismissal through onEvent.
 - EdgeRevealConfiguration: Customization tokens and motion settings.
 - EdgeRevealStore: Injectable observable state for programmatic presentation.
 - EdgeRevealContainer: Root view that hosts content and the hidden panel.
 - View.edgeRevealPanel(store:...): One-line observable-store integration.
 - View.edgeRevealPanel(isPresented:...): One-line Binding integration.

 AI AGENT INTEGRATION PLAYBOOK
 1. Add this file to the host app target. It has no package, asset-catalog, or
    UIKit dependency.
 2. Attach the modifier to a full-screen root view, after the host app's normal
    navigation and tab layout. The hidden panel closure is ordinary SwiftUI:

       @State private var sidePanel = EdgeRevealStore()

       var body: some View {
           RootView()
               .edgeRevealPanel(store: sidePanel) {
                   SidePanelContent()
               }
       }

 3. Present it anywhere on the main actor with sidePanel.present(), or use the
    Binding overload when existing app state owns the visibility:

       .edgeRevealPanel(isPresented: $isSidePanelVisible) {
           SidePanelContent()
       }

 4. Customize EdgeRevealConfiguration rather than changing the gesture physics.
    Keep the panel's own labels, actions, navigation, and colors in the panel
    closure so they remain native to the host application.
 5. Build the host app, then test edge swipes, left-swipe dismissal, background
    taps, VoiceOver's dismiss action, Reduced Motion, and large Dynamic Type.

 CUSTOMIZATION TOKENS
 - panelWidth, minimumPanelWidth, maximumPanelWidthFraction
 - leadingEdgeActivationWidth, dragStartDistance, revealThreshold
 - fullRevealContentScale, fullRevealContentCornerRadius, scrimOpacity
 - panelSurface, border and shadow values, dismissal behavior, and animation values
*/

import Observation
import SwiftUI

// MARK: - Public Enums & Models

/// Defines how much horizontal space the revealed panel uses.
public enum EdgeRevealPanelWidth: Hashable, Sendable {
    /// A fraction of the available container width.
    case fraction(CGFloat)

    /// A fixed width in points, constrained by `EdgeRevealConfiguration`.
    case points(CGFloat)
}

/// Selects the built-in surface placed behind the caller's panel content.
public enum EdgeRevealPanelSurface: Hashable, Sendable {
    /// A system material, unless the user has enabled Reduce Transparency.
    case material

    /// An opaque light or dark surface that follows the current color scheme.
    case opaque
}

/// Describes how the panel became visible.
public enum EdgeRevealPresentationReason: String, Hashable, Sendable {
    case leadingEdgeSwipe
    case programmatic
}

/// Describes how the panel was dismissed.
public enum EdgeRevealDismissalReason: String, Hashable, Sendable {
    case leadingSwipe
    case backgroundTap
    case accessibilityAction
    case programmatic
}

/// A visibility change reported by the `onEvent` callback.
public enum EdgeRevealEvent: Hashable, Sendable {
    case presented(EdgeRevealPresentationReason)
    case dismissed(EdgeRevealDismissalReason)
}

/// Receives a panel visibility change on the main actor.
public typealias EdgeRevealEventHandler = @MainActor (EdgeRevealEvent) -> Void

// MARK: - Configuration

/// All visual, gesture, and accessibility-facing customization values.
public struct EdgeRevealConfiguration: Hashable, Sendable {
    /// The requested panel width before minimum and maximum constraints are applied.
    public var panelWidth: EdgeRevealPanelWidth

    /// The smallest panel width in points when room permits.
    public var minimumPanelWidth: CGFloat

    /// The largest panel width as a fraction of the available container width.
    public var maximumPanelWidthFraction: CGFloat

    /// The leading-edge region that can begin presentation while the panel is hidden.
    public var leadingEdgeActivationWidth: CGFloat

    /// The distance a drag must travel before its direction is locked.
    public var dragStartDistance: CGFloat

    /// The projected reveal progress required to finish in the presented state.
    public var revealThreshold: CGFloat

    /// Multiplies only the predicted portion of a drag for velocity-aware settling.
    public var projectedTranslationMultiplier: CGFloat

    /// The host content scale when the panel is completely revealed.
    public var fullRevealContentScale: CGFloat

    /// The host content corner radius when the panel is completely revealed.
    public var fullRevealContentCornerRadius: CGFloat

    /// The maximum black scrim opacity placed over shifted host content.
    public var scrimOpacity: Double

    /// The built-in surface behind the caller-provided panel content.
    public var panelSurface: EdgeRevealPanelSurface

    /// Panel border opacity in standard contrast.
    public var panelBorderOpacity: Double

    /// Panel border opacity when Increased Contrast is enabled.
    public var increasedContrastPanelBorderOpacity: Double

    /// Panel border width in points.
    public var panelBorderWidth: CGFloat

    /// Panel shadow opacity.
    public var panelShadowOpacity: Double

    /// Panel shadow blur radius.
    public var panelShadowRadius: CGFloat

    /// Panel shadow horizontal offset.
    public var panelShadowX: CGFloat

    /// Panel shadow vertical offset.
    public var panelShadowY: CGFloat

    /// Allows tapping the shifted host content to dismiss the panel.
    public var allowsBackgroundTapToDismiss: Bool

    /// Allows a leftward horizontal swipe to dismiss an already revealed panel.
    public var allowsLeadingSwipeToDismiss: Bool

    /// The progress at which the panel becomes the VoiceOver focus context.
    public var accessibilityModalThreshold: CGFloat

    /// VoiceOver label for the background dismissal target and panel action.
    public var dismissalAccessibilityLabel: String

    /// VoiceOver hint for the background dismissal target.
    public var dismissalAccessibilityHint: String

    /// The normal spring duration.
    public var normalAnimationDuration: Double

    /// The normal spring bounce amount.
    public var normalAnimationBounce: Double

    /// The non-bouncy duration used when Reduce Motion is enabled.
    public var reducedMotionAnimationDuration: Double

    /// Creates a configuration with independently tunable layout, interaction, and visual tokens.
    public init(
        panelWidth: EdgeRevealPanelWidth = .fraction(0.82),
        minimumPanelWidth: CGFloat = 280,
        maximumPanelWidthFraction: CGFloat = 0.92,
        leadingEdgeActivationWidth: CGFloat = 28,
        dragStartDistance: CGFloat = 8,
        revealThreshold: CGFloat = 0.5,
        projectedTranslationMultiplier: CGFloat = 1,
        fullRevealContentScale: CGFloat = 0.96,
        fullRevealContentCornerRadius: CGFloat = 28,
        scrimOpacity: Double = 0.18,
        panelSurface: EdgeRevealPanelSurface = .material,
        panelBorderOpacity: Double = 0.12,
        increasedContrastPanelBorderOpacity: Double = 0.42,
        panelBorderWidth: CGFloat = 1,
        panelShadowOpacity: Double = 0.16,
        panelShadowRadius: CGFloat = 22,
        panelShadowX: CGFloat = 8,
        panelShadowY: CGFloat = 0,
        allowsBackgroundTapToDismiss: Bool = true,
        allowsLeadingSwipeToDismiss: Bool = true,
        accessibilityModalThreshold: CGFloat = 0.5,
        dismissalAccessibilityLabel: String = "Dismiss side panel",
        dismissalAccessibilityHint: String = "Closes the currently revealed side panel.",
        normalAnimationDuration: Double = 0.32,
        normalAnimationBounce: Double = 0,
        reducedMotionAnimationDuration: Double = 0.18
    ) {
        self.panelWidth = panelWidth
        self.minimumPanelWidth = minimumPanelWidth
        self.maximumPanelWidthFraction = maximumPanelWidthFraction
        self.leadingEdgeActivationWidth = leadingEdgeActivationWidth
        self.dragStartDistance = dragStartDistance
        self.revealThreshold = revealThreshold
        self.projectedTranslationMultiplier = projectedTranslationMultiplier
        self.fullRevealContentScale = fullRevealContentScale
        self.fullRevealContentCornerRadius = fullRevealContentCornerRadius
        self.scrimOpacity = scrimOpacity
        self.panelSurface = panelSurface
        self.panelBorderOpacity = panelBorderOpacity
        self.increasedContrastPanelBorderOpacity = increasedContrastPanelBorderOpacity
        self.panelBorderWidth = panelBorderWidth
        self.panelShadowOpacity = panelShadowOpacity
        self.panelShadowRadius = panelShadowRadius
        self.panelShadowX = panelShadowX
        self.panelShadowY = panelShadowY
        self.allowsBackgroundTapToDismiss = allowsBackgroundTapToDismiss
        self.allowsLeadingSwipeToDismiss = allowsLeadingSwipeToDismiss
        self.accessibilityModalThreshold = accessibilityModalThreshold
        self.dismissalAccessibilityLabel = dismissalAccessibilityLabel
        self.dismissalAccessibilityHint = dismissalAccessibilityHint
        self.normalAnimationDuration = normalAnimationDuration
        self.normalAnimationBounce = normalAnimationBounce
        self.reducedMotionAnimationDuration = reducedMotionAnimationDuration
    }

    /// A balanced panel suitable for most phone and tablet roots.
    public static let `default` = EdgeRevealConfiguration()

    /// A narrower treatment that leaves more of the host content visible.
    public static let compact = EdgeRevealConfiguration(
        panelWidth: .fraction(0.72),
        minimumPanelWidth: 240,
        fullRevealContentScale: 0.98,
        fullRevealContentCornerRadius: 22,
        scrimOpacity: 0.12
    )

    /// A full-screen leading-edge transition for moving between app destinations.
    public static let fullScreenNavigation = EdgeRevealConfiguration(
        panelWidth: .fraction(1),
        minimumPanelWidth: 0,
        maximumPanelWidthFraction: 1,
        fullRevealContentScale: 1,
        fullRevealContentCornerRadius: 0,
        scrimOpacity: 0,
        panelSurface: .opaque,
        panelBorderOpacity: 0,
        increasedContrastPanelBorderOpacity: 0,
        panelBorderWidth: 0,
        panelShadowOpacity: 0,
        panelShadowRadius: 0,
        panelShadowX: 0,
        allowsBackgroundTapToDismiss: false,
        normalAnimationDuration: 0.38
    )
}

// MARK: - Observable Store

/// Injectable visibility state for apps that prefer imperative presentation control.
@MainActor
@Observable
public final class EdgeRevealStore {
    /// Whether the panel is currently presented.
    public var isPresented: Bool

    /// Creates a store with an optional initial visibility state.
    public init(isPresented: Bool = false) {
        self.isPresented = isPresented
    }

    /// Presents the panel. The installed container supplies the configured animation.
    public func present() {
        isPresented = true
    }

    /// Dismisses the panel. The installed container supplies the configured animation.
    public func dismiss() {
        isPresented = false
    }

    /// Switches between the presented and hidden states.
    public func toggle() {
        isPresented.toggle()
    }
}

// MARK: - Root Public View

/// A full-screen container that hosts the app's normal content and a hidden leading panel.
@MainActor
public struct EdgeRevealContainer<Content: View, Panel: View>: View {
    @Binding private var isPresented: Bool
    private let configuration: EdgeRevealConfiguration
    private let onEvent: EdgeRevealEventHandler
    private let content: Content
    private let panel: Panel

    @State private var dragTranslation: CGFloat = 0
    @State private var dragDirection: EdgeRevealDragDirection = .undetermined
    @State private var isTrackingDrag: Bool = false
    @State private var pendingEvent: EdgeRevealEvent? = nil

    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var accessibilityReduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ScaledMetric(relativeTo: .body) private var dynamicTypeScale: CGFloat = 1

    /// Creates a container around a root content view and a hidden leading panel.
    public init(
        isPresented: Binding<Bool>,
        configuration: EdgeRevealConfiguration = .default,
        onEvent: @escaping EdgeRevealEventHandler = { _ in },
        @ViewBuilder content: () -> Content,
        @ViewBuilder panel: () -> Panel
    ) {
        _isPresented = isPresented
        self.configuration = configuration
        self.onEvent = onEvent
        self.content = content()
        self.panel = panel()
    }

    public var body: some View {
        GeometryReader { proxy in
            let containerSize = proxy.size
            let panelWidth = resolvedPanelWidth(in: containerSize.width)
            let edgeActivationWidth = resolvedEdgeActivationWidth(in: containerSize.width)
            let progress = revealProgress(panelWidth: panelWidth)

            ZStack(alignment: .leading) {
                panelLayer(width: panelWidth, height: containerSize.height, progress: progress)
                    .frame(width: panelWidth, height: containerSize.height, alignment: .leading)
                    .clipped(antialiased: true)
                    .zIndex(0)
                    .simultaneousGesture(revealGesture(
                        panelWidth: panelWidth,
                        edgeActivationWidth: edgeActivationWidth
                    ))

                contentLayer(
                    width: containerSize.width,
                    height: containerSize.height,
                    panelWidth: panelWidth,
                    progress: progress,
                    edgeActivationWidth: edgeActivationWidth
                )
                .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
                .clipped(antialiased: true)
                .zIndex(2)
            }
            .frame(width: containerSize.width, height: containerSize.height, alignment: .leading)
            .clipped(antialiased: true)
            .animation(resolvedAnimation, value: isPresented)
            .onChange(of: isPresented) { oldValue, newValue in
                guard oldValue != newValue else { return }

                dragTranslation = 0
                isTrackingDrag = false
                dragDirection = .undetermined

                let event = pendingEvent ?? fallbackEvent(for: newValue)
                pendingEvent = nil
                onEvent(event)
            }
        }
    }

    @ViewBuilder
    private func panelLayer(width: CGFloat, height: CGFloat, progress: CGFloat) -> some View {
        panel
            .frame(width: width, height: height, alignment: .leading)
            .background(panelBackground)
            .overlay {
                Rectangle()
                    .stroke(
                        Color.primary.opacity(resolvedPanelBorderOpacity),
                        lineWidth: max(0, configuration.panelBorderWidth)
                    )
            }
            .shadow(
                color: .black.opacity(clamped(configuration.panelShadowOpacity, lower: 0, upper: 1)),
                radius: max(0, configuration.panelShadowRadius),
                x: configuration.panelShadowX,
                y: configuration.panelShadowY
            )
            .offset(x: -width * (1 - progress))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(named: Text(configuration.dismissalAccessibilityLabel)) {
                completeTransition(
                    presented: false,
                    event: .dismissed(.accessibilityAction)
                )
            }
            .accessibilityHidden(progress < accessibilityModalThreshold)
    }

    @ViewBuilder
    private func contentLayer(
        width: CGFloat,
        height: CGFloat,
        panelWidth: CGFloat,
        progress: CGFloat,
        edgeActivationWidth: CGFloat
    ) -> some View {
        let cornerRadius = max(0, configuration.fullRevealContentCornerRadius) * progress

        content
            .frame(width: width, height: height, alignment: .topLeading)
            .overlay(contentDismissalOverlay(
                panelWidth: panelWidth,
                edgeActivationWidth: edgeActivationWidth,
                progress: progress
            ))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .offset(x: panelWidth * progress)
            .scaleEffect(contentScale(progress: progress), anchor: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(revealGesture(
                panelWidth: panelWidth,
                edgeActivationWidth: edgeActivationWidth
            ))
            .accessibilityHidden(progress >= accessibilityModalThreshold)
    }

    @ViewBuilder
    private func contentDismissalOverlay(
        panelWidth: CGFloat,
        edgeActivationWidth: CGFloat,
        progress: CGFloat
    ) -> some View {
        Color.black
            .opacity(clamped(configuration.scrimOpacity, lower: 0, upper: 1) * Double(progress))
            .contentShape(Rectangle())
            .allowsHitTesting(progress > 0)
            .onTapGesture {
                guard configuration.allowsBackgroundTapToDismiss, isPresented else { return }
                completeTransition(presented: false, event: .dismissed(.backgroundTap))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(configuration.dismissalAccessibilityLabel)
            .accessibilityHint(configuration.dismissalAccessibilityHint)
            .accessibilityAddTraits(.isButton)
            .accessibilityHidden(!configuration.allowsBackgroundTapToDismiss || progress < accessibilityModalThreshold)
    }

    @ViewBuilder
    private var panelBackground: some View {
        if accessibilityReduceTransparency || configuration.panelSurface == .opaque {
            colorScheme == .dark ? Color.black : Color.white
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }

    private var resolvedAnimation: Animation {
        if accessibilityReduceMotion {
            return .easeOut(duration: max(0, configuration.reducedMotionAnimationDuration))
        }

        return .snappy(
            duration: max(0, configuration.normalAnimationDuration),
            extraBounce: max(0, configuration.normalAnimationBounce)
        )
    }

    private var accessibilityModalThreshold: CGFloat {
        clamped(configuration.accessibilityModalThreshold, lower: 0, upper: 1)
    }

    private var resolvedPanelBorderOpacity: Double {
        let opacity = colorSchemeContrast == .increased
            ? configuration.increasedContrastPanelBorderOpacity
            : configuration.panelBorderOpacity
        return clamped(opacity, lower: 0, upper: 1)
    }

    private func resolvedPanelWidth(in containerWidth: CGFloat) -> CGFloat {
        let availableWidth = max(1, containerWidth)
        let maximumWidth = availableWidth * clamped(
            configuration.maximumPanelWidthFraction,
            lower: 0,
            upper: 1
        )
        let requestedWidth: CGFloat

        switch configuration.panelWidth {
        case let .fraction(fraction):
            requestedWidth = availableWidth * max(0, fraction)
        case let .points(points):
            requestedWidth = max(0, points)
        }

        let minimumWidth = min(max(0, configuration.minimumPanelWidth), maximumWidth)
        return min(max(requestedWidth, minimumWidth), maximumWidth)
    }

    private func resolvedEdgeActivationWidth(in containerWidth: CGFloat) -> CGFloat {
        let scaledWidth = max(0, configuration.leadingEdgeActivationWidth * dynamicTypeScale)
        return min(max(1, containerWidth), scaledWidth)
    }

    private func revealProgress(panelWidth: CGFloat) -> CGFloat {
        guard panelWidth > 0 else { return isPresented ? 1 : 0 }
        let baseProgress: CGFloat = isPresented ? 1 : 0
        return clamped(baseProgress + (dragTranslation / panelWidth), lower: 0, upper: 1)
    }

    private func contentScale(progress: CGFloat) -> CGFloat {
        let finalScale = clamped(configuration.fullRevealContentScale, lower: 0, upper: 1)
        return 1 - ((1 - finalScale) * progress)
    }

    private func revealGesture(
        panelWidth: CGFloat,
        edgeActivationWidth: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: max(0, configuration.dragStartDistance))
            .onChanged { value in
                updateDrag(
                    with: value,
                    panelWidth: panelWidth,
                    edgeActivationWidth: edgeActivationWidth
                )
            }
            .onEnded { value in
                finishDrag(with: value, panelWidth: panelWidth)
            }
    }

    private func updateDrag(
        with value: DragGesture.Value,
        panelWidth: CGFloat,
        edgeActivationWidth: CGFloat
    ) {
        guard dragDirection != .blocked else { return }

        let translation = value.translation
        let hasReachedDirectionLockDistance = max(
            abs(translation.width),
            abs(translation.height)
        ) >= max(0, configuration.dragStartDistance)

        guard hasReachedDirectionLockDistance else { return }

        if dragDirection == .undetermined {
            guard abs(translation.width) > abs(translation.height) else {
                dragDirection = .blocked
                return
            }

            guard canBeginHorizontalDrag(
                value,
                edgeActivationWidth: edgeActivationWidth
            ) else {
                dragDirection = .blocked
                return
            }

            dragDirection = .horizontal
        }

        guard dragDirection == .horizontal, panelWidth > 0 else { return }
        isTrackingDrag = true
        dragTranslation = translation.width
    }

    private func finishDrag(with value: DragGesture.Value, panelWidth: CGFloat) {
        defer {
            isTrackingDrag = false
            dragDirection = .undetermined
        }

        guard dragDirection == .horizontal, panelWidth > 0 else { return }

        let projectedTranslation = value.translation.width + (
            (value.predictedEndTranslation.width - value.translation.width)
                * max(0, configuration.projectedTranslationMultiplier)
        )
        let baseProgress: CGFloat = isPresented ? 1 : 0
        let projectedProgress = clamped(
            baseProgress + (projectedTranslation / panelWidth),
            lower: 0,
            upper: 1
        )
        let shouldPresent = projectedProgress >= clamped(
            configuration.revealThreshold,
            lower: 0,
            upper: 1
        )

        let event: EdgeRevealEvent = shouldPresent
            ? .presented(.leadingEdgeSwipe)
            : .dismissed(.leadingSwipe)
        completeTransition(presented: shouldPresent, event: event)
    }

    private func canBeginHorizontalDrag(
        _ value: DragGesture.Value,
        edgeActivationWidth: CGFloat
    ) -> Bool {
        if isPresented {
            return configuration.allowsLeadingSwipeToDismiss && value.translation.width < 0
        }

        return value.startLocation.x <= edgeActivationWidth && value.translation.width > 0
    }

    private func completeTransition(presented: Bool, event: EdgeRevealEvent) {
        guard isPresented != presented else {
            withAnimation(resolvedAnimation) {
                dragTranslation = 0
            }
            return
        }

        pendingEvent = event
        withAnimation(resolvedAnimation) {
            isPresented = presented
            dragTranslation = 0
        }
    }

    private func fallbackEvent(for isPresented: Bool) -> EdgeRevealEvent {
        isPresented ? .presented(.programmatic) : .dismissed(.programmatic)
    }
}

// MARK: - View Modifier Convenience

public extension View {
    /// Installs a leading edge-reveal panel using an injectable observable store.
    @MainActor
    func edgeRevealPanel<Panel: View>(
        store: EdgeRevealStore,
        configuration: EdgeRevealConfiguration = .default,
        onEvent: @escaping EdgeRevealEventHandler = { _ in },
        @ViewBuilder panel: () -> Panel
    ) -> some View {
        EdgeRevealStoreBridge(
            store: store,
            configuration: configuration,
            onEvent: onEvent,
            content: self,
            panel: panel()
        )
    }

    /// Installs a leading edge-reveal panel using existing host visibility state.
    @MainActor
    func edgeRevealPanel<Panel: View>(
        isPresented: Binding<Bool>,
        configuration: EdgeRevealConfiguration = .default,
        onEvent: @escaping EdgeRevealEventHandler = { _ in },
        @ViewBuilder panel: () -> Panel
    ) -> some View {
        EdgeRevealContainer(
            isPresented: isPresented,
            configuration: configuration,
            onEvent: onEvent,
            content: { self },
            panel: panel
        )
    }
}

// MARK: - Store Bridge

@MainActor
private struct EdgeRevealStoreBridge<Content: View, Panel: View>: View {
    let store: EdgeRevealStore
    let configuration: EdgeRevealConfiguration
    let onEvent: EdgeRevealEventHandler
    let content: Content
    let panel: Panel

    var body: some View {
        @Bindable var bindableStore = store

        EdgeRevealContainer(
            isPresented: $bindableStore.isPresented,
            configuration: configuration,
            onEvent: onEvent,
            content: { content },
            panel: { panel }
        )
    }
}

// MARK: - Internal Geometry & Physics Math

private enum EdgeRevealDragDirection {
    case undetermined
    case horizontal
    case blocked
}

private func clamped<T: Comparable>(_ value: T, lower: T, upper: T) -> T {
    min(max(value, lower), upper)
}

// MARK: - Interactive Preview Sandbox

#if DEBUG
@MainActor
private struct EdgeRevealPreviewSandbox: View {
    @State private var isPresented: Bool = false
    @State private var usesCompactConfiguration: Bool = false
    @State private var eventDescription: String = "No interaction recorded."

    private var configuration: EdgeRevealConfiguration {
        usesCompactConfiguration ? .compact : .default
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Try it") {
                    Button(isPresented ? "Hide panel" : "Show panel") {
                        isPresented.toggle()
                    }

                    Toggle("Use compact width", isOn: $usesCompactConfiguration)
                }

                Section("Interaction log") {
                    Text(eventDescription)
                        .foregroundStyle(.secondary)
                }

                Section("Gesture test") {
                    Text("Swipe right from the leading edge to reveal the panel. Swipe left, tap the shifted content, or use the accessibility action to dismiss it.")
                        .font(.body)
                }
            }
            .navigationTitle("Sample Content")
        }
        .edgeRevealPanel(
            isPresented: $isPresented,
            configuration: configuration,
            onEvent: { event in
                eventDescription = String(describing: event)
            },
            panel: {
                VStack(alignment: .leading, spacing: 20) {
                    Label("Side Panel", systemImage: "sidebar.leading")
                        .font(.title2.weight(.semibold))

                    Text("Replace this sample with your app's own navigation, settings, account controls, or contextual tools.")
                        .foregroundStyle(.secondary)

                    Divider()

                    Button {
                        isPresented = false
                    } label: {
                        Label("Dismiss", systemImage: "xmark")
                    }

                    Spacer()
                }
                .padding()
            }
        )
    }
}

#Preview("Edge Reveal Panel") {
    EdgeRevealPreviewSandbox()
}
#endif
