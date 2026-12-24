import AppKit
import AppSettings
import Auth
import SwiftUI

struct ShellView<AccountPopover: View>: View {
    /// Pages and the sidebar are rebuilt when it changes, so nothing of the previous identity stays on screen.
    let identity: SessionIdentity
    let avatarURL: URL?
    let sidebar: SidebarModel
    var playlistCovers: [String: URL] = [:]
    let guestFailed: Bool
    let isOffline: Bool
    @Binding var isAccountPresented: Bool
    let onRetrySidebar: () -> Void
    let onNewPlaylist: () -> Void
    let onPlaylistRemoved: (String, Bool) -> Void
    let onRetryGuest: () -> Void
    let onSignIn: () -> Void
    @ViewBuilder let accountPopover: () -> AccountPopover

    @Environment(NavigationModel.self) private var navigation
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(ToastCenter.self) private var toasts
    @Environment(SearchFieldModel.self) private var search
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.undoManager) private var undoManager
    @Environment(\.themeBase) private var themeBase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var width = Metrics.defaultWindowWidth
    @State private var sidebarOverride: Bool?
    /// The window width before the sidebar was shown, while its growth is being undone.
    @State private var heldWidth: CGFloat?
    @State private var playerPageHeight = Metrics.defaultWindowHeight
    /// Follows `isPlayerPagePresented` once the slide is over: switching a whole page on or off mid-slide drops frames.
    @State private var isPlayerPageSettled = false
    private var coversContent: Bool { navigation.isPlayerPagePresented && isPlayerPageSettled }
    private var showsPlayerPage: Bool { navigation.isPlayerPagePresented || isPlayerPageSettled }
    @State private var widthHold: Task<Void, Never>?
    @State private var detailFrame = CGRect(x: 0, y: 0, width: Metrics.defaultWindowWidth, height: 0)
    @State private var isSidebarCollapsedPreference = Preferences().sidebarCollapsed

    private var isSignedIn: Bool { identity.isSignedIn }

    private static var showsAccountPages: Bool {
        #if DEBUG
        UITestFixtures.seedsTrackLists
        #else
        false
        #endif
    }
    private var isNarrow: Bool { WindowLayout.isNarrow(width: width) }
    private var isBarVisible: Bool { nowPlaying.player.song != nil || nowPlaying.isStarting }
    private var isSidebarVisible: Bool {
        WindowLayout.isSidebarVisible(width: width, override: sidebarOverride, collapsedPreference: isSidebarCollapsedPreference)
    }

    private var selectedPlaylistId: String? {
        if case .playlist(let browseId) = navigation.path(for: navigation.selection).last { browseId } else { nil }
    }

    var body: some View {
        Group {
            NavigationSplitView(columnVisibility: columnVisibility) {
                SidebarView(
                    selectedSection: navigation.isShowingSearch ? nil : navigation.selection,
                    selectedPlaylistId: navigation.isShowingSearch ? nil : selectedPlaylistId, isSignedIn: isSignedIn,
                    model: sidebar, playlistCovers: playlistCovers, onSelectSection: navigation.select, onSelectPlaylist: openPlaylist,
                    onNewPlaylist: onNewPlaylist, onPlaylistRemoved: onPlaylistRemoved, onRetry: onRetrySidebar, onSignIn: onSignIn
                )
                .id(identity)
                .focusSection()
                .focusable(!navigation.isPlayerPagePresented)
                .accessibilityHidden(navigation.isPlayerPagePresented)
                .barClearance(.bottom, playerBarClearance)
                .barClearance(.top, Metrics.topBarHeight)
                .ignoresSafeArea(.container, edges: .top)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: Metrics.sidebarWidth, ideal: Metrics.sidebarWidth, max: Metrics.sidebarWidth)
            } detail: {
                content
                    // The column's own width: a page wider than it must not be what gets measured and fed back.
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { detailFrame = $0 }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if isOffline {
                            OfflineBanner()
                        } else if guestFailed {
                            GuestBanner(onRetry: onRetryGuest)
                        }
                    }
                    .barClearance(.bottom, playerBarClearance)
                    .barClearance(.top, Metrics.topBarHeight)
                    .ignoresSafeArea(.container, edges: .top)
                    .overlay(alignment: .top) { topScrim }
                    .focusSection()
            }
            .toolbarBackground(.hidden, for: .windowToolbar)
            .toolbar {
                TopBar(
                    isSignedIn: isSignedIn, avatarURL: avatarURL, canGoBack: navigation.canGoBack || navigation.isPlayerPagePresented,
                    canGoForward: navigation.canGoForward, isSidebarVisible: isSidebarVisible, isNarrow: isNarrow, selection: navigation.selection,
                    isAccountPresented: $isAccountPresented, onToggleSidebar: { setSidebarVisible(!isSidebarVisible) },
                    onBack: navigation.back, onForward: navigation.forward, onSelectSection: navigation.select, onSignIn: onSignIn,
                    accountPopover: accountPopover)
            }
            // Pushed pages are hosted by the split view itself and draw above anything inside the detail column,
            // so the player page sits over the whole split view, inset to the detail column's live leading edge (the sidebar is resizable).
            .overlay {
                // The animation stays inside the overlay: an animated transaction over the split view re-shows the stack's root page.
                // The page is built with the first track and then only slides: building it mid-animation drops frames.
                ZStack {
                    if navigation.isPlayerPagePresented || nowPlaying.player.song != nil {
                        PlayerPage(isPresented: navigation.isPlayerPagePresented, isVisible: showsPlayerPage) { navigation.isPlayerPagePresented = false }
                            .id(identity)
                            .barClearance(.bottom, playerBarClearance)
                            .barClearance(.top, Metrics.topBarHeight)
                            .selectionScope()
                            .padding(.leading, isSidebarVisible ? max(detailFrame.minX, 0) : 0)
                            .disabled(!showsPlayerPage)
                            .modifier(PlayerPageSlide(progress: navigation.isPlayerPagePresented ? 1 : 0, height: playerPageHeight, isVisible: showsPlayerPage))
                            .transition(.move(edge: .bottom))
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { playerPageHeight = $0 }
                .task(id: navigation.isPlayerPagePresented) {
                    try? await Task.sleep(for: .seconds(Motion.pageSettled))
                    if !Task.isCancelled { isPlayerPageSettled = navigation.isPlayerPagePresented }
                }
                .animation(Motion.pageAnimation(reduceMotion: reduceMotion), value: navigation.isPlayerPagePresented)
            }
        }
        // Every column reserves the toolbar strip itself (barClearance), so the container's top safe area is ignored.
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) {
            if !LiquidGlass.isAvailable {
                themeBase.frame(height: Metrics.topBarHeight).ignoresSafeArea(.container, edges: .top)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .windowFrameMonitor { reported in
            guard let newWidth = WindowLayout.widthForThreshold(reported, heldFrom: heldWidth) else { return }
            if WindowLayout.crossesCollapseThreshold(from: width, to: newWidth) { sidebarOverride = nil }
            width = newWidth
        }
        .fullScreenMonitor(
            requests: navigation.fullScreenRequests, isFullScreen: navigation.isFullScreenPlayer,
            onExit: navigation.leaveFullScreenPlayer)
        .overlay(alignment: .bottom) { bottomOverlay }
        .windowBackdrop()
        .noInitialFocus()
        .focusedSceneValue(\.navigation, navigation)
        .onChange(of: undoManager, initial: true) { toasts.attach(undoManager) }
        .onChange(of: identity) { undoManager?.removeAllActions() }
        .onDisappear { toasts.dropUndo(owner: sidebar) }
        .onChange(of: nowPlaying.isLyricsUnavailable, initial: true) {
            if nowPlaying.isLyricsUnavailable, navigation.playerPageTab == .lyrics { navigation.playerPageTab = .upNext }
        }
        .background {
            Button("Search") { navigation.requestSearchFocus() }
                .keyboardShortcut("l")
                .hidden()
        }
        .background(
            WindowEventMonitor(
                onBack: navigation.back, onForward: navigation.forward, onTogglePlay: nowPlaying.togglePlay,
                onMouseDown: search.mouseDown(at:)))
    }

    /// The bar's footprint including the gap under its glass, so the last row ends above it.
    private var playerBarClearance: CGFloat { isBarVisible ? Metrics.playerBarHeight + Metrics.space8 : 0 }

    private var content: some View {
        NavigationStack(path: Binding(
            get: { navigation.path(for: navigation.selection) },
            set: { navigation.setPath($0, for: navigation.selection) })
        ) {
            SectionRoot(section: navigation.selection, isSignedIn: isSignedIn || Self.showsAccountPages)
                .cappedContentWidth(measuredFrom: detailFrame.width)
                .selectionScope()
                .navigationDestination(for: Route.self) {
                    // Pushed pages are hosted outside the stack's modifiers, so they need the bar clearance of their own.
                    RouteScreen(route: $0)
                        .environment(\.pageRoute, $0)
                        .selectionScope()
                        .cappedContentWidth(measuredFrom: detailFrame.width)
                        .barClearance(.bottom, playerBarClearance)
                        .barClearance(.top, Metrics.topBarHeight)
                        .ignoresSafeArea(.container, edges: .top)
                }
        }
        .id(StackIdentity(section: navigation.selection, content: identity))
        .disabled(coversContent)
        .accessibilityHidden(navigation.isPlayerPagePresented)
    }

    /// Keeps the toolbar's glass controls readable over bright content scrolled under them.
    @ViewBuilder private var topScrim: some View {
        if LiquidGlass.isAvailable, !reduceTransparency, !LiquidGlass.isOpaqueForTests {
            LinearGradient(colors: [themeBase, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: Metrics.topBarHeight)
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var bottomOverlay: some View {
        VStack(spacing: Metrics.space8) {
            if let toast = toasts.toast {
                ToastView(toast: toast, onUndo: toasts.undo, onHold: toasts.setHeld)
                    .transition(.opacity)
            }
            if isBarVisible {
                PlayerBar()
                    .id(identity)
                    .focusSection()
            }
        }
        .animation(Motion.animation(Motion.hover, reduceMotion: reduceMotion), value: toasts.message == nil)
    }

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { isSidebarVisible ? .all : .detailOnly },
            set: { setSidebarVisible($0 != .detailOnly) })
    }

    private func setSidebarVisible(_ visible: Bool) {
        if visible, !isSidebarVisible { holdWindowWidth() }
        if isNarrow {
            sidebarOverride = visible
        } else {
            sidebarOverride = nil
            isSidebarCollapsedPreference = !visible
            Preferences().sidebarCollapsed = !visible
        }
    }

    /// The split view ignores the window's maximum size, so its growth is undone inside the resize notification, before it is drawn.
    private func holdWindowWidth() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, !window.styleMask.contains(.fullScreen) else { return }
        let before = window.frame
        heldWidth = before.width
        widthHold?.cancel()
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: nil) { [weak window] _ in
            MainActor.assumeIsolated {
                guard let window, !window.inLiveResize, let frame = WindowLayout.frameUndoingSidebarGrowth(window.frame, from: before) else { return }
                window.setFrame(frame, display: true)
            }
        }
        widthHold = Task {
            // shortcut: the column's animation has no completion to hook, so the guard just expires.
            try? await Task.sleep(for: .seconds(1))
            NotificationCenter.default.removeObserver(observer)
            if !Task.isCancelled { heldWidth = nil }
        }
    }

    private func openPlaylist(_ browseId: String) {
        guard selectedPlaylistId != browseId else {
            navigation.isPlayerPagePresented = false
            return
        }
        if NSApp.currentEvent?.type == .keyDown, selectedPlaylistId != nil {
            navigation.replaceLast(.playlist(browseId: browseId))
        } else {
            navigation.push(.playlist(browseId: browseId))
        }
    }
}

private extension View {
    func cappedContentWidth(measuredFrom columnWidth: CGFloat) -> some View {
        modifier(PageWidth(initial: min(columnWidth, Metrics.contentMaxWidth)))
            .frame(maxWidth: Metrics.contentMaxWidth).frame(maxWidth: .infinity)
    }
}

/// A list below the window builds its rows only as they slide in, so a closed page stands invisible in its place
/// for a moment after it closes and after its queue changes. It must not stay there: a hidden list still catches drags over the page under it.
private struct PlayerPageSlide: ViewModifier, Animatable {
    var progress: CGFloat
    let height: CGFloat
    let isVisible: Bool

    @Environment(NowPlayingModel.self) private var nowPlaying
    @State private var isPreparingRows = true

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private struct VisibleRows: Hashable {
        let count: Int
        let current: Int?
        let isPageVisible: Bool
    }

    private var visibleRows: VisibleRows {
        let queue = nowPlaying.player.queue
        return VisibleRows(
            count: min(queue.count, Int(height / Metrics.rowHeightCompact) + 1), current: queue.firstIndex(where: \.isCurrent),
            isPageVisible: isVisible)
    }

    private var isClosed: Bool { progress <= 0 }

    func body(content: Content) -> some View {
        content
            .offset(y: isClosed && isPreparingRows ? 0 : (1 - progress) * height)
            .allowsHitTesting(!isClosed)
            // Also hides it from VoiceOver; accessibilityHidden, even false, leaves the system bar host without a role.
            .opacity(isClosed ? 0 : 1)
            .task(id: visibleRows) {
                isPreparingRows = true
                try? await Task.sleep(for: .seconds(Motion.page))
                if !Task.isCancelled { isPreparingRows = false }
            }
    }
}

/// Each page measures itself, because a pushed page does not follow environment changes made outside the stack.
/// It starts from the column's width, so the first frame already fits.
private struct PageWidth: ViewModifier {
    @State private var width: CGFloat

    init(initial: CGFloat) {
        _width = State(initialValue: WindowLayout.pageWidthStep(initial))
    }

    func body(content: Content) -> some View {
        content
            .environment(\.pageWidth, width)
            .frame(minWidth: 0, maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { WindowLayout.pageWidthStep($0.size.width) } action: { width = $0 }
    }
}

/// The bars float over the split view because a safe area set outside it does not reach the columns, so every column,
/// pushed page and the player page reserves their space itself. On macOS 26 the reserved space is a bar, which gives
/// the scroll views under it the system scroll edge effect.
private struct BarClearance: ViewModifier {
    let edge: VerticalEdge
    let height: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content
                .safeAreaBar(edge: edge, spacing: 0) {
                    Color.clear.frame(height: height).allowsHitTesting(false).accessibilityHidden(true)
                }
                .scrollEdgeEffectStyle(edge == .top ? .hard : .soft, for: edge == .top ? .top : .bottom)
        } else {
            content.safeAreaPadding(edge == .top ? .top : .bottom, height)
        }
    }
}

private extension View {
    func barClearance(_ edge: VerticalEdge, _ height: CGFloat) -> some View {
        modifier(BarClearance(edge: edge, height: height))
    }
}

private struct StackIdentity: Hashable {
    let section: SidebarSection
    let content: SessionIdentity
}

private struct GuestBanner: View {
    let onRetry: () -> Void

    var body: some View {
        HStack(spacing: Metrics.space12) {
            Text("Couldn't reach YouTube Music")
                .font(.rwBody)
                .foregroundStyle(.textPrimary)
            Button("Retry", action: onRetry)
                .buttonStyle(LinkButtonStyle())
                .font(.rwButton)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Metrics.space8)
        .background(.surfaceFill)
        .accessibilityElement(children: .combine)
    }
}

private struct OfflineBanner: View {
    var body: some View {
        VStack(spacing: Metrics.space4) {
            Text("You're offline")
                .font(.rwBody)
                .foregroundStyle(.textPrimary)
            Text("Pages you've opened stay available. Everything reloads when you're back online.")
                .font(.rwCaption)
                .foregroundStyle(.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Metrics.space8)
        .background(.surfaceFill)
        .accessibilityElement(children: .combine)
        .onAppear { AccessibilityNotification.Announcement(String(localized: "You're offline")).post() }
    }
}

extension FocusedValues {
    @Entry var navigation: NavigationModel?
}

#if DEBUG
#Preview("Signed in, playing") {
    ShellPreview(isSignedIn: true, player: PreviewPlayer())
}

#Preview("Minimum window 960 x 600") {
    ShellPreview(isSignedIn: true, player: PreviewPlayer(), width: Metrics.minWindowWidth, height: Metrics.minWindowHeight)
}

#Preview("Guest, nothing playing") {
    let player = PreviewPlayer()
    player.song = nil
    return ShellPreview(isSignedIn: false, player: player)
}

private struct ShellPreview: View {
    let isSignedIn: Bool
    let player: PreviewPlayer
    var width: CGFloat = 1280
    var height: CGFloat = 800
    @State private var sidebar: SidebarModel

    init(isSignedIn: Bool, player: PreviewPlayer, width: CGFloat = 1280, height: CGFloat = 800) {
        self.isSignedIn = isSignedIn
        self.player = player
        self.width = width
        self.height = height
        _sidebar = State(initialValue: PreviewFixtures.sidebarModel(isSignedIn ? .loaded : .guest))
    }

    var body: some View {
        ShellView(
            identity: isSignedIn ? .personal : .guest, avatarURL: nil,
            sidebar: sidebar, guestFailed: false, isOffline: false,
            isAccountPresented: .constant(false), onRetrySidebar: {}, onNewPlaylist: {}, onPlaylistRemoved: { _, _ in },
            onRetryGuest: {}, onSignIn: {},
            accountPopover: { EmptyView() }
        )
        .environment(NavigationModel())
        .environment(PreviewFixtures.nowPlaying(player, signedIn: isSignedIn))
        .environment(ToastCenter())
        .environment(PreviewFixtures.searchFieldModel(.empty))
        .task { await sidebar.load() }
        .frame(width: width, height: height)
    }
}
#endif
