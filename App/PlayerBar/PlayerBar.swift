import Catalog
import Playback
import SharedKernel
import SwiftUI

extension EnvironmentValues {
    /// The `showDislikeButton` setting.
    @Entry var showsDislikeButton = true
    /// The `resumeAfterCall` setting.
    @Entry var resumesAfterCall = true
}

struct PlayerBar: View {
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(NavigationModel.self) private var navigation
    @Environment(\.requestSignIn) private var requestSignIn
    @Environment(\.showsDislikeButton) private var showsDislikeButton
    @Environment(\.resumesAfterCall) private var resumesAfterCall
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popover: ItemPopover?
    @State private var showsVolumeSlider = false

    private nonisolated static let volumeSliderMinBarWidth: CGFloat = 1100
    private nonisolated static let compactBarWidth: CGFloat = 900
    /// Time, repeat and shuffle leave the bar; repeat and shuffle move into ⋯.
    @State private var isCompact = false

    private var player: any PlayerPort { nowPlaying.player }
    private var pending: MusicItem? { nowPlaying.pendingItem }
    private var canCancelHeldStart: Bool { nowPlaying.isStartHeld && resumesAfterCall }

    var body: some View {
        HStack(spacing: Metrics.space16) {
            transport
            Spacer(minLength: 0)
            nowPlayingInfo
                .frame(maxWidth: Metrics.playerBarCenterMaxWidth, alignment: .leading)
            Spacer(minLength: 0)
            options
        }
        .padding(.horizontal, Metrics.space16)
        .frame(height: Metrics.playerBarHeight)
        .contentShape(Rectangle())
        .onTapGesture { navigation.isPlayerPagePresented.toggle() }
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.volumeSliderMinBarWidth } action: { showsVolumeSlider = $0 }
        .onGeometryChange(for: Bool.self) { $0.size.width < Self.compactBarWidth } action: { isCompact = $0 }
        .glassSurface(in: barShape)
        .modifier(PreGlassScrim(cornerRadius: cornerRadius))
        .overlay(alignment: .top) { ProgressLine().padding(.horizontal, cornerRadius) }
        .padding([.horizontal, .bottom], LiquidGlass.isAvailable ? Metrics.space8 : 0)
        .dropDestination(for: TrackDrag.self) { drags, _ in
            nowPlaying.enqueue(drags, playNext: true)
        }
    }

    private var cornerRadius: CGFloat { LiquidGlass.isAvailable ? Metrics.radiusBar : 0 }

    private var barShape: AnyShape {
        if #available(macOS 26, *) {
            AnyShape(ConcentricRectangle(corners: .concentric(minimum: .fixed(Metrics.radiusBar))))
        } else {
            AnyShape(RoundedRectangle(cornerRadius: cornerRadius))
        }
    }

    private var transport: some View {
        HStack(spacing: Metrics.space4) {
            BarIconButton(symbol: "backward.fill", size: Metrics.iconTransport - 8, label: "Previous", action: nowPlaying.previous)
            Button(action: nowPlaying.togglePlay) {
                Group {
                    if nowPlaying.showsSpinner {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(nowPlaying.showsPlay ? "Play" : "Pause", systemImage: nowPlaying.showsPlay ? "play.fill" : "pause.fill")
                            .labelStyle(.iconOnly)
                            .font(.rwIcon(Metrics.iconPlay - 12))
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    }
                }
                .foregroundStyle(.textPrimary)
                .frame(width: Metrics.iconPlay, height: Metrics.iconPlay)
                .contentShape(Rectangle())
            }
            .buttonStyle(IconButtonStyle(hover: .circle))
            .help(nowPlaying.isStarting && !nowPlaying.isStartHeld ? "Loading" : nowPlaying.showsPlay ? "Play" : "Pause")
            .accessibilityLabel(nowPlaying.isStarting && !nowPlaying.isStartHeld ? "Loading" : nowPlaying.showsPlay ? "Play" : "Pause")
            BarIconButton(symbol: "forward.fill", size: Metrics.iconTransport - 8, label: "Next", action: nowPlaying.next)
                .disabled(player.isAd)
            if !isCompact {
                TimeLabel()
                    .padding(.leading, Metrics.space8)
                playbackModes
                    .padding(.leading, Metrics.space8)
            }
        }
    }

    private var playbackModes: some View {
        HStack(spacing: Metrics.space12) {
            BarIconButton(
                symbol: player.repeatMode == .one ? "repeat.1" : "repeat", size: Metrics.iconBar, label: "Repeat",
                isOn: player.repeatMode != .off, activeTint: .accentProgress, action: nowPlaying.cycleRepeat)
                .accessibilityValue(repeatValue)
            BarIconButton(
                symbol: "shuffle", size: Metrics.iconBar, label: "Shuffle", isOn: player.isShuffled,
                activeTint: .accentProgress, action: nowPlaying.toggleShuffle)
        }
    }

    private var nowPlayingInfo: some View {
        HStack(spacing: Metrics.space12) {
            Button { navigation.isPlayerPagePresented.toggle() } label: {
                ArtworkImage(
                    url: pending.map(\.thumbnailURL) ?? player.song?.artworkURL, width: isVideo ? Metrics.videoArtworkWidth : Metrics.artworkSize,
                    height: Metrics.artworkSize, cornerRadius: Metrics.radiusThumb, decodeSide: Metrics.playerArtworkMax)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconButtonStyle())
            .modifier(LinkPointer())
            .help("Open player page")
            .accessibilityLabel("Open player page")
            VStack(alignment: .leading, spacing: 0) {
                Button { navigation.isPlayerPagePresented.toggle() } label: {
                    if let pending {
                        Text(verbatim: pending.cardTitle)
                            .font(.rwTitle)
                            .foregroundStyle(.textPrimary)
                            .lineLimit(1)
                    } else if player.isAd {
                        Text("Ad").font(.rwTitle).foregroundStyle(.textPrimary)
                    } else {
                        Text(verbatim: player.song?.title ?? "")
                            .font(.rwTitle)
                            .foregroundStyle(.textPrimary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(IconButtonStyle(hover: .none))
                .modifier(LinkPointer())
                .help("Open player page")
                subtitle
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            ratings
        }
    }

    private var isVideo: Bool {
        if let pending { return pending.isVideoCard }
        return nowPlaying.details?.videoId == player.song?.videoId && nowPlaying.details?.isVideo == true
    }

    @ViewBuilder private var subtitle: some View {
        if let pending {
            Text(verbatim: pending.cardSubtitle ?? "").font(.rwBody).foregroundStyle(.textSecondary).lineLimit(1)
        } else if !player.isAd, let song = player.song {
            SubtitleLinks(song: song, details: currentDetails)
        }
    }

    private var currentDetails: TrackDetails? { nowPlaying.currentDetails }

    private var currentItem: MusicItem? {
        guard let song = player.song else { return nil }
        return .track(Track(
            videoId: song.videoId, playlistId: song.playlistId, title: song.title, artists: currentDetails?.artists ?? [],
            album: currentDetails?.album, isVideo: currentDetails?.isVideo ?? false))
    }

    private var ratings: some View {
        // Like, Dislike and the menu act on the previous track while the bar shows the one that is starting.
        HStack(spacing: 0) {
            if pending == nil, currentDetails?.hasAudioVersion == true {
                BarIconButton(
                    symbol: "music.note", size: Metrics.iconBar, label: "Play audio version", action: nowPlaying.playAudioVersion)
                    .disabled(!nowPlaying.canEditQueue)
            }
            BarIconButton(
                symbol: "hand.thumbsup", size: Metrics.iconBar,
                label: "Like", isOn: nowPlaying.likeRating == .like, action: nowPlaying.toggleLike)
                .guestPrompt(isPresented: promptBinding(.like), reason: "Sign in to like songs", onSignIn: requestSignIn.perform)
                .disabled(pending != nil)
            if showsDislikeButton {
                BarIconButton(
                    symbol: "hand.thumbsdown", size: Metrics.iconBar,
                    label: "Dislike", isOn: nowPlaying.likeRating == .dislike, action: nowPlaying.toggleDislike)
                    .guestPrompt(isPresented: promptBinding(.dislike), reason: "Sign in to dislike songs", onSignIn: requestSignIn.perform)
                    .disabled(pending != nil)
            }
            moreMenu
                .disabled(pending != nil && !canCancelHeldStart)
        }
    }

    private func promptBinding(_ prompt: NowPlayingModel.LikePrompt) -> Binding<Bool> {
        Binding(
            get: { nowPlaying.likePrompt == prompt },
            set: { if !$0, nowPlaying.likePrompt == prompt { nowPlaying.likePrompt = nil } })
    }

    private var moreMenu: some View {
        Menu {
            if pending == nil {
                if let item = currentItem {
                    ItemMenu(item: item, place: .playerBar, popover: $popover)
                }
                Button("Open player page") { navigation.isPlayerPagePresented = true }
                if isCompact {
                    Divider()
                    Button(action: nowPlaying.cycleRepeat) {
                        Text("Repeat")
                        repeatValue
                    }
                    Toggle("Shuffle", isOn: Binding(get: { player.isShuffled }, set: { _ in nowPlaying.toggleShuffle() }))
                }
            }
            if canCancelHeldStart {
                if pending == nil { Divider() }
                Button("Don't Play After the Call") { nowPlaying.perform(.pause) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.rwIcon(Metrics.iconBar))
                .foregroundStyle(.textPrimary)
                .frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(IconButtonStyle(hover: .circle))
        .fixedSize()
        .itemPopover($popover)
        .help("More actions")
        .accessibilityLabel("More actions")
    }

    private var options: some View {
        HStack(spacing: Metrics.space12) {
            VolumeControl(alwaysShowsSlider: showsVolumeSlider)
            BarIconButton(
                symbol: "list.bullet", size: Metrics.iconBar, label: "Up next", isOn: isShowing(.upNext),
                activeTint: .accentProgress) { navigation.togglePlayerPage(.upNext) }
            BarIconButton(
                symbol: "music.mic", size: Metrics.iconBar, label: "Lyrics", isOn: isShowing(.lyrics),
                activeTint: .accentProgress) { navigation.togglePlayerPage(.lyrics) }
                .disabled(nowPlaying.isLyricsUnavailable)
            BarIconButton(
                symbol: navigation.isPlayerPagePresented ? "chevron.down" : "chevron.up", size: Metrics.iconBar,
                label: navigation.isPlayerPagePresented ? "Close player page" : "Open player page",
                action: { navigation.isPlayerPagePresented.toggle() })
        }
    }

    private func isShowing(_ tab: PlayerPageTab) -> Bool {
        navigation.isPlayerPagePresented && navigation.playerPageTab == tab
    }

    private var repeatValue: Text {
        switch player.repeatMode {
        case .off: Text("Off")
        case .all: Text("All")
        case .one: Text("One")
        }
    }
}

private struct SubtitleLinks: View {
    let song: SongInfo
    let details: TrackDetails?

    var body: some View {
        HStack(spacing: 0) {
            if let details {
                if !details.artists.isEmpty {
                    ItemLinks(refs: details.artists)
                } else if !song.artist.isEmpty {
                    Text(verbatim: song.artist)
                }
                if let album = details.album {
                    if !details.artists.isEmpty || !song.artist.isEmpty { Text(verbatim: MusicItem.subtitleSeparator) }
                    ItemLinks(refs: [album])
                }
            } else {
                Text(verbatim: [song.artist, song.album].compactMap { $0 }.joined(separator: MusicItem.subtitleSeparator))
            }
        }
        .font(.rwBody)
        .foregroundStyle(.textSecondary)
        .lineLimit(1)
    }
}

private struct PreGlassScrim: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.themeBase) private var themeBase

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content
        } else {
            content.background(themeBase.opacity(0.7), in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }
}

#if DEBUG
#Preview("Playing") {
    PlayerBarPreview(player: PreviewPlayer())
}

#Preview("Paused, liked, repeat one") {
    let player = PreviewPlayer()
    player.isPaused = true
    player.like = .like
    player.repeatMode = .one
    player.isShuffled = true
    return PlayerBarPreview(player: player)
}

#Preview("Repeat all") {
    let player = PreviewPlayer()
    player.repeatMode = .all
    return PlayerBarPreview(player: player)
}

#Preview("Buffering") {
    let player = PreviewPlayer()
    player.isBuffering = true
    return PlayerBarPreview(player: player)
}

#Preview("Ad") {
    let player = PreviewPlayer()
    player.isAd = true
    return PlayerBarPreview(player: player)
}

#Preview("Minimum window width") {
    PlayerBarPreview(player: PreviewPlayer(), width: Metrics.minWindowWidth)
}

#Preview("Video") {
    let player = PreviewPlayer()
    let model = PreviewFixtures.nowPlaying(player)
    model.details = TrackDetails(
        videoId: PreviewFixtures.song.videoId, artists: [], album: nil, isVideo: true, hasAudioVersion: true,
        lyricsBrowseId: nil, relatedBrowseId: nil)
    return PlayerBar()
        .environment(model)
        .environment(NavigationModel())
        .frame(width: 1100)
}

#Preview("Guest") {
    PlayerBarPreview(player: PreviewPlayer(), signedIn: false)
}

private struct PlayerBarPreview: View {
    let player: PreviewPlayer
    var signedIn = true
    var width: CGFloat = 1100

    var body: some View {
        let model = PreviewFixtures.nowPlaying(player, signedIn: signedIn)
        model.details = PreviewFixtures.details()
        return PlayerBar()
            .environment(model)
            .environment(NavigationModel())
            .frame(width: width)
    }
}
#endif
