//
//  ContentView.swift
//  Salt
//
//  Created by Daniel Lee Austin on 11/28/21.
//

import SwiftUI
import CoreData

struct ContentView: View {
    @State var activeTab = CommandLine.arguments.contains("-openChatTab") ? 2 : 0
    @State private var lastNonProminentTab = 0
    @State private var showScanSheet = false
    @State private var isChatAtRoot = true
    @State private var lastTabSwipeTime: Date = .distantPast
    @State private var playerConfig = PlayerContainerConfig()
    @EnvironmentObject var wallet: Wallet
    @EnvironmentObject var appearance: Appearance
    @EnvironmentObject var mediaPlayer: MediaPlayerManager
    @EnvironmentObject var mediaArchive: MediaArchiveStore
    @EnvironmentObject var transcodeManager: MediaTranscodeManager
    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var showMoneyOrderSheet = false
    @State private var incomingMoneyOrderURL: URL?
    @State private var incomingPayCardPayload: MultiAddressPayCardPayload?
    @State private var timeRemaining = 3
    
    private let minDragTranslationForSwipe: CGFloat = 50
    private let minPredictedTranslationForSwipe: CGFloat = 120
    
    private var tabSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .local)
            .onEnded { value in
                handleHorizontalSwipe(
                    translation: value.translation,
                    predictedEndTranslation: value.predictedEndTranslation
                )
            }
    }
    
    private func handleHorizontalSwipe(translation: CGSize, predictedEndTranslation: CGSize) {
        guard !playerConfig.attachExpandedPlayer else { return }
        let now = Date()
        guard now.timeIntervalSince(lastTabSwipeTime) > 0.25 else { return }
        
        let horizontal = translation.width
        let vertical = translation.height
        let predictedHorizontal = predictedEndTranslation.width
        
        guard abs(horizontal) > abs(vertical) * 1.5 else { return }
        guard abs(horizontal) > minDragTranslationForSwipe || abs(predictedHorizontal) > minPredictedTranslationForSwipe else { return }
        
        if horizontal < 0 && activeTab == 0 {
            lastTabSwipeTime = now
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.86)) {
                activeTab = 2
            }
        } else if horizontal > 0 && activeTab == 2 && isChatAtRoot {
            lastTabSwipeTime = now
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.86)) {
                activeTab = 0
            }
        }
    }

    private func currentWindowSize() -> CGSize {
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first {
            return scene.screen.bounds.size
        }
        return CGSize(width: 393, height: 852)
    }

    private func handleDebugLaunchPlayerIfNeeded() {
        let args = CommandLine.arguments
        let demos = Wallet.demoObjects().compactMap { $0.resolvedMediaItem() }
        guard !demos.isEmpty else { return }

        if args.contains("-openVideoPlayer"),
           let videoItem = demos.first(where: { $0.kind == .videoPodcast }) ?? demos.first(where: { $0.kind.isVideoCapable }) {
            mediaPlayer.play(videoItem, queue: demos, autoExpand: true)
        } else if args.contains("-openVideoOffPlayer"),
                  let videoItem = demos.first(where: { $0.kind == .videoPodcast }) ?? demos.first(where: { $0.kind.isVideoCapable }) {
            mediaPlayer.play(videoItem, queue: demos, autoExpand: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if mediaPlayer.isVideoEnabled {
                    mediaPlayer.toggleVideoOutput()
                }
            }
        } else if args.contains("-openMusicPlayer"),
                  let musicItem = demos.first(where: { $0.kind == .song }) {
            mediaPlayer.play(musicItem, queue: demos, autoExpand: true)
        } else if args.contains("-openMiniPlayer"),
                  let firstItem = demos.first {
            mediaPlayer.play(firstItem, queue: demos, autoExpand: false)
        }
    }
    
    var body: some View {
        ZStack {
            if showLaunchScreen() {
                // loading view
                VStack {
                    Spacer()
                    Image("SettingsLogo")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 56, height: 56)
                        .foregroundStyle(appearance.getAppColor())
                    Spacer()
                }
            } else {
                if #available(iOS 27.0, *) {
                    TabView(selection: $activeTab) {
                        Tab(value: 0) {
                            CoinsView()
                                .environmentObject(wallet)
                                .environmentObject(mediaPlayer)
                                .environment(\.managedObjectContext, viewContext)
                        } label: {
                            Label("Home", systemImage: activeTab == 0 ? "house.fill" : "house")
                                .environment(\.symbolVariants, activeTab == 0 ? .fill : .none)
                        }
                        
                        Tab(value: 1, role: .prominent) {
                            if lastNonProminentTab == 2 {
                                ChatView(activeTab: $activeTab, isAtRoot: $isChatAtRoot)
                                    .environmentObject(wallet)
                                    .environmentObject(appearance)
                                    .environmentObject(mediaPlayer)
                                    .environment(\.managedObjectContext, viewContext)
                            } else {
                                CoinsView()
                                    .environmentObject(wallet)
                                    .environmentObject(mediaPlayer)
                                    .environment(\.managedObjectContext, viewContext)
                            }
                        } label: {
                            Label("Scan", systemImage: "qrcode")
                                .environment(\.symbolVariants, .none)
                        }
                        
                        Tab(value: 2) {
                            ChatView(activeTab: $activeTab, isAtRoot: $isChatAtRoot)
                                .environmentObject(wallet)
                                .environmentObject(appearance)
                                .environmentObject(mediaPlayer)
                                .environment(\.managedObjectContext, viewContext)
                        } label: {
                            Label("Chat", systemImage: activeTab == 2 ? "message.fill" : "message")
                                .environment(\.symbolVariants, activeTab == 2 ? .fill : .none)
                        }
                    }
                    .tint(appearance.getAppColor())
                    .overlay(alignment: .topLeading) {
                        if playerConfig.attachExpandedPlayer {
                            PlayerContainer(
                                config: $playerConfig,
                                isExpandedSlot: true
                            )
                            .environmentObject(mediaPlayer)
                            .environmentObject(appearance)
                            .transition(.identity)
                        }
                    }
                    .tabViewBottomAccessory(isEnabled: mediaPlayer.hasActiveItem) {
                        PlayerContainer(
                            config: $playerConfig,
                            isExpandedSlot: false
                        )
                        .environmentObject(mediaPlayer)
                        .environmentObject(appearance)
                    }
                    .tabBarMinimizeBehavior(.onScrollDown)
                    .simultaneousGesture(tabSwipeGesture)
                    .background(
                        TabBarConfigurator(
                            activeTab: activeTab,
                            isExpandedPlayerAttached: playerConfig.attachExpandedPlayer,
                            onHorizontalSwipe: handleHorizontalSwipe
                        )
                    )
                } else {
                    let legacyTabs = TabView(selection: $activeTab) {
                        CoinsView()
                            .environmentObject(wallet)
                            .environmentObject(mediaPlayer)
                            .environment(\.managedObjectContext, viewContext)
                            .tabItem {
                                Image(systemName: activeTab == 0 ? "house.fill" : "house")
                                    .font(.system(size: 20, design: .rounded))
                                    .environment(\.symbolVariants, activeTab == 0 ? .fill : .none)
                                Text("Home")
                            }
                            .tag(0)
                        
                        CoinsView()
                            .environmentObject(wallet)
                            .environmentObject(mediaPlayer)
                            .environment(\.managedObjectContext, viewContext)
                            .tabItem {
                                Image(systemName: "qrcode")
                                    .font(.system(size: 20, design: .rounded))
                                Text("Scan")
                            }
                            .tag(1)
                        
                        ChatView(activeTab: $activeTab, isAtRoot: $isChatAtRoot)
                            .environmentObject(wallet)
                            .environmentObject(appearance)
                            .environmentObject(mediaPlayer)
                            .environment(\.managedObjectContext, viewContext)
                            .tabItem {
                                Image(systemName: activeTab == 2 ? "message.fill" : "message")
                                    .font(.system(size: 20, design: .rounded))
                                    .environment(\.symbolVariants, activeTab == 2 ? .fill : .none)
                                Text("Chat")
                            }
                            .tag(2)
                    }
                    .tint(appearance.getAppColor())
                    .overlay(alignment: .topLeading) {
                        if playerConfig.attachExpandedPlayer {
                            PlayerContainer(
                                config: $playerConfig,
                                isExpandedSlot: true
                            )
                            .environmentObject(mediaPlayer)
                            .environmentObject(appearance)
                            .transition(.identity)
                        }
                    }
                    .simultaneousGesture(tabSwipeGesture)
                    .background(
                        TabBarConfigurator(
                            activeTab: activeTab,
                            isExpandedPlayerAttached: playerConfig.attachExpandedPlayer,
                            onHorizontalSwipe: handleHorizontalSwipe
                        )
                    )

                    if #available(iOS 26.1, *) {
                        legacyTabs
                            .tabViewBottomAccessory(isEnabled: mediaPlayer.hasActiveItem) {
                                PlayerContainer(
                                    config: $playerConfig,
                                    isExpandedSlot: false
                                )
                                .environmentObject(mediaPlayer)
                                .environmentObject(appearance)
                            }
                            .tabBarMinimizeBehavior(.onScrollDown)
                    } else {
                        legacyTabs
                            .overlay(alignment: .bottom) {
                                if mediaPlayer.hasActiveItem && !playerConfig.attachExpandedPlayer {
                                    PlayerContainer(
                                        config: $playerConfig,
                                        isExpandedSlot: false
                                    )
                                    .environmentObject(mediaPlayer)
                                    .environmentObject(appearance)
                                    .frame(height: 54)
                                    .glassEffect(.regular, in: Capsule())
                                    .padding(.horizontal, 16)
                                    .padding(.bottom, 64)
                                }
                            }
                    }
                }
            }
        }
        .fontDesign(appearance.getAppFont())
        .foregroundStyle(Color.appPrimary)
        .animation(.easeInOut(duration: 0.16), value: showLaunchScreen())
        .onChange(of: activeTab) { oldValue, newValue in
            if newValue == 1 {
                activeTab = lastNonProminentTab
                showScanSheet = true
            } else {
                lastNonProminentTab = newValue
            }
        }
        .onChange(of: mediaPlayer.expandRequestToken) { _, newToken in
            guard newToken != nil else { return }
            let windowSize = currentWindowSize()
            if !playerConfig.attachExpandedPlayer {
                playerConfig.ensureAnchorRect(defaultAnchorSize: windowSize)
                playerConfig.attachExpandedPlayer = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                    withAnimation(playerConfig.animation) {
                        playerConfig.expandPlayer = true
                        playerConfig.dragOffset = 0
                    }
                }
            } else if !playerConfig.expandPlayer {
                withAnimation(playerConfig.animation) {
                    playerConfig.expandPlayer = true
                    playerConfig.dragOffset = 0
                }
            }
        }
        .onChange(of: mediaPlayer.currentItem) { _, newItem in
            if newItem == nil {
                withAnimation(playerConfig.animation) {
                    playerConfig.expandPlayer = false
                    playerConfig.dragOffset = 0
                }
                playerConfig.attachExpandedPlayer = false
            }
        }
        .sheet(isPresented: $showScanSheet) {
            ScanQRView()
                .environmentObject(wallet)
                .environmentObject(appearance)
                .environment(\.managedObjectContext, viewContext)
                .tint(appearance.getAppColor())
                .fontDesign(appearance.getAppFont())
        .foregroundStyle(Color.appPrimary)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            appearance.updateNavBarTypography()
            handleDebugLaunchPlayerIfNeeded()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                Task { await RealtimeStatusCoordinator.shared.reconcileStaleOnForegroundResume() }
            case .background:
                RealtimeStatusCoordinator.shared.disconnectSocket()
            default:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .saltMoneyOrderUniversalLink)) { note in
            if let url = note.object as? URL {
                incomingMoneyOrderURL = url
                showMoneyOrderSheet = true
            }
        }
        .sheet(isPresented: $showMoneyOrderSheet) {
            ReceiveECashMoneyOrderSheet(initialUniversalLinkURL: incomingMoneyOrderURL)
                .environmentObject(appearance)
                .tint(appearance.getAppColor())
                .fontDesign(appearance.getAppFont())
        }
        .onReceive(NotificationCenter.default.publisher(for: .saltTapToPayCardLink)) { note in
            if let cardPayload = note.object as? MultiAddressPayCardPayload {
                incomingPayCardPayload = cardPayload
            }
        }
        .sheet(item: $incomingPayCardPayload) { cardPayload in
            TapToPayCardSheet(cardPayload: cardPayload)
                .environmentObject(wallet)
                .environmentObject(appearance)
                .tint(appearance.getAppColor())
                .fontDesign(appearance.getAppFont())
        }
        .task {
            try? await Task.sleep(for: .seconds(3))
            self.timeRemaining = 0
        }
    }
    
    func showLaunchScreen() -> Bool {
        // show launch screen if we're waiting for portfolio/tokens, OR if timer is at 0
        return (wallet.loadingPortfolio || wallet.loadingTokens) && self.timeRemaining > 0
    }
}

private struct TabBarConfigurator: UIViewRepresentable {
    var activeTab: Int
    var isExpandedPlayerAttached: Bool
    var onHorizontalSwipe: (CGSize, CGSize) -> Void
    
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var didInstallPanGesture = false
        var isExpandedPlayerAttached = false
        var onHorizontalSwipe: (CGSize, CGSize) -> Void
        
        init(onHorizontalSwipe: @escaping (CGSize, CGSize) -> Void) {
            self.onHorizontalSwipe = onHorizontalSwipe
        }
        
        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard !isExpandedPlayerAttached, gesture.state == .ended, let view = gesture.view else { return }
            let translation = gesture.translation(in: view)
            let velocity = gesture.velocity(in: view)
            let predictedEnd = CGSize(
                width: translation.x + velocity.x * 0.15,
                height: translation.y + velocity.y * 0.15
            )
            onHorizontalSwipe(
                CGSize(width: translation.x, height: translation.y),
                predictedEnd
            )
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard !isExpandedPlayerAttached else { return false }
            var current = touch.view
            while let view = current {
                if view is UITabBar || view is UIControl {
                    return false
                }
                current = view.superview
            }
            if let rootView = gestureRecognizer.view {
                let location = touch.location(in: rootView)
                // Avoid competing with touches on the bottom accessory MiniPlayer or tab bar chrome.
                if location.y > rootView.bounds.height - 135 {
                    return false
                }
            }
            return true
        }
        
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(onHorizontalSwipe: onHorizontalSwipe)
    }
    
    private static let symbolConfig: UIImage.SymbolConfiguration = {
        let font = UIFont.systemFont(ofSize: 20, weight: .regular)
        let descriptor = font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor
        let roundedFont = UIFont(descriptor: descriptor, size: 20)
        return UIImage.SymbolConfiguration(font: roundedFont)
    }()
    
    private static let houseImage = UIImage(systemName: "house", withConfiguration: symbolConfig)
    private static let houseFillImage = UIImage(systemName: "house.fill", withConfiguration: symbolConfig)
    private static let qrCodeImage = UIImage(systemName: "qrcode", withConfiguration: symbolConfig)
    private static let messageImage = UIImage(systemName: "message", withConfiguration: symbolConfig)
    private static let messageFillImage = UIImage(systemName: "message.fill", withConfiguration: symbolConfig)
    private static let shippingboxImage = UIImage(systemName: "shippingbox", withConfiguration: symbolConfig)
    private static let shippingboxFillImage = UIImage(systemName: "shippingbox.fill", withConfiguration: symbolConfig)
    
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let coordinator = context.coordinator
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            self.configureTabBar(from: view, coordinator: coordinator)
        }
        return view
    }
    
    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onHorizontalSwipe = onHorizontalSwipe
        context.coordinator.isExpandedPlayerAttached = isExpandedPlayerAttached
        self.configureTabBar(from: uiView, coordinator: context.coordinator)
    }
    
    private func findTabBar(in root: UIView) -> UITabBar? {
        if let bar = root as? UITabBar { return bar }
        for subview in root.subviews {
            if let bar = findTabBar(in: subview) { return bar }
        }
        return nil
    }
    
    private func findTabBarController(in vc: UIViewController) -> UITabBarController? {
        if let tbc = vc as? UITabBarController { return tbc }
        for child in vc.children {
            if let tbc = findTabBarController(in: child) { return tbc }
        }
        return nil
    }
    
    private func configureTabBar(from view: UIView, coordinator: Coordinator) {
        guard let window = view.window ?? UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }),
            let tabBar = findTabBar(in: window) else {
            return
        }
        
        if #available(iOS 18.0, *),
           let rootVC = window.rootViewController,
           let tbc = findTabBarController(in: rootVC) {
            if !coordinator.didInstallPanGesture {
                let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
                pan.cancelsTouchesInView = false
                pan.delegate = coordinator
                tbc.view.addGestureRecognizer(pan)
                coordinator.didInstallPanGesture = true
            }
            for tab in tbc.tabs {
                switch tab.title {
                case "Home":
                    tab.image = Self.houseImage
                    if #available(iOS 26.1, *) {
                        tab.selectedImage = Self.houseFillImage
                    }
                case "Chat":
                    tab.image = Self.messageImage
                    if #available(iOS 26.1, *) {
                        tab.selectedImage = Self.messageFillImage
                    }
                case "Objects":
                    tab.image = Self.shippingboxImage
                    if #available(iOS 26.1, *) {
                        tab.selectedImage = Self.shippingboxFillImage
                    }
                case "Scan":
                    tab.image = Self.qrCodeImage
                    if #available(iOS 26.1, *) {
                        tab.selectedImage = Self.qrCodeImage
                    }
                default:
                    break
                }
            }
        }
        
        if let items = tabBar.items {
            for item in items {
                switch item.title {
                case "Home":
                    item.image = Self.houseImage
                    item.selectedImage = Self.houseFillImage
                case "Chat":
                    item.image = Self.messageImage
                    item.selectedImage = Self.messageFillImage
                case "Objects":
                    item.image = Self.shippingboxImage
                    item.selectedImage = Self.shippingboxFillImage
                case "Scan":
                    item.image = Self.qrCodeImage
                    item.selectedImage = Self.qrCodeImage
                default:
                    break
                }
            }
        }
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
            .environmentObject(Wallet())
            .environmentObject(Appearance())
            .environmentObject(MediaPlayerManager())
            .environmentObject(MediaArchiveStore())
            .environmentObject(MediaTranscodeManager())
    }
}
