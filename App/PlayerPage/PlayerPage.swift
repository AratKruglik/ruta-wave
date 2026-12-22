import SwiftUI

struct PlayerPage: View {
    /// The page stays built while closed, so opening it only has to move it.
    let isPresented: Bool
    /// Also true while the page slides away. Lyrics and Related load per track, so a closed page has neither.
    let isVisible: Bool
    let onClose: () -> Void

    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(NavigationModel.self) private var navigation
    @Environment(\.themeBase) private var themeBase
    /// Lives here so Esc can clear it before it closes the page.
    @State private var upNextSelection = TrackSelection()
    @State private var showsArtwork = true
    @State private var isHoveringArtwork = false

    private nonisolated static let artworkMinPageWidth: CGFloat = 640

    private var currentDetails: TrackDetails? { nowPlaying.currentDetails }

    private func isDisabled(_ tab: PlayerPageTab) -> Bool {
        switch tab {
        case .lyrics: nowPlaying.isLyricsUnavailable
        case .upNext, .related: false
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(alignment: .top, spacing: Metrics.space32) {
                if showsArtwork { artwork }
                VStack(alignment: .leading, spacing: Metrics.space16) {
                    tabs
                    tabContent
                }
                .frame(minWidth: Metrics.playerPanelMinWidth, maxWidth: showsArtwork ? Metrics.playerPanelMaxWidth : .infinity)
                .frame(maxHeight: .infinity)
                .layoutPriority(1)
            }
            .padding(.horizontal, Metrics.space32)
            .padding(.top, Metrics.space48)
            .padding(.bottom, Metrics.space16)
            Button(action: onClose) {
                Image(systemName: "chevron.down")
                    .font(.rwIcon(Metrics.iconBar))
                    .foregroundStyle(.textPrimary)
                    .frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconButtonStyle(hover: .circle))
            .cancelShortcut(if: upNextSelection.isEmpty && !navigation.isFullScreenPlayer)
            .help("Close player page")
            .accessibilityLabel("Close player page")
            .padding(Metrics.space12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            Button("Exit Full Screen Player", action: navigation.leaveFullScreenPlayer)
                .cancelShortcut(if: upNextSelection.isEmpty && navigation.isFullScreenPlayer && !navigation.isEditingText)
                .hidden()
        }
        .background(themeBase)
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.artworkMinPageWidth } action: { showsArtwork = $0 }
        .onReconnect {
            if nowPlaying.detailsFailed, let song = nowPlaying.player.song { Task { await nowPlaying.loadDetails(for: song) } }
        }
        .onChange(of: navigation.playerPageTab) { upNextSelection.clear() }
        .onChange(of: isPresented) { upNextSelection.clear() }
    }

    private var tabContent: some View {
        let isUpNext = navigation.playerPageTab == .upNext
        return ZStack(alignment: .topLeading) {
            UpNextView(isPageVisible: isVisible, isSelectedTab: isUpNext, onClose: onClose, selection: $upNextSelection)
                .opacity(isUpNext ? 1 : 0)
                .disabled(!isUpNext)
            if isVisible { detailsTab }
        }
    }

    @ViewBuilder
    private var detailsTab: some View {
        switch navigation.playerPageTab {
        case .upNext:
            EmptyView()
        case .lyrics:
            detailsGated(\.lyricsBrowseId, unavailable: "Lyrics aren't available") { LyricsView(browseId: $0) }
        case .related:
            detailsGated(\.relatedBrowseId, unavailable: "Nothing related for this track", isRelated: true) { RelatedView(browseId: $0) }
        }
    }

    @ViewBuilder
    private func detailsGated<Content: View>(
        _ browseId: KeyPath<TrackDetails, String?>, unavailable: LocalizedStringKey, isRelated: Bool = false,
        @ViewBuilder content: (String) -> Content
    ) -> some View {
        if let details = currentDetails {
            if let id = details[keyPath: browseId] { content(id) } else { PanelMessage(text: unavailable) }
        } else if nowPlaying.detailsFailed {
            let retry = { if let song = nowPlaying.player.song { Task { await nowPlaying.loadDetails(for: song) } } }
            LoadErrorView(title: isRelated ? "Couldn't load Related" : "Couldn't load lyrics", onRetry: retry)
        } else {
            if isRelated { RelatedView.placeholder } else { LyricsView.placeholder }
        }
    }

    private var artwork: some View {
        GeometryReader { proxy in
            let isVideo = currentDetails?.isVideo == true
            let side = max(min(proxy.size.width, proxy.size.height, Metrics.playerArtworkMax), 0)
            Button(action: nowPlaying.togglePlay) {
                ArtworkImage(
                    url: nowPlaying.player.song?.artworkURL, width: side, height: isVideo ? side * 9 / 16 : side,
                    cornerRadius: Metrics.radiusCover, decodeSide: Metrics.playerArtworkMax)
                    .overlay {
                        if isHoveringArtwork {
                            ZStack {
                                RoundedRectangle(cornerRadius: Metrics.radiusCover).fill(.scrim)
                                Image(systemName: nowPlaying.player.isPaused ? "play.fill" : "pause.fill")
                                    .font(.rwIcon(Metrics.iconPlay))
                                    .foregroundStyle(.white)
                            }
                            .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconButtonStyle(hover: .none))
            .modifier(LinkPointer())
            .onHover { isHoveringArtwork = $0 }
            .help(nowPlaying.player.isPaused ? "Play" : "Pause")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel(nowPlaying.player.isPaused ? "Play" : "Pause")
        }
    }

    private var tabs: some View {
        let binding = Binding(get: { navigation.playerPageTab }, set: { if !isDisabled($0) { navigation.playerPageTab = $0 } })
        return Picker("Player page tabs", selection: binding) {
            ForEach(PlayerPageTab.allCases, id: \.self) { tab in
                Text(tab.title).tag(tab).disabled(isDisabled(tab))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

extension PlayerPageTab {
    var title: LocalizedStringKey {
        switch self {
        case .upNext: "Up next"
        case .lyrics: "Lyrics"
        case .related: "Related"
        }
    }
}

#if DEBUG
#Preview("Player page") {
    PlayerPage(isPresented: true, isVisible: true, onClose: {})
        .frame(width: 1100, height: 700)
        .environment(NavigationModel())
        .environment(PreviewFixtures.nowPlaying())
        .environment(PreviewFixtures.trackTabs())
        .environment(ToastCenter())
        .background(.themeBase)
}

#Preview("Player page, minimum window") {
    PlayerPage(isPresented: true, isVisible: true, onClose: {})
        .frame(width: Metrics.minWindowWidth - Metrics.sidebarWidth, height: Metrics.minWindowHeight)
        .environment(NavigationModel())
        .environment(PreviewFixtures.nowPlaying())
        .environment(PreviewFixtures.trackTabs())
        .environment(ToastCenter())
        .background(.themeBase)
}
#endif
