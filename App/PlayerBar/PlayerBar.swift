import Catalog
import Playback
import SharedKernel
import SwiftUI

extension EnvironmentValues {
    /// The `showDislikeButton` setting.
    @Entry var showsDislikeButton = true
}

struct PlayerBar: View {
    @Binding var isPlayerPagePresented: Bool
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(NavigationModel.self) private var navigation
    @Environment(\.requestSignIn) private var requestSignIn
    @Environment(\.showsDislikeButton) private var showsDislikeButton
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popover: ItemPopover?
    @State private var showsVolumeSlider = false

    private nonisolated static let volumeSliderMinBarWidth: CGFloat = 1100

    private var player: any PlayerPort { nowPlaying.player }
    private var pending: MusicItem? { nowPlaying.pendingItem }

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
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.volumeSliderMinBarWidth } action: { showsVolumeSlider = $0 }
        .glassSurface(in: barShape)
        .modifier(PreGlassScrim(cornerRadius: cornerRadius))
        .overlay(alignment: .top) { ProgressLine().padding(.horizontal, cornerRadius) }
        .padding([.horizontal, .bottom], LiquidGlass.isAvailable ? Metrics.space8 : 0)
        .dropDestination(for: TrackDrag.self) { drags, _ in
            for drag in drags { nowPlaying.enqueue(drag, playNext: true) }
            return !drags.isEmpty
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
                    if player.isBuffering || pending != nil {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(player.isPaused ? "Play" : "Pause", systemImage: player.isPaused ? "play.fill" : "pause.fill")
                            .labelStyle(.iconOnly)
                            .font(.rwIcon(Metrics.iconPlay - 12))
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    }
                }
                .foregroundStyle(.textPrimary)
                .frame(width: Metrics.iconPlay, height: Metrics.iconPlay)
                .contentShape(Rectangle())
            }
            .buttonStyle(IconButtonStyle())
            .help(pending != nil ? "Loading" : player.isPaused ? "Play" : "Pause")
            .accessibilityLabel(pending != nil ? "Loading" : player.isPaused ? "Play" : "Pause")
            BarIconButton(symbol: "forward.fill", size: Metrics.iconTransport - 8, label: "Next", action: nowPlaying.next)
                .disabled(player.isAd)
            TimeLabel()
                .padding(.leading, Metrics.space8)
            playbackModes
                .padding(.leading, Metrics.space8)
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
            Button { isPlayerPagePresented.toggle() } label: {
                ArtworkImage(
                    url: pending.map(\.thumbnailURL) ?? player.song?.artworkURL, width: isVideo ? Metrics.videoArtworkWidth : Metrics.artworkSize,
                    height: Metrics.artworkSize, cornerRadius: Metrics.radiusThumb, decodeSide: Metrics.playerArtworkMax)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open player page")
            .accessibilityLabel("Open player page")
            VStack(alignment: .leading, spacing: 0) {
                Button { isPlayerPagePresented.toggle() } label: {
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
                .buttonStyle(.plain)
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
            SubtitleLinks(song: song, details: currentDetails) { navigation.push($0) }
        }
    }

    private var currentDetails: TrackDetails? {
        nowPlaying.details.flatMap { $0.videoId == player.song?.videoId ? $0 : nil }
    }

    private var currentItem: MusicItem? {
        guard let song = player.song else { return nil }
        return .track(Track(
            videoId: song.videoId, playlistId: song.playlistId, title: song.title, artists: currentDetails?.artists ?? [],
            album: currentDetails?.album, isVideo: currentDetails?.isVideo ?? false))
    }

    private var ratings: some View {
        HStack(spacing: 0) {
            BarIconButton(
                symbol: "hand.thumbsup", size: Metrics.iconBar,
                label: "Like", isOn: player.like == .like, action: nowPlaying.toggleLike)
                .guestPrompt(isPresented: promptBinding(.like), reason: "Sign in to like songs", onSignIn: requestSignIn.perform)
            if showsDislikeButton {
                BarIconButton(
                    symbol: "hand.thumbsdown", size: Metrics.iconBar,
                    label: "Dislike", isOn: player.like == .dislike, action: nowPlaying.toggleDislike)
                    .guestPrompt(isPresented: promptBinding(.dislike), reason: "Sign in to dislike songs", onSignIn: requestSignIn.perform)
            }
            moreMenu
        }
    }

    private func promptBinding(_ prompt: NowPlayingModel.LikePrompt) -> Binding<Bool> {
        Binding(
            get: { nowPlaying.likePrompt == prompt },
            set: { if !$0, nowPlaying.likePrompt == prompt { nowPlaying.likePrompt = nil } })
    }

    private var moreMenu: some View {
        Menu {
            if let item = currentItem {
                ItemMenu(item: item, place: .playerBar, popover: $popover)
            }
            Button("Open player page") { isPlayerPagePresented = true }
        } label: {
            Image(systemName: "ellipsis")
                .font(.rwIcon(Metrics.iconBar))
                .foregroundStyle(.textPrimary)
                .frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(IconButtonStyle())
        .fixedSize()
        .itemPopover($popover)
        .help("More")
        .accessibilityLabel("More")
    }

    private var options: some View {
        HStack(spacing: Metrics.space12) {
            VolumeControl(alwaysShowsSlider: showsVolumeSlider)
            BarIconButton(
                symbol: isPlayerPagePresented ? "chevron.down" : "chevron.up", size: Metrics.iconBar,
                label: isPlayerPagePresented ? "Close player page" : "Open player page",
                action: { isPlayerPagePresented.toggle() })
        }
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
    let onOpen: (Route) -> Void

    var body: some View {
        HStack(spacing: 0) {
            if let details {
                ForEach(Array(details.artists.enumerated()), id: \.offset) { index, artist in
                    if index > 0 { separator(", ") }
                    link(artist) { .artist(channelId: $0) }
                }
                if details.artists.isEmpty, !song.artist.isEmpty {
                    Text(verbatim: song.artist).font(.rwBody).foregroundStyle(.textSecondary)
                }
                if let album = details.album {
                    if !details.artists.isEmpty || !song.artist.isEmpty { separator(" • ") }
                    link(album) { .album(browseId: $0) }
                }
            } else {
                Text(verbatim: [song.artist, song.album].compactMap { $0 }.joined(separator: " • "))
                    .font(.rwBody)
                    .foregroundStyle(.textSecondary)
            }
        }
        .lineLimit(1)

    }

    private func separator(_ text: String) -> some View {
        Text(verbatim: text).font(.rwBody).foregroundStyle(.textSecondary)
    }

    @ViewBuilder private func link(_ ref: ItemRef, route: @escaping (String) -> Route) -> some View {
        if let id = ref.browseId {
            LinkText(name: ref.name) { onOpen(route(id)) }
        } else {
            Text(verbatim: ref.name).font(.rwBody).foregroundStyle(.textSecondary)
        }
    }
}

private struct LinkText: View {
    let name: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(verbatim: name)
                .font(.rwBody)
                .foregroundStyle(.textSecondary)
                .underline(isHovering)
        }
        .buttonStyle(.plain)
        .modifier(LinkPointer())
        .onHover { isHovering = $0 }
    }
}

struct LinkPointer: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.pointerStyle(.link) } else { content }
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
        videoId: PreviewFixtures.song.videoId, artists: [], album: nil, isVideo: true,
        lyricsBrowseId: nil, relatedBrowseId: nil)
    return PlayerBar(isPlayerPagePresented: .constant(false))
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
        return PlayerBar(isPlayerPagePresented: .constant(false))
            .environment(model)
            .environment(NavigationModel())
            .frame(width: width)
    }
}
#endif
