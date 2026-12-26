import Catalog
import SwiftUI

extension MusicItem {
    var cardTitle: String {
        switch self {
        case .track(let song): song.title
        case .album(let album): album.title
        case .artist(let artist): artist.name
        case .playlist(let playlist): playlist.title
        case .link(let link): link.title
        case .podcast(let podcast): podcast.title
        case .episode(let episode): episode.title
        }
    }

    var thumbnailURL: URL? {
        switch self {
        case .track(let song): song.thumbnailURL
        case .album(let album): album.thumbnailURL
        case .artist(let artist): artist.thumbnailURL
        case .playlist(let playlist): playlist.thumbnailURL
        case .link: nil
        case .podcast(let podcast): podcast.thumbnailURL
        case .episode(let episode): episode.thumbnailURL
        }
    }

    var isExplicit: Bool {
        switch self {
        case .track(let song): song.isExplicit
        case .album(let album): album.isExplicit
        default: false
        }
    }

    var artworkSymbol: String {
        if case .playlist(let playlist) = self, playlist.browseId == Route.likedMusicBrowseId { "heart.fill" } else { "music.note" }
    }

    var isVideoCard: Bool {
        switch self {
        case .track(let song): song.isVideo
        case .episode: true
        default: false
        }
    }

    var isArtist: Bool {
        if case .artist = self { true } else { false }
    }
}

struct MusicCard: View {
    let item: MusicItem
    var width: CGFloat?

    private enum Field: Hashable { case main, play, menu }

    @Environment(NavigationModel.self) private var navigation
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(SidebarModel.self) private var sidebar: SidebarModel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false
    @State private var popover: ItemPopover?
    @FocusState private var focus: Field?

    private var cardWidth: CGFloat { width ?? Metrics.cardSize }
    private var showsControls: Bool { isHovering || focus != nil }

    var body: some View {
        VStack(alignment: item.isArtist ? .center : .leading, spacing: Metrics.space8) {
            artwork
            texts
        }
        .frame(width: cardWidth)
        .onHover { hovering in
            isHovering = hovering
            if hovering { resolveOwnership() }
        }
        .animation(Motion.animation(Motion.hover, reduceMotion: reduceMotion), value: showsControls)
    }

    /// The menu builds synchronously, so a saved playlist's owner is looked up before the menu opens.
    private func resolveOwnership() {
        guard case .playlist(let playlist) = item, let sidebar, sidebar.lists(playlist.browseId) else { return }
        Task { await sidebar.resolveOwnership(playlist.browseId) }
    }

    private var artwork: some View {
        ZStack {
            Button { activate(item, navigation: navigation, nowPlaying: nowPlaying) } label: {
                ArtworkImage(
                    url: item.thumbnailURL, width: cardWidth, height: cardWidth, isCircle: item.isArtist, placeholderSymbol: item.artworkSymbol,
                    // The decode size caps the longer side, so a 16:9 cover needs more to fill the square sharply.
                    decodeSide: item.isVideoCard ? cardWidth * 16 / 9 : nil)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IconButtonStyle())
            .modifier(LinkPointer())
            .focused($focus, equals: .main)
            .onReturn { activate(item, navigation: navigation, nowPlaying: nowPlaying) }
            .accessibilityLabel(accessibilityLabel)

            if item.canPlay {
                Button { nowPlaying.play(item) } label: {
                    Image(systemName: "play.fill")
                        .font(.rwIcon(Metrics.iconBar))
                        .foregroundStyle(.textOnInverse)
                        .frame(width: Metrics.cardPlayButton, height: Metrics.cardPlayButton)
                        .background(.surfaceInverse, in: Circle())
                }
                .buttonStyle(IconButtonStyle())
                .modifier(ArrowPointer())
                .focused($focus, equals: .play)
                .opacity(showsControls ? 1 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(Metrics.space8)
                .help("Play")
                .accessibilityLabel("Play")
            }

            Menu { ItemMenu(item: item, popover: $popover) } label: {
                Image(systemName: "ellipsis")
                    .font(.rwIcon(Metrics.iconRow))
                    .foregroundStyle(.textPrimary)
                    .frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
                    .background(.scrim, in: Circle())
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(IconButtonStyle())
            .modifier(ArrowPointer())
            .focused($focus, equals: .menu)
            .opacity(showsControls ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(Metrics.space8)
            .help("More actions")
            .accessibilityLabel("More actions")

            if nowPlaying.isPlaying(item) {
                NowPlayingGlyph()
                    .font(.rwIcon(Metrics.iconRow))
                    .padding(Metrics.space8)
                    .background(.scrim, in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(Metrics.space8)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: cardWidth, height: cardWidth)
        .draggable(dragPayload)
        .contextMenu { ItemMenu(item: item, popover: $popover) }
        .itemPopover($popover)
    }

    private var texts: some View {
        Button { activate(item, navigation: navigation, nowPlaying: nowPlaying) } label: { textBlock }
            .buttonStyle(IconButtonStyle(hover: .none))
            // The artwork button already carries the card's focus and label.
            .focusable(false)
            .accessibilityHidden(true)
            .modifier(LinkPointer())
            .itemLinkSlots()
    }

    private var textBlock: some View {
        VStack(alignment: item.isArtist ? .center : .leading, spacing: 2) {
            HStack(spacing: Metrics.space4) {
                Text(item.cardTitle)
                    .font(.rwTitle)
                    .foregroundStyle(.textPrimary)
                    .lineLimit(1)
                    .help(item.cardTitle)
                if item.isExplicit { ExplicitBadge() }
            }
            if let refs = item.subtitleRefs {
                ItemLinkSlot(refs: refs, separator: MusicItem.subtitleSeparator, font: .rwCaption, color: .textSecondary)
            } else if let subtitle = item.cardSubtitle {
                Text(subtitle.replacingOccurrences(of: " • ", with: "\u{00A0}•\u{00A0}"))
                    .font(.rwCaption)
                    .foregroundStyle(.textSecondary)
                    .lineLimit(2)
            }
        }
        .multilineTextAlignment(item.isArtist ? .center : .leading)
        .contentShape(Rectangle())
    }

    private var dragPayload: TrackDrag {
        switch item {
        case .track(let song): TrackDrag(videoIds: [song.videoId.rawValue])
        case .album(let album): TrackDrag(playlistId: album.playTarget?.playlistId?.rawValue)
        case .playlist(let playlist): TrackDrag(playlistId: playlist.playTarget?.playlistId?.rawValue ?? playlist.browseId.removingVLPrefix)
        case .artist, .link, .podcast, .episode: TrackDrag()
        }
    }

    private var accessibilityLabel: String {
        [item.cardTitle, item.cardSubtitle, nowPlaying.isPlaying(item) ? String(localized: "Now playing") : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

struct ExplicitBadge: View {
    var body: some View {
        Text(verbatim: "E")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.textOnInverse)
            .frame(width: Metrics.explicitBadge, height: Metrics.explicitBadge)
            .background(.textTertiary, in: RoundedRectangle(cornerRadius: 2))
            .accessibilityLabel("Explicit")
    }
}

#if DEBUG
#Preview("Cards") {
    HStack(alignment: .top, spacing: Metrics.space16) {
        ForEach(Array(PreviewFixtures.cardItems.enumerated()), id: \.offset) { _, item in MusicCard(item: item) }
    }
    .padding()
    .environment(NavigationModel())
    .environment(PreviewFixtures.nowPlaying())
    .environment(ToastCenter())
    .background(.themeBase)
}
#endif

extension String {
    fileprivate var removingVLPrefix: String { hasPrefix("VL") ? String(dropFirst(2)) : self }
}
