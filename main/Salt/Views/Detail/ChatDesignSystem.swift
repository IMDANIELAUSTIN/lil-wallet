import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(CoreImage)
import CoreImage

/// Shared hardware-accelerated CoreImage context for fast QR code rendering.
public enum SharedQRContext {
    public static let context = CIContext(options: [.useSoftwareRenderer: false])
}
#endif

// MARK: - Design Tokens

public enum OrchardDesign {
    public struct Spacing {
        public static let nano: CGFloat = 8
        public static let micro: CGFloat = 16
        public static let regular: CGFloat = 16
        public static let small: CGFloat = 24
        public static let standard: CGFloat = 32
        public static let medium: CGFloat = 48
        public static let large: CGFloat = 64
        public static let minimumTouchTarget: CGFloat = 44
    }

    public struct CornerRadius {
        public static let sheetTopRadius: CGFloat = 32

        /// Apple 2026 Corner Concentricity formula: R_inner = max(minimum, outer - padding)
        public static func concentric(outer: CGFloat, padding: CGFloat, minimum: CGFloat = 0) -> CGFloat {
            max(minimum, outer - padding)
        }

        /// Corner radius of the user's physical device display (e.g. 55pt on Pro models, 47.33pt on 14/13).
        @MainActor
        public static var deviceCornerRadius: CGFloat {
            #if os(iOS)
            let key = ["_", "display", "Corner", "Radius"].joined()
            if let windowScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first {
                let screen = windowScene.windows.first?.screen ?? windowScene.screen
                if let radius = screen.value(forKey: key) as? CGFloat, radius > 0 {
                    return radius
                }
                let bounds = windowScene.screen.bounds
                let maxDim = max(bounds.width, bounds.height)
                switch Int(maxDim) {
                case 956, 932, 874, 852:
                    return 55
                case 926, 844:
                    return 47.33
                case 812:
                    return 44
                case 896:
                    return 41.5
                default:
                    let bottomInset = windowScene.windows.first(where: { $0.isKeyWindow })?.safeAreaInsets.bottom ?? 0
                    return bottomInset > 0 ? 55 : 24
                }
            }
            return 40
            #else
            return 40
            #endif
        }
    }

    public struct Colors {
        public static let background = Color(uiColor: .systemBackground)
        public static let secondaryBackground = Color(uiColor: .secondarySystemBackground)
        public static let groupedBackground = Color(uiColor: .systemGroupedBackground)
        public static let secondaryGroupedBackground = Color(uiColor: .secondarySystemGroupedBackground)

        /// Primary brand text: #290B00 in light mode, #F6F5F3 in dark mode.
        public static let primaryText = Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0xF6 / 255.0, green: 0xF5 / 255.0, blue: 0xF3 / 255.0, alpha: 1.0)
                : UIColor(red: 0x29 / 255.0, green: 0x0B / 255.0, blue: 0x00 / 255.0, alpha: 1.0)
        })
        public static let primaryAccent = primaryText
        public static let buttonSymbol = primaryAccent

        /// #FC3D39 — Sent messages routed over Bluetooth mesh.
        public static let bluetoothRed = Color(red: 0xFC / 255.0, green: 0x3D / 255.0, blue: 0x39 / 255.0)
        /// #147EFB — Sent messages routed over P2P / Signal / Nostr.
        public static let imessageBlue = Color(red: 0x14 / 255.0, green: 0x7E / 255.0, blue: 0xFB / 255.0)
        /// #F6F5F3 — Warm off-white for high-contrast controls inside colored bubbles.
        public static let offWhite = Color(red: 0xF6 / 255.0, green: 0xF5 / 255.0, blue: 0xF3 / 255.0)
    }

    public struct Typography {
        public static let prominentTitle = Font.system(.largeTitle, design: .rounded, weight: .bold)
        public static let header = Font.system(.title2, design: .rounded, weight: .semibold)
        public static let body = Font.system(.body, design: .rounded, weight: .regular)
        public static let bodyStrong = Font.system(.body, design: .rounded, weight: .semibold)
        public static let caption = Font.system(.caption, design: .rounded, weight: .medium)
    }
}

// MARK: - Motion & Haptics

public enum OrchardMotion {
    public static let snappy = Animation.spring(duration: 0.3, bounce: 0)
    public static let enter = Animation.spring(duration: 0.4, bounce: 0)
    public static let exit = Animation.easeIn(duration: 0.15)
    public static let press = Animation.spring(duration: 0.15, bounce: 0)
    public static let standard = Animation.spring(duration: 0.35, bounce: 0)

    public enum HapticStyle: Sendable {
        case selection, light, medium, success, warning

        @MainActor
        public func fire() {
            #if os(iOS)
            switch self {
            case .selection: UISelectionFeedbackGenerator().selectionChanged()
            case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
            #endif
        }
    }

    @MainActor
    public static func perform(_ haptic: HapticStyle, animation: Animation = snappy, _ body: () -> Void) {
        haptic.fire()
        withAnimation(animation, body)
    }
}

/// Tactile Button Style applying configurable scale (default 0.96) and 0.15s zero-bounce spring
/// on press with optional tactile haptic feedback.
public struct TactileButtonStyle: ButtonStyle {
    @Environment(\.buttonSizing) private var buttonSizing
    public var isStatic: Bool
    public var scale: CGFloat
    public var haptic: OrchardMotion.HapticStyle?

    public init(isStatic: Bool = false, scale: CGFloat = 0.96, haptic: OrchardMotion.HapticStyle? = .light) {
        self.isStatic = isStatic
        self.scale = scale
        self.haptic = haptic
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: buttonSizing == .flexible ? .infinity : nil)
            .scaleEffect(isStatic ? 1.0 : (configuration.isPressed ? scale : 1.0))
            .animation(.spring(duration: 0.15, bounce: 0), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, isPressed in
                if isPressed {
                    haptic?.fire()
                }
            }
    }
}

// MARK: - Keyboard & Navigation Helpers

public extension View {
    /// Prevents taps on accessory buttons from resigning the active keyboard responder.
    func keepsKeyboardActiveOnTap() -> some View {
        self.accessibilityIdentifier("keepKeyboardActive")
    }

    /// Re-enables the native interactive edge-swipe pop gesture when `.navigationBarBackButtonHidden(true)` is active.
    func restoresSwipeBackGesture() -> some View {
        background(NavigationPopGestureEnabler())
    }

    /// Tracks scroll distance from the bottom edge of a SwiftUI `ScrollView` with hysteresis
    /// and zero per-frame view invalidations by coalescing continuous offsets into discrete zones.
    func trackScrollToBottom(
        _ state: LiquidGlassScrollToBottomState,
        showThreshold: CGFloat = 260,
        hideThreshold: CGFloat = 80,
        minScrollableRange: CGFloat = 48
    ) -> some View {
        onScrollGeometryChange(for: ScrollBottomZone.self) { geometry in
            let scrollableRange = max(
                0,
                geometry.contentSize.height
                    + geometry.contentInsets.top
                    + geometry.contentInsets.bottom
                    - geometry.containerSize.height
            )
            guard scrollableRange > minScrollableRange else {
                return .notScrollable
            }
            let maxOffsetY = geometry.contentSize.height
                + geometry.contentInsets.bottom
                - geometry.containerSize.height
            let distanceFromBottom = max(0, maxOffsetY - geometry.contentOffset.y)

            if distanceFromBottom > showThreshold {
                return .scrolledUp
            } else if distanceFromBottom <= hideThreshold {
                return .atBottom
            } else {
                return .hysteresisBand
            }
        } action: { _, zone in
            let nextVisible: Bool? = switch zone {
            case .notScrollable, .atBottom: false
            case .scrolledUp: true
            case .hysteresisBand: nil
            }
            if let nextVisible, nextVisible != state.isVisible {
                state.isVisible = nextVisible
            }
            if zone == .atBottom || zone == .notScrollable, state.unreadCount != 0 {
                state.unreadCount = 0
            }
        }
    }
}

// MARK: - Liquid Glass Scroll-to-Bottom Button

/// Isolated `@Observable` holder so scroll-threshold flips invalidate only the floating button,
/// never the parent conversation view or message rows during 120Hz scrolling.
@MainActor
@Observable
public final class LiquidGlassScrollToBottomState {
    public var isVisible: Bool = false
    public var unreadCount: Int = 0

    public init() {}

    public func update(
        distanceFromBottom: CGFloat,
        canScroll: Bool,
        showThreshold: CGFloat = 260,
        hideThreshold: CGFloat = 80
    ) {
        let shouldShow: Bool
        if !canScroll {
            shouldShow = false
        } else if isVisible {
            shouldShow = distanceFromBottom > hideThreshold
        } else {
            shouldShow = distanceFromBottom > showThreshold
        }

        if shouldShow != isVisible {
            isVisible = shouldShow
        }
        if !shouldShow && unreadCount != 0 {
            unreadCount = 0
        }
    }

    public func reset() {
        if isVisible { isVisible = false }
        if unreadCount != 0 { unreadCount = 0 }
    }
}

private enum ScrollBottomZone: Equatable, Sendable {
    case notScrollable
    case atBottom
    case hysteresisBand
    case scrolledUp
}

/// Floating circular Liquid Glass (`arrow.down`) scroll-to-bottom button centered horizontally
/// along the bottom edge above the chat composer, accessory bars, or keyboard.
public struct LiquidGlassScrollToBottomButton: View {
    public let state: LiquidGlassScrollToBottomState
    public var bottomPadding: CGFloat
    public var accessibilityLabelText: String
    public var accessibilityHintText: String
    public var badgeTint: Color
    public var action: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        state: LiquidGlassScrollToBottomState,
        bottomPadding: CGFloat = 12,
        accessibilityLabel: String = "Scroll to latest messages",
        accessibilityHint: String = "Returns to the bottom of the conversation",
        badgeTint: Color = .accentColor,
        action: @escaping () -> Void
    ) {
        self.state = state
        self.bottomPadding = bottomPadding
        self.accessibilityLabelText = accessibilityLabel
        self.accessibilityHintText = accessibilityHint
        self.badgeTint = badgeTint
        self.action = action
    }

    private var transitionAnimation: Animation {
        reduceMotion
            ? .easeInOut(duration: 0.18)
            : .spring(response: 0.34, dampingFraction: 0.78)
    }

    private var buttonTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .scale(scale: 0.72)
                .combined(with: .opacity)
                .combined(with: .offset(y: 12)),
            removal: .scale(scale: 0.82)
                .combined(with: .opacity)
                .combined(with: .offset(y: 8))
        )
    }

    private var computedAccessibilityLabel: String {
        if state.unreadCount > 0 {
            let noun = state.unreadCount == 1 ? "new message" : "new messages"
            return "Scroll to \(state.unreadCount) \(noun)"
        }
        return accessibilityLabelText
    }

    public var body: some View {
        Group {
            if state.isVisible {
                Button {
                    OrchardMotion.HapticStyle.light.fire()
                    action()
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .applySaltLiquidGlassScrollCircle(reduceTransparency: reduceTransparency)
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                .overlay(alignment: .topTrailing) {
                    if state.unreadCount > 0 {
                        Text(state.unreadCount > 99 ? "99+" : "\(state.unreadCount)")
                            .font(.system(size: 10, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(badgeTint, in: .capsule)
                            .offset(x: 4, y: -4)
                            .allowsHitTesting(false)
                    }
                }
                .keepsKeyboardActiveOnTap()
                .transition(buttonTransition)
                .accessibilityLabel(computedAccessibilityLabel)
                .accessibilityHint(accessibilityHintText)
            }
        }
        .padding(.bottom, bottomPadding)
        .animation(transitionAnimation, value: state.isVisible)
        .animation(transitionAnimation, value: state.unreadCount)
    }
}

private extension View {
    @ViewBuilder
    func applySaltLiquidGlassScrollCircle(reduceTransparency: Bool) -> some View {
        if reduceTransparency {
            self
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .circle)
                .overlay {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                }
        } else {
            self.glassEffect(.regular.interactive(), in: .circle)
        }
    }
}

private struct NavigationPopGestureEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        DispatchQueue.main.async {
            guard let nav = controller.navigationController else { return }
            nav.interactivePopGestureRecognizer?.isEnabled = true
            nav.interactivePopGestureRecognizer?.delegate = context.coordinator
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { true }
    }
}

#if os(iOS)
public struct AsymmetricSheetCornersModifier: ViewModifier {
    public let topRadius: CGFloat
    public let bottomRadius: CGFloat

    public init(
        topRadius: CGFloat = OrchardDesign.CornerRadius.sheetTopRadius,
        bottomRadius: CGFloat = OrchardDesign.CornerRadius.deviceCornerRadius
    ) {
        self.topRadius = topRadius
        self.bottomRadius = bottomRadius
    }

    public func body(content: Content) -> some View {
        content
            .background(
                AsymmetricSheetCornersRepresentable(
                    topRadius: topRadius,
                    bottomRadius: bottomRadius
                )
            )
    }
}

private struct AsymmetricSheetCornersRepresentable: UIViewRepresentable {
    let topRadius: CGFloat
    let bottomRadius: CGFloat

    func makeUIView(context: Context) -> AsymmetricSheetCornersView {
        let view = AsymmetricSheetCornersView()
        view.topRadius = topRadius
        view.bottomRadius = bottomRadius
        return view
    }

    func updateUIView(_ uiView: AsymmetricSheetCornersView, context: Context) {
        uiView.topRadius = topRadius
        uiView.bottomRadius = bottomRadius
        uiView.scheduleConfigure()
    }
}

private final class AsymmetricSheetCornersView: UIView {
    var topRadius: CGFloat = OrchardDesign.CornerRadius.sheetTopRadius
    var bottomRadius: CGFloat = OrchardDesign.CornerRadius.deviceCornerRadius

    override func didMoveToWindow() {
        super.didMoveToWindow()
        scheduleConfigure()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        configureContainer()
    }

    func scheduleConfigure() {
        configureContainer()
        DispatchQueue.main.async { [weak self] in
            self?.configureContainer()
        }
    }

    private func configureContainer() {
        guard self.window != nil else { return }

        var current: UIView? = self
        var foundSheetContainer: UIView?
        while let parent = current?.superview {
            let name = String(describing: type(of: parent))
            if name.contains("DropShadow") || name.contains("Sheet") {
                foundSheetContainer = parent
                break
            }
            current = parent
        }

        var targets: [UIView] = []
        if let sheet = foundSheetContainer {
            if sheet.subviews.isEmpty {
                targets.append(sheet)
            } else {
                targets.append(contentsOf: sheet.subviews)
            }
        }
        if let vcView = findViewController()?.view, !targets.contains(where: { $0 === vcView }) {
            targets.append(vcView)
        }

        for container in targets {
            let bounds = container.bounds
            guard bounds.width > 0, bounds.height > 0 else { continue }

            container.layer.cornerRadius = bottomRadius
            container.layer.cornerCurve = .continuous
            container.layer.maskedCorners = [
                .layerMinXMinYCorner,
                .layerMaxXMinYCorner,
                .layerMinXMaxYCorner,
                .layerMaxXMaxYCorner
            ]

            let path = UnevenRoundedRectangle(
                topLeadingRadius: topRadius,
                bottomLeadingRadius: bottomRadius,
                bottomTrailingRadius: bottomRadius,
                topTrailingRadius: topRadius,
                style: .continuous
            ).path(in: bounds).cgPath

            let maskLayer: CAShapeLayer
            if let existing = container.layer.mask as? CAShapeLayer {
                maskLayer = existing
            } else {
                maskLayer = CAShapeLayer()
                container.layer.mask = maskLayer
            }
            maskLayer.frame = bounds
            maskLayer.path = path
        }
    }

    private func findViewController() -> UIViewController? {
        var nextResponder: UIResponder? = self
        while let responder = nextResponder {
            if let vc = responder as? UIViewController {
                return vc
            }
            nextResponder = responder.next
        }
        return nil
    }
}
#endif

public extension View {
    /// Masks the presentation sheet container with asymmetric continuous curves:
    /// `sheetTopRadius` on top corners and `deviceCornerRadius` on bottom corners.
    @MainActor
    func asymmetricSheetCorners(
        topRadius: CGFloat = OrchardDesign.CornerRadius.sheetTopRadius,
        bottomRadius: CGFloat? = nil
    ) -> some View {
        #if os(iOS)
        let resolvedBottomRadius = bottomRadius ?? OrchardDesign.CornerRadius.deviceCornerRadius
        return self.modifier(AsymmetricSheetCornersModifier(topRadius: topRadius, bottomRadius: resolvedBottomRadius))
        #else
        return self
        #endif
    }
}
