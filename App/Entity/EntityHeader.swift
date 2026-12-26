import AppKit
import Catalog
import Library
import SwiftUI

struct CircleIconButton: View {
    let symbol: String
    let label: LocalizedStringKey
    var isSelected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { CircleIcon(symbol: symbol, isSelected: isSelected) }
            .buttonStyle(IconButtonStyle())
            .help(label)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct CircleIcon: View {
    let symbol: String
    var isSelected = false

    var body: some View {
        Image(systemName: symbol)
            .font(.rwIcon(Metrics.iconRow))
            .foregroundStyle(isSelected ? .textOnInverse : .textPrimary)
            .frame(width: Metrics.actionButton, height: Metrics.actionButton)
            .background(isSelected ? .surfaceInverse : .surfaceFill, in: Circle())
            .contentShape(Circle())
    }
}

/// A page action's pill label, which falls back to the icon alone where the row does not fit.
struct ActionLabelStyle: LabelStyle {
    let showsTitle: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Metrics.space8) {
            configuration.icon
            if showsTitle { configuration.title }
        }
    }
}

/// Copy link, and the system share menu behind ⋮. Hidden when the page has no public URL.
struct ShareButtons: View {
    let url: URL?

    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        if let url {
            CircleIconButton(symbol: "link", label: "Copy link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                toasts.show("Link copied")
            }
            Menu { ShareLink(item: url) } label: { CircleIcon(symbol: "ellipsis") }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(IconButtonStyle())
                .help("More actions")
                .accessibilityLabel("More actions")
        }
    }
}

struct ExpandableText: View {
    let text: String

    @State private var isExpanded = false

    // shortcut: the toggle shows for any text past 150 characters, whether or not the line limit truncates it.
    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space4) {
            Text(text)
                .font(.rwBody)
                .foregroundStyle(.textSecondary)
                .lineLimit(isExpanded ? nil : 3)
            if text.count > 150 {
                Button(isExpanded ? "Less" : "More") { isExpanded.toggle() }
                    .buttonStyle(LinkButtonStyle())
                    .font(.rwButton)
            }
        }
    }
}

/// Header of an album or a playlist.
struct EntityHeader: View {
    let model: EntityModel
    let header: PageHeader
    let isSaved: Bool
    let isWide: Bool
    var filter: FilterField?
    var isFiltered = false

    @Environment(NavigationModel.self) private var navigation
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(\.requestSignIn) private var requestSignIn
    @State private var isSavePromptShown = false
    @State private var popover: ItemPopover?
    @State private var isEditing = false
    @State private var isSavingEdit = false
    @State private var isConfirmingDislike = false
    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        let layout = isWide
            ? AnyLayout(HStackLayout(alignment: .bottom, spacing: Metrics.space32))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: Metrics.space24))
        layout {
            ArtworkImage(
                url: header.thumbnailURL, width: coverSide, height: coverSide, cornerRadius: Metrics.radiusCover,
                placeholderSymbol: placeholderSymbol)
            VStack(alignment: .leading, spacing: Metrics.space12) {
                HStack(spacing: Metrics.space8) {
                    Text(header.title)
                        .font(.rwDisplay)
                        .foregroundStyle(.textPrimary)
                        .lineLimit(2)
                        .help(header.title)
                        .accessibilityAddTraits(.isHeader)
                    if header.isExplicit { ExplicitBadge() }
                }
                owners
                ForEach([header.subtitle, model.secondSubtitle(header)].compactMap { $0 }, id: \.self) { line in
                    Text(line)
                        .font(.rwBody)
                        .foregroundStyle(.textSecondary)
                }
                if let description = header.description, !description.isEmpty { ExpandableText(text: description) }
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var coverSide: CGFloat { isWide ? Metrics.entityCover : Metrics.entityCoverCompact }

    private var placeholderSymbol: String {
        if model.isPodcast { "mic" } else if model.playlistBrowseId == Route.likedMusicBrowseId { "heart.fill" } else { "music.note" }
    }

    private var owners: some View {
        HStack(spacing: 0) {
            ForEach(Array(header.artists.enumerated()), id: \.offset) { index, artist in
                if index > 0 { Text(", ").font(.rwTitle).foregroundStyle(.textPrimary) }
                if let browseId = artist.browseId {
                    Button(artist.name) { navigation.push(Route(target: BrowseTarget(browseId: browseId))) }
                        .buttonStyle(LinkButtonStyle(isAccent: false))
                        .font(.rwTitle)
                        .foregroundStyle(.textPrimary)
                } else {
                    Text(artist.name).font(.rwTitle).foregroundStyle(.textPrimary)
                }
            }
        }
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.space12) {
                buttons(showsTitles: true)
                trailingFilter
            }
            VStack(alignment: .leading, spacing: Metrics.space12) {
                HStack(spacing: Metrics.space12) { buttons(showsTitles: true) }
                if let filter { filter }
            }
            HStack(spacing: Metrics.space12) {
                buttons(showsTitles: false)
                trailingFilter
            }
            VStack(alignment: .leading, spacing: Metrics.space12) {
                HStack(spacing: Metrics.space12) { buttons(showsTitles: false) }
                if let filter { filter }
            }
        }
        .padding(.top, Metrics.space8)
        .itemPopover($popover)
        .sheet(isPresented: $isEditing) {
            NewPlaylistSheet(
                title: "Edit playlist", confirmTitle: "Save", initial: model.editDraft ?? NewPlaylistDraft(),
                showsPrivacy: model.canEditPrivacy, isCreating: isSavingEdit, onCancel: { isEditing = false },
                onCreate: { draft in
                    isSavingEdit = true
                    Task {
                        if await model.editDetails(draft) { isEditing = false }
                        isSavingEdit = false
                    }
                })
        }
        .confirmationDialog("Dislike all songs?", isPresented: $isConfirmingDislike) {
            Button("Dislike all", role: .destructive) { rateAll(.dislike) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your current likes on these songs are replaced. This can't be undone.")
        }
    }

    @ViewBuilder private var trailingFilter: some View {
        if let filter {
            Spacer(minLength: Metrics.space12)
            filter
        }
    }

    @ViewBuilder
    private func buttons(showsTitles: Bool) -> some View {
        Button(action: play) {
            Image(systemName: showsPause ? "pause.fill" : "play.fill")
                .font(.rwIcon(Metrics.iconBar))
                .foregroundStyle(.textOnInverse)
                .frame(width: Metrics.playButton, height: Metrics.playButton)
                .background(.surfaceInverse, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(IconButtonStyle())
        .help(showsPause ? "Pause" : model.isPodcast ? "Play latest" : "Play (⌥-click to shuffle)")
        .accessibilityLabel(showsPause ? "Pause" : model.isPodcast ? "Play latest" : "Play")
        if !model.isPodcast {
            // Mirrors the bar while this page plays; otherwise starts a shuffled play of the page (#233).
            Button {
                if isCurrentPage { nowPlaying.toggleShuffle() } else { nowPlaying.play(model.shuffleTarget) }
            } label: {
                Label("Shuffle", systemImage: "shuffle").labelStyle(ActionLabelStyle(showsTitle: showsTitles))
            }
            .buttonStyle(PillButtonStyle(isProminent: isCurrentPage && nowPlaying.player.isShuffled))
            .help("Shuffle")
            .accessibilityLabel("Shuffle")
            .accessibilityAddTraits(isCurrentPage && nowPlaying.player.isShuffled ? .isSelected : [])
        }
        if model.canSave {
            Button {
                if nowPlaying.isSignedIn { model.toggleSaved() } else { isSavePromptShown = true }
            } label: {
                Label(isSaved ? "Remove from library" : "Save to library", systemImage: isSaved ? "bookmark.fill" : "bookmark")
                    .labelStyle(ActionLabelStyle(showsTitle: showsTitles))
            }
            .buttonStyle(PillButtonStyle(isProminent: isSaved))
            .help(isSaved ? "Remove from library" : "Save to library")
            .accessibilityLabel(isSaved ? "Remove from library" : "Save to library")
            .accessibilityAddTraits(isSaved ? .isSelected : [])
            .guestPrompt(isPresented: $isSavePromptShown, reason: model.isPodcast ? "Sign in to save podcasts" : "Sign in to save to your library", onSignIn: requestSignIn.perform)
        }
        if let url = model.shareURL {
            CircleIconButton(symbol: "link", label: "Copy link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                toasts.show("Link copied")
            }
        }
        moreMenu
    }

    private var pageItem: MusicItem? {
        switch model.kind {
        case .album(let target): .album(Album(browseId: target.browseId, title: header.title, playTarget: model.playTarget))
        case .playlist(let browseId): .playlist(Playlist(browseId: browseId, title: header.title, playTarget: model.playTarget))
        case .artist, .podcast: nil
        }
    }

    /// A show has no play target of its own to compare, so it is current while one of its listed episodes plays.
    private var isCurrentPage: Bool {
        if model.isPodcast, case .loaded(let content) = model.state {
            return content.episodes.contains { nowPlaying.isPlaying(.episode($0)) }
        }
        return pageItem.map(nowPlaying.isPlaying) ?? false
    }
    private var showsPause: Bool { isCurrentPage && !nowPlaying.showsPlay }

    @ViewBuilder private var moreMenu: some View {
        if let item = pageItem {
            Menu {
                ItemMenu(item: item, place: .entityHeader(isOwned: model.canEdit, isFiltered: isFiltered), popover: $popover, onHostAction: hostAction)
            } label: { CircleIcon(symbol: "ellipsis") }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(IconButtonStyle())
                .help("More actions")
                .accessibilityLabel("More actions")
        }
    }

    private func hostAction(_ action: ItemAction) {
        switch action {
        case .edit: isEditing = true
        case .likeAll:
            if !isFiltered { rateAll(.like) }
        case .dislikeAll:
            if !isFiltered { isConfirmingDislike = true }
        default: break
        }
    }

    private func rateAll(_ rating: Rating) {
        nowPlaying.rateAll(rating) { try await model.allTrackIds() }
    }

    private func play() {
        let shuffles = !model.isPodcast && NSEvent.modifierFlags.contains(.option)
        if isCurrentPage && !shuffles {
            nowPlaying.togglePlay()
        } else {
            nowPlaying.play(shuffles ? model.shuffleTarget : model.playTarget)
        }
    }
}
