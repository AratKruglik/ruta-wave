import AppKit
import Catalog
import Library
import Playback
import SwiftUI

/// A row's part in a multi-selection. A click selects, a double click plays.
struct RowSelection {
    let isSelected: Bool
    /// The row's key in the list's selection; published while the row has focus so the list knows the keyboard is in it.
    var key: String?
    let onSelect: (RowClick) -> Void
    var onClick: () -> Void = {}
    /// What a drag of this (selected) row carries: the whole selection.
    var selectedSongs: () -> [Track] = { [] }
}

struct TrackRow: View {
    enum Density { case compact, detailed, numbered }

    let song: Track
    let density: Density
    var knownRating: Rating?
    var selection: RowSelection?
    /// Replaces the chart rank in the leading column (an album's track number).
    var number: Int?
    var onPlay: (() -> Void)?
    /// False while the queue is locked: the row can still be selected.
    var canPlay = true
    /// Queue rows decide for themselves: the same video can appear twice.
    var isCurrentRow: Bool?
    /// Off for an album whose tracks have no covers, so the title does not sit behind a dead gap.
    var showsArtwork = true
    var hiddenArtistId: String?
    var place: ItemPlace = .plain
    /// Set on own-playlist rows so a drop on another row of the same playlist reorders.
    var sourcePlaylistId: String?
    /// Handles the actions only the list can do: removals, and a queue row's Play next.
    var onAction: ((ItemAction) -> Void)?

    private enum Field: Hashable { case main, like, dislike, menu, select }

    @Environment(NavigationModel.self) private var navigation
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.themeBase) private var themeBase
    @State private var isHovering = false
    @State private var popover: ItemPopover?
    @FocusState private var focus: Field?

    private var item: MusicItem { .track(song) }
    private var isCurrent: Bool { isCurrentRow ?? nowPlaying.isPlaying(item) }
    private var isPending: Bool { nowPlaying.isPending(item) }
    private var showsActions: Bool { isHovering || focus != nil || selection?.isSelected == true }
    private var rating: Rating? {
        nowPlaying.rowRatings[song.videoId] ?? (isCurrent ? nowPlaying.playerRating : nil) ?? knownRating ?? song.rating
    }
    private var showsLikedIndicator: Bool { nowPlaying.isSignedIn && rating == .like }
    private var durationText: String? { song.duration.map { PlaybackRules.formatDuration(TimeInterval($0.components.seconds)) } }

    private var height: CGFloat {
        switch density {
        case .compact: Metrics.rowHeightCompact
        case .detailed: Metrics.rowHeightDetailed
        case .numbered: Metrics.rowHeightNumbered
        }
    }

    private var rankWidth: CGFloat { 56 }
    private var thumbSize: CGFloat { density == .numbered ? Metrics.rowThumbCompact : Metrics.rowThumb }
    private var isPaused: Bool { nowPlaying.player.isPaused }

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(action: press) {
                HStack(spacing: Metrics.space12) {
                    if density == .numbered { rank }
                    if showsArtwork { artwork }
                    titles
                    if density == .detailed, let album = song.album {
                        ItemLinkSlot(refs: [album], font: .rwBody, color: .textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Image(systemName: "hand.thumbsup.fill")
                        .font(.rwIcon(Metrics.iconRow))
                        .foregroundStyle(.textSecondary)
                        .opacity(showsLikedIndicator ? 1 : 0)
                        .frame(width: Metrics.iconRow)
                        .accessibilityHidden(true)
                    if let durationText {
                        Text(durationText)
                            .font(.rwBody)
                            .foregroundStyle(.textSecondary)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, Metrics.space8)
                .frame(height: height)
                .background(
                    selection?.isSelected == true ? Color.surfaceRaised : (isHovering ? Color.surfaceFill : .clear),
                    in: RoundedRectangle(cornerRadius: Metrics.radiusThumb))
                .contentShape(Rectangle())
            }
            .buttonStyle(IconButtonStyle(hover: .none))
            .disabled(!song.isAvailable)
            .focused($focus, equals: .main)
            .onReturn(play)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(selection?.isSelected == true ? .isSelected : [])
            .accessibilityAction { play() }
            .itemLinkSlots()

            // Built only while shown: a menu and three buttons in every row slowed each page change.
            if showsActions {
                actions
                    .padding(.trailing, Metrics.space8)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .leading) {
            if isHovering && canPlay && song.isAvailable && !isCurrent && !isPending { hoverPlayButton }
        }
        .opacity(song.isAvailable ? 1 : Metrics.unavailableOpacity)
        .onHover { isHovering = $0 }
        .animation(Motion.animation(Motion.hover, reduceMotion: reduceMotion), value: showsActions)
        .contextMenu { menu }
        .draggable(dragPayload())
        .itemPopover($popover)
        .focusedValue(\.focusedTrackRow, focus != nil ? selection?.key : nil)
    }

    private func dragPayload() -> TrackDrag {
        let songs = selection?.isSelected == true ? (selection?.selectedSongs()).flatMap { $0.isEmpty ? nil : $0 } ?? [song] : [song]
        return TrackDrag(
            videoIds: songs.map(\.videoId.rawValue), sourcePlaylistId: sourcePlaylistId, setVideoIds: songs.compactMap(\.playlistSetVideoId))
    }

    @ViewBuilder private var menu: some View {
        ItemMenu(item: item, place: place, popover: $popover, onHostAction: onAction)
    }

    private func press() {
        guard let selection else { return play() }
        let event = NSApp.currentEvent
        let isMouse = event?.type == .leftMouseUp
        let click = RowClick(
            flags: NSEvent.modifierFlags.intersection([.command, .shift]), isMouse: isMouse,
            clickCount: isMouse ? event?.clickCount ?? 1 : 0)
        guard click != .play else { return play() }
        guard click != .ignore else { return }
        selection.onSelect(click)
        selection.onClick()
    }

    /// Over the cover, or the number column where there is none; a sibling of the row, and a mouse-only shortcut.
    private var hoverPlayButton: some View {
        let rankSpan = showsArtwork && density == .numbered ? rankWidth + Metrics.space12 : 0
        return Button(action: play) {
            Image(systemName: "play.fill")
                .font(.rwIcon(Metrics.iconRow))
                .foregroundStyle(.white)
                .frame(width: showsArtwork ? thumbSize : rankWidth, height: thumbSize)
                .background {
                    // Over a cover the scrim is enough; in the number column the number has to be hidden.
                    if !showsArtwork { RoundedRectangle(cornerRadius: Metrics.radiusThumb).fill(themeBase) }
                    RoundedRectangle(cornerRadius: Metrics.radiusThumb).fill(.scrim)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityHidden(true)
        .padding(.leading, Metrics.space8 + rankSpan)
    }

    private func play() {
        guard canPlay else { return }
        nowPlaying.noteStartingRating(rating, for: song.videoId)
        if let onPlay { onPlay() } else { nowPlaying.play(item) }
    }

    private var artwork: some View {
        ArtworkImage(
            url: song.thumbnailURL, width: thumbSize, height: thumbSize, cornerRadius: Metrics.radiusThumb,
            // The decode size caps the longer side, so a 16:9 cover needs more to fill the square sharply.
            decodeSide: song.isVideo ? thumbSize * 16 / 9 : nil)
            .overlay {
                if isCurrent || isPending {
                    ZStack {
                        RoundedRectangle(cornerRadius: Metrics.radiusThumb).fill(.scrim)
                        if isPending {
                            ProgressView().controlSize(.small)
                        } else {
                            nowPlayingGlyph.font(.rwIcon(Metrics.iconRow))
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
    }

    private var nowPlayingGlyph: some View { NowPlayingGlyph() }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Metrics.space4) {
                if isCurrent && (showsArtwork || density != .numbered) {
                    nowPlayingGlyph.font(.rwIcon(Metrics.iconPin)).accessibilityHidden(true)
                }
                Text(song.title)
                    .help(song.title)
                    .font(.rwTitle)
                    .foregroundStyle(.textPrimary)
                    .lineLimit(density == .compact ? 2 : 1)
                if song.isExplicit { ExplicitBadge() }
            }
            if let linkedArtists {
                ItemLinkSlot(refs: linkedArtists, font: .rwCaption, color: .textSecondary)
            } else if let line = artistLine {
                Text(line)
                    .font(.rwCaption)
                    .foregroundStyle(.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The artists as links, unless the row hides them (an artist's own page) or has none.
    private var linkedArtists: [ItemRef]? {
        guard !song.artists.isEmpty else { return nil }
        if let hiddenArtistId, song.artists.allSatisfy({ $0.browseId == hiddenArtistId }) { return nil }
        return song.artists
    }

    private var artistLine: String? {
        if let hiddenArtistId, !song.artists.isEmpty, song.artists.allSatisfy({ $0.browseId == hiddenArtistId }) {
            guard density == .detailed, let subtitle = song.subtitle else { return nil }
            let omitted = Set(song.artists.map(\.name) + [song.album?.name].compactMap { $0 })
            let kept = subtitle.components(separatedBy: " • ").filter { !omitted.contains($0) }
            return kept.isEmpty ? nil : kept.joined(separator: " • ")
        }
        let names = song.artists.map(\.name).joined(separator: ", ")
        if !names.isEmpty { return names }
        guard density == .detailed, let album = song.album?.name, let subtitle = song.subtitle else { return song.subtitle }
        let kept = subtitle.components(separatedBy: " • ").filter { $0 != album }
        return kept.isEmpty ? nil : kept.joined(separator: " • ")
    }

    private var rank: some View {
        HStack(spacing: Metrics.space4) {
            if isCurrent && !showsArtwork {
                nowPlayingGlyph
            } else if let position = number ?? song.rank?.position {
                Text("\(position)").monospacedDigit()
            }
            if let trend = song.rank?.trend {
                Image(systemName: trend.symbol)
                    .font(.rwIcon(Metrics.iconTrend))
                    .foregroundStyle(trend.tint)
                    .help(trend.label)
                    .accessibilityLabel(trend.label)
            }
        }
        .font(.rwTitle)
        .foregroundStyle(.textSecondary)
        .frame(width: rankWidth, alignment: .leading)
    }

    private var actions: some View {
        HStack(spacing: Metrics.space4) {
            if let selection {
                actionButton(selection.isSelected ? "checkmark.square.fill" : "square", label: "Select", field: .select, isOn: selection.isSelected) {
                    selection.onSelect(.toggle)
                }
            }
            actionButton(rating == .like ? "hand.thumbsup.fill" : "hand.thumbsup", label: "Like", field: .like, isOn: rating == .like) { rate(.like) }
            actionButton(rating == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown", label: "Dislike", field: .dislike, isOn: rating == .dislike) { rate(.dislike) }
            Menu { menu } label: {
                Image(systemName: "ellipsis")
                    .font(.rwIcon(Metrics.iconRow))
                    .foregroundStyle(.textPrimary)
                    .frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(IconButtonStyle(hover: .circle))
            .focused($focus, equals: .menu)
            .help("More actions")
            .accessibilityLabel("More actions")
        }
        .padding(.leading, Metrics.space8)
        .background(themeBase.opacity(0.9), in: Capsule())
    }

    private func actionButton(_ symbol: String, label: LocalizedStringKey, field: Field, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: symbol)
                .labelStyle(.iconOnly)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .font(.rwIcon(Metrics.iconRow))
                .foregroundStyle(.textPrimary)
                .frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(IconButtonStyle(hover: .circle))
        .focused($focus, equals: field)
        .help(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func rate(_ target: Rating) {
        guard nowPlaying.isSignedIn else {
            popover = .signIn(reason: String(localized: target == .like ? "Sign in to like songs" : "Sign in to dislike songs"))
            return
        }
        nowPlaying.rate(videoId: song.videoId, rating == target ? .indifferent : target)
    }

    private var accessibilityLabel: String {
        var parts = [number.map(String.init), song.title, artistLine, song.album?.name, durationText]
        if showsLikedIndicator { parts.append(String(localized: "Liked")) }
        if isCurrent { parts.append(String(localized: "Now playing")) }
        if isCurrent && isPaused { parts.append(String(localized: "Paused")) }
        if !song.isAvailable { parts.append(String(localized: "Unavailable")) }
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}

extension ChartRank.Trend {
    var symbol: String {
        switch self {
        case .up: "arrowtriangle.up.fill"
        case .down: "arrowtriangle.down.fill"
        case .neutral: "minus"
        }
    }

    var tint: Color {
        switch self {
        case .up: .textPrimary
        case .down, .neutral: .textTertiary
        }
    }

    var label: String {
        switch self {
        case .up: String(localized: "Rising")
        case .down: String(localized: "Falling")
        case .neutral: String(localized: "No change")
        }
    }
}

#if DEBUG
#Preview("Rows") {
    VStack(spacing: 0) {
        ForEach(Array(PreviewFixtures.songs.enumerated()), id: \.offset) { index, song in
            TrackRow(song: song, density: [.compact, .detailed, .numbered][index % 3], selection: RowSelection(isSelected: index == 1) { _ in })
        }
    }
    .padding()
    .frame(width: 600)
    .environment(NavigationModel())
    .environment(PreviewFixtures.nowPlaying())
    .environment(ToastCenter())
    .background(.themeBase)
}
#endif

/// The animated "playing" mark; not the red accent, which vanishes on dark and red covers. It stops and dims while paused.
struct NowPlayingGlyph: View {
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isPaused: Bool { nowPlaying.player.isPaused }

    var body: some View {
        Image(systemName: "waveform")
            .symbolVariant(.fill)
            .foregroundStyle(.textPrimary)
            .symbolEffect(.variableColor.iterative, isActive: !reduceMotion && !isPaused)
            .opacity(isPaused ? Metrics.pausedGlyphOpacity : 1)
    }
}
