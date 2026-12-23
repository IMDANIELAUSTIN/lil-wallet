// xcode: set sdk=iOS

//
//  ContentView.swift
//  Salt
//
//  Created by Daniel Lee Austin on 11/28/21.
//

import SwiftUI
import CoreData

struct ContentView: View {
    @State private var activeTab = 0
    @State private var showScanSheet = false
    @State private var showActivityView = CommandLine.arguments.contains("-openActivity")
    @State private var showSettingsView = CommandLine.arguments.contains("-openSettings")
    @State private var showNewChatSheet = false
    @State private var chatNavigationPath: [ChatCategory] = []
    @State private var chatSessionState = ChatSessionState()
    @State private var isChatAtRoot = true
    @State private var isChatPresented = CommandLine.arguments.contains("-openChatTab")
    @State private var experienceModeStore = SaltExperienceModeStore.shared
    @State private var securityPrefs = SaltSecurityPreferences.shared
    @State private var advancedModeAccess = SaltAdvancedModeAccess.shared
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
    @AppStorage("salt.onboarding.completed.v1") private var onboardingCompleted = false
    @State private var tipCoordinator = SaltTipCoordinator.shared
    
    private func presentChats() {
        isChatPresented = true
    }

    private var homeContent: some View {
        CoinsView(onShowChats: presentChats)
            .environmentObject(wallet)
            .environmentObject(mediaPlayer)
            .environment(\.managedObjectContext, viewContext)
    }

    private var chatDestination: some View {
        NavigationStack(path: $chatNavigationPath) {
            ChatView(
                activeTab: $activeTab,
                isAtRoot: $isChatAtRoot,
                session: chatSessionState,
                navigationPath: $chatNavigationPath
            )
                .environmentObject(wallet)
                .environmentObject(appearance)
                .environmentObject(mediaPlayer)
                .environment(\.managedObjectContext, viewContext)
                .navigationTitle("Chats")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if isChatAtRoot {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                isChatPresented = false
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.headline)
                            }
                            .accessibilityLabel("Back to Home")
                            .accessibilityHint("Returns to the Home view.")
                        }

                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                showNewChatSheet = true
                            } label: {
                                Image(systemName: "square.and.pencil")
                                    .font(.headline)
                            }
                            .accessibilityLabel("New Message")
                        }
                    }
                }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .containerBackground(Color(uiColor: .systemGroupedBackground), for: .navigation)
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
            Color(uiColor: .systemGroupedBackground)
                .ignoresSafeArea()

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
            } else if !onboardingCompleted && !CommandLine.arguments.contains("-skipOnboarding") {
                SaltOnboardingView()
                    .environmentObject(appearance)
            } else {
                NavigationStack {
                Group {
                    if #available(iOS 27.0, *) {
                    TabView(selection: $activeTab) {
                        Tab(value: 0) {
                            homeContent
                        } label: {
                            Label("Home", systemImage: activeTab == 0 ? "house.fill" : "house")
                                .environment(\.symbolVariants, activeTab == 0 ? .fill : .none)
                        }
                        
                        Tab(value: 1, role: .prominent) {
                            homeContent
                        } label: {
                            Label("Scan", systemImage: "qrcode")
                                .environment(\.symbolVariants, .none)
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
                    .background(TabBarConfigurator())
                    } else {
                    let legacyTabs = TabView(selection: $activeTab) {
                        homeContent
                            .tabItem {
                                Image(systemName: activeTab == 0 ? "house.fill" : "house")
                                    .font(.system(size: 20, design: .rounded))
                                    .environment(\.symbolVariants, activeTab == 0 ? .fill : .none)
                                Text("Home")
                            }
                            .tag(0)
                        
                        homeContent
                            .tabItem {
                                Image(systemName: "qrcode")
                                    .font(.system(size: 20, design: .rounded))
                                Text("Scan")
                            }
                            .tag(1)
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
                    .background(TabBarConfigurator())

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
                                    .saltAdaptiveGlass(in: Capsule())
                                    .padding(.horizontal, 16)
                                    .padding(.bottom, 64)
                                }
                            }
                    }
                }
                }
                .navigationTitle(experienceModeStore.mode == .simple ? "Simple" : "Advanced")
                .navigationBarTitleDisplayMode(.inline)
                .containerBackground(Color(uiColor: .systemGroupedBackground), for: .navigation)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            presentChats()
                        } label: {
                            Image(systemName: "message")
                                .font(.headline)
                        }
                        .accessibilityLabel("Chats")
                        .accessibilityHint("Opens the main Chats view.")
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showActivityView.toggle()
                        } label: {
                            Image(systemName: "text.page")
                                .font(.headline)
                        }
                        .accessibilityLabel("Activity")
                    }

                    if #available(iOS 26.0, *) {
                        ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showSettingsView.toggle()
                        } label: {
                            Image(systemName: "gear")
                                .font(.headline)
                        }
                        .accessibilityLabel("Settings")
                    }
                }
                }
                .fullScreenCover(isPresented: $isChatPresented) {
                    chatDestination
                }
                }
            }
        .fontDesign(appearance.getAppFont())
        .animation(OrchardMotion.snappy, value: showLaunchScreen())
        .onChange(of: activeTab) { oldValue, newValue in
            if newValue == 1 {
                activeTab = 0
                showScanSheet = true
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
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showActivityView) {
            ActivityView()
                .environmentObject(wallet)
                .environmentObject(appearance)
        }
        .sheet(isPresented: $showSettingsView) {
            SettingsView(showSettingsView: $showSettingsView)
                .environmentObject(wallet)
                .environmentObject(appearance)
                .environmentObject(mediaArchive)
                .environmentObject(mediaPlayer)
                .environment(\.managedObjectContext, viewContext)
        }
        .sheet(isPresented: $showNewChatSheet) {
            NewChatView(isPresented: $showNewChatSheet)
                .environmentObject(wallet)
                .environmentObject(appearance)
                .environment(\.managedObjectContext, viewContext)
        }
        .onAppear {
            appearance.updateNavBarTypography()
            handleDebugLaunchPlayerIfNeeded()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                if experienceModeStore.mode == .advanced {
                    advancedModeAccess.lockForBackground()
                }
                Task { await RealtimeStatusCoordinator.shared.reconcileStaleOnForegroundResume() }
            case .background:
                advancedModeAccess.lockForBackground()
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
        .sheet(item: $tipCoordinator.activeLesson, onDismiss: {
            tipCoordinator.handleLessonSheetDismissed()
        }) { lesson in
            SaltLessonDetentSheet(lesson: lesson)
                .environmentObject(appearance)
                .environmentObject(wallet)
                .tint(appearance.getAppColor())
                .fontDesign(appearance.getAppFont())
        }
        .sheet(isPresented: $tipCoordinator.showAcademyHub) {
            SaltAcademyHubView()
                .environmentObject(appearance)
                .environmentObject(wallet)
                .tint(appearance.getAppColor())
                .fontDesign(appearance.getAppFont())
        }
        .fullScreenCover(isPresented: Binding(
            get: {
                (onboardingCompleted || CommandLine.arguments.contains("-skipOnboarding"))
                    && experienceModeStore.mode == .advanced
                    && securityPrefs.requireAuthForAdvancedModeAccess
                    && !advancedModeAccess.isAuthenticated
            },
            set: { _ in }
        )) {
            AdvancedModeAccessLockView(
                appearance: appearance,
                isAuthenticating: advancedModeAccess.isAuthenticating,
                errorMessage: advancedModeAccess.lastErrorMessage,
                onUnlock: {
                    Task { await advancedModeAccess.ensureAdvancedModeAccess() }
                },
                onUseSimpleMode: {
                    experienceModeStore.setMode(.simple)
                }
            )
            .interactiveDismissDisabled()
            .task {
                _ = await advancedModeAccess.ensureAdvancedModeAccess()
            }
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

private struct AdvancedModeAccessLockView: View {
    let appearance: Appearance
    let isAuthenticating: Bool
    let errorMessage: String?
    let onUnlock: () -> Void
    let onUseSimpleMode: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 48, weight: .medium))
                .foregroundStyle(appearance.getAppColor())

            VStack(spacing: 8) {
                Text("Advanced Mode locked")
                    .font(.title2.weight(.bold))
                Text("Authenticate to access your wallets and connected accounts.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button(action: onUnlock) {
                HStack {
                    if isAuthenticating { ProgressView().tint(.white) }
                    Text(isAuthenticating ? "Authenticating…" : "Unlock Advanced Mode")
                }
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(appearance.getAppColor(), in: Capsule())
            }
            .disabled(isAuthenticating)

            Button("Use Simple Mode", action: onUseSimpleMode)
                .font(.body.weight(.semibold))
                .foregroundStyle(appearance.getAppColor())
                .disabled(isAuthenticating)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }
}

private struct TabBarConfigurator: UIViewRepresentable {
    
    private static let symbolConfig: UIImage.SymbolConfiguration = {
        let font = UIFont.systemFont(ofSize: 20, weight: .regular)
        let descriptor = font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor
        let roundedFont = UIFont(descriptor: descriptor, size: 20)
        return UIImage.SymbolConfiguration(font: roundedFont)
    }()
    
    private static let houseImage = UIImage(systemName: "house", withConfiguration: symbolConfig)
    private static let houseFillImage = UIImage(systemName: "house.fill", withConfiguration: symbolConfig)
    private static let qrCodeImage = UIImage(systemName: "qrcode", withConfiguration: symbolConfig)
    
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            configureTabBar(from: view)
        }
        return view
    }
    
    func updateUIView(_ uiView: UIView, context: Context) {
        configureTabBar(from: uiView)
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
    
    private func configureTabBar(from view: UIView) {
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
            for tab in tbc.tabs {
                switch tab.title {
                case "Home":
                    tab.image = Self.houseImage
                    if #available(iOS 26.1, *) {
                        tab.selectedImage = Self.houseFillImage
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
