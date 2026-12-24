import Catalog
import SwiftUI
import TipKit

struct EntityScreen: View {
    let model: EntityModel

    @Environment(NavigationModel.self) private var navigation
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageRoute) private var pageRoute
    @Environment(\.pageWidth) private var width
    @Environment(\.pushEnd) private var pushEnd
    @State private var selection = TrackSelection()
    @State private var revealOwner = UUID()
    @State private var filter = ""
    @State private var dropTarget: PlaylistDropTarget?

    private var rule: ListFilter { ListFilter(filter) }

    private func filterField(_ content: EntityModel.Content) -> FilterField {
        FilterField(text: $filter, isLoading: rule.isActive && (content.paging == .idle || content.paging == .loading))
    }

    private var isWide: Bool { width >= Metrics.widePageWidth }
    private var padding: CGFloat { isWide ? Metrics.space32 : Metrics.space24 }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .task(id: model.loadKey) { await model.load(notBefore: pushEnd) }
            .onReconnect { model.reloadIfFailed() }
            .onAppear { model.isOnScreen = true }
            .onDisappear {
                model.isOnScreen = false
                toasts.dropUndo(owner: model)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.visibleState {
        case .loading:
            ScrollView {
                skeleton
                    .padding(.bottom, padding)
                    .padding(.top, isArtist ? artistTopOffset : padding)
                    .placeholderStyle()
            }
            .scrollDisabled(true)
        case .notAvailable:
            ContentUnavailableView {
                Text(unavailableTitle).font(.rwTitle)
            } actions: {
                Button("Back", action: navigation.back)
                    .buttonStyle(PillButtonStyle(isProminent: true))
            }
        case .failed:
            LoadErrorView(title: failedTitle, onRetry: model.retry)
        case .loaded(let content):
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Metrics.space24) {
                        switch content.entity {
                        case .album(let album): albumBody(album, content)
                        case .artist(let artist): artistBody(artist, content)
                        case .playlist(let playlist): playlistBody(playlist, content)
                        case .podcast(let podcast): podcastBody(podcast, content)
                        }
                    }
                    .padding(.bottom, padding)
                    .padding(.top, isArtist ? artistTopOffset : padding)
                    .background(alignment: .top) {
                        if !isArtist { ThemeHeaderGradient().padding(.top, -Metrics.topBarHeight) }
                    }
                }
                .trackSelection(
                    $selection, songs: selectableSongs(content), onRemove: model.canEdit ? { model.removeRows($0) } : nil,
                    onMove: model.canEdit && !rule.isActive ? { from, to in moveRows(from: from, to: to, in: content.tracks.map(\.rowKey)) } : nil,
                    scrollTo: { key in
                        if let index = trackRowIndex(of: key, in: content) { proxy.scrollTo(rowAnchor(index, in: content)) }
                    })
                .onAppear { navigation.setReveal(owner: revealOwner, page: pageRoute) { scrollToCurrent(proxy) } }
                .onDisappear { navigation.clearReveal(owner: revealOwner) }
                .onAppear { model.loadsAll = rule.isActive }
                .onChange(of: rule.isActive) { _, isActive in model.loadsAll = isActive }
                .onDisappear { model.loadsAll = false }
                .onChange(of: currentRowIndex, initial: true) {
                    if navigation.isRevealPending, scrollToCurrent(proxy) { navigation.revealDone() }
                }
            }
        }
    }

    /// The playing row's index in this page's track or episode list.
    private var currentRowIndex: Int? {
        guard case .loaded(let content) = model.visibleState else { return nil }
        let rule = rule
        switch content.entity {
        case .album(let album):
            return nowPlaying.currentRow(in: album.tracks.map(\.track)).flatMap { rule.matches(album.tracks[$0].track) ? $0 : nil }
        case .playlist:
            return nowPlaying.currentRow(in: content.tracks).flatMap { rule.matches(content.tracks[$0]) ? $0 : nil }
        case .podcast: return content.episodes.firstIndex { nowPlaying.isPlaying(.episode($0)) }
        case .artist: return nil
        }
    }

    private func trackRowIndex(of key: String, in content: EntityModel.Content) -> Int? {
        switch content.entity {
        case .album(let album): album.tracks.firstIndex { $0.track.rowKey == key }
        case .playlist: content.tracks.firstIndex { $0.rowKey == key }
        case .artist, .podcast: nil
        }
    }

    /// Rows that move (own playlist) or disappear (Liked music) keep their identity, so the list does not rebuild the rows below.
    private func rowAnchor(_ index: Int, in content: EntityModel.Content) -> AnyHashable {
        guard case .playlist = content.entity, model.canEdit || model.isLikedMusic, content.tracks.indices.contains(index) else { return RowAnchor(index: index) }
        return TrackRowID(key: content.tracks[index].rowKey)
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) -> Bool {
        guard let index = currentRowIndex else { return false }
        withAnimation(Motion.animation(Motion.panel, reduceMotion: reduceMotion)) {
            if case .loaded(let content) = model.visibleState { proxy.scrollTo(rowAnchor(index, in: content), anchor: .center) }
        }
        return true
    }

    private func selectableSongs(_ content: EntityModel.Content) -> [Track] {
        let rule = rule
        switch content.entity {
        case .album(let album): return album.tracks.map(\.track).filter { rule.matches($0) }
        case .playlist: return content.tracks.filter { rule.matches($0) }
        case .artist, .podcast: return []
        }
    }

    /// Before macOS 26 the artist photo is lifted under the bar to the window top, like the header gradient of the other pages.
    private var artistTopOffset: CGFloat {
        if #available(macOS 26, *) { 0 } else { -Metrics.topBarHeight }
    }

    private var isArtist: Bool {
        if case .artist = model.kind { true } else { false }
    }

    private var failedTitle: LocalizedStringKey {
        switch model.kind {
        case .album: "Couldn't load this album"
        case .artist: "Couldn't load this artist"
        case .playlist: "Couldn't load this playlist"
        case .podcast: "Couldn't load this podcast"
        }
    }

    @ViewBuilder
    private var skeleton: some View {
        VStack(alignment: .leading, spacing: Metrics.space24) {
            if case .artist = model.kind {
                ArtistHeader(model: model, artist: .placeholder, isSubscribed: nil, inset: padding)
                ShelfView(shelf: .placeholder(layout: .list, count: 5), onMore: { _ in }).padding(.horizontal, padding)
            } else {
                EntityHeader(model: model, header: .placeholder, isSaved: false, isWide: width >= Metrics.headerRowWidth).padding(.horizontal, padding)
                VStack(spacing: 0) {
                    ForEach(0..<8, id: \.self) { _ in
                        if model.isPodcast {
                            EpisodeRow(episode: .placeholder)
                        } else {
                            TrackRow(song: .placeholder, density: isAlbum ? .numbered : .detailed)
                        }
                    }
                }
                .padding(.horizontal, padding)
            }
        }
    }

    private var artistBrowseId: String? {
        if case .artist(let browseId) = model.kind { browseId } else { nil }
    }

    private var isAlbum: Bool {
        if case .album = model.kind { true } else { false }
    }

    private var unavailableTitle: LocalizedStringKey {
        switch model.kind {
        case .album: "This album isn't available"
        case .artist: "This artist isn't available"
        case .playlist: "This playlist isn't available"
        case .podcast: "This podcast isn't available"
        }
    }

    // MARK: Album

    @ViewBuilder
    private func albumBody(_ album: AlbumPage, _ content: EntityModel.Content) -> some View {
        EntityHeader(model: model, header: album.header, isSaved: content.isSaved, isWide: width >= Metrics.headerRowWidth, filter: filterField(content), isFiltered: rule.isActive)
            .padding(.horizontal, padding)
        let rule = rule
        let indices = album.tracks.indices.filter { rule.matches(album.tracks[$0].track) }
        let visible = indices.map { album.tracks[$0].track }
        let order = visible.map(\.rowKey)
        let showsArtwork = album.tracks.contains { $0.track.thumbnailURL != nil }
        VStack(spacing: 0) {
            ForEach(indices, id: \.self) { index in
                let song = album.tracks[index].track
                TrackRow(
                    song: song, density: .numbered, selection: $selection.row(for: song, order: order, songs: visible), number: album.tracks[index].number,
                    showsArtwork: showsArtwork)
                .id(RowAnchor(index: index))
            }
        }
        .padding(.horizontal, padding)
        if rule.isActive, indices.isEmpty {
            ContentUnavailableView.search(text: filter)
        } else if album.tracks.isEmpty {
            emptyNote("This album has no songs available")
        }
        shelves(album.shelves)
    }

    // MARK: Artist

    @ViewBuilder
    private func artistBody(_ artist: ArtistPage, _ content: EntityModel.Content) -> some View {
        ArtistHeader(model: model, artist: artist, isSubscribed: content.isSubscribed, inset: padding)
        if artist.shelves.isEmpty { emptyNote("Nothing from this artist yet") }
        shelves(artist.shelves.map(\.hidingUncapturedMore), hiddenArtistId: artistBrowseId)
        ArtistAbout(artist: artist).padding(.horizontal, padding)
    }

    // MARK: Playlist

    @ViewBuilder
    private func playlistBody(_ playlist: PlaylistPage, _ content: EntityModel.Content) -> some View {
        EntityHeader(model: model, header: playlist.header, isSaved: content.isSaved, isWide: width >= Metrics.headerRowWidth, filter: filterField(content), isFiltered: rule.isActive)
            .padding(.horizontal, padding)
        let rule = rule
        let rows = content.tracks.enumerated().filter { rule.matches($0.element) }
        let visible = rows.map(\.element)
        let order = visible.map(\.rowKey)
        let currentRow = nowPlaying.currentRow(in: content.tracks)
        if nowPlaying.isSignedIn, !content.tracks.isEmpty {
            TipView(SelectionTip()).padding(.horizontal, padding)
        }
        LazyVStack(spacing: 0) {
            ForEach(rows, id: \.element.rowKey) { index, song in
                TrackRow(
                    song: song, density: .detailed, knownRating: model.isLikedMusic ? .like : nil,
                    selection: $selection.row(for: song, order: order, songs: visible), isCurrentRow: index == currentRow,
                    place: model.canEdit ? .ownPlaylistRow : .plain, sourcePlaylistId: model.canEdit ? model.playlistBrowseId : nil,
                    onAction: { if $0 == .removeFromPlaylist { model.removeRows([song.rowKey]) } })
                    .overlay(alignment: .top) { if dropTarget == .before(song.rowKey) { DropIndicator() } }
                    .overlay(alignment: .bottom) { if dropTarget == .after(song.rowKey) { DropIndicator() } }
                    .onDrop(
                        of: [.rutawavePlaylistRows],
                        delegate: PlaylistRowDrop(
                            key: song.rowKey, isEnabled: acceptsRowDrops, allowsAfter: content.paging == .done || index < content.tracks.count - 1,
                            target: $dropTarget, onDrop: dropRows))
                    .id(rowAnchor(index, in: content))
                    .onAppear { if index >= content.tracks.count - 10 { model.loadMore() } }
            }
            if rule.isActive, rows.isEmpty, content.paging == .done || content.paging == .failed {
                ContentUnavailableView.search(text: filter)
            }
            footer(content, isOwned: playlist.isOwned)
        }
        .padding(.horizontal, padding)
        ForEach(content.sections.indices, id: \.self) { index in
            if model.canAddSuggestions {
                SuggestionsShelf(shelf: content.sections[index], onAdd: model.add).padding(.horizontal, padding)
            } else {
                ShelfView(shelf: content.sections[index], onMore: { navigation.push(Route(target: $0)) }, pageMargin: padding)
                    .padding(.horizontal, padding)
            }
        }
    }

    // MARK: Podcast

    @ViewBuilder
    private func podcastBody(_ podcast: PodcastPage, _ content: EntityModel.Content) -> some View {
        EntityHeader(model: model, header: podcast.header, isSaved: content.isSaved, isWide: width >= Metrics.headerRowWidth)
            .padding(.horizontal, padding)
        LazyVStack(spacing: 0) {
            ForEach(content.episodes.indices, id: \.self) { index in
                EpisodeRow(episode: content.episodes[index])
                    .id(RowAnchor(index: index))
                    .onAppear { if index >= content.episodes.count - 10 { model.loadMore() } }
            }
            switch content.paging {
            case .idle: Color.clear.frame(height: 1).onAppear { model.loadMore() }
            case .loading: ProgressView().frame(maxWidth: .infinity).controlSize(.small)
            case .failed: InlineErrorRow(onRetry: model.retryMore)
            case .done: if content.episodes.isEmpty { emptyNote("This podcast has no episodes") }
            }
        }
        .padding(.horizontal, padding)
    }

    /// A neighbour hops over the selected block: up lands it after the block, down lands it before the block.
    private func moveRows(from: Int, to: Int, in order: [String]) {
        guard order.indices.contains(from), order.indices.contains(to) else { return }
        withAnimation(Motion.animation(Motion.panel, reduceMotion: reduceMotion)) { moveNeighbour(from: from, to: to, in: order) }
    }

    private func moveNeighbour(from: Int, to: Int, in order: [String]) {
        if from < to {
            model.moveRows([order[from]], before: to + 1 < order.count ? order[to + 1] : nil)
        } else {
            model.moveRows([order[from]], before: order[to])
        }
    }

    private var acceptsRowDrops: Bool { model.canEdit && !rule.isActive }

    /// Only rows dragged from this same own playlist reorder it.
    private func dropRows(_ drag: TrackDrag, onto target: PlaylistDropTarget) {
        guard acceptsRowDrops, drag.sourcePlaylistId == model.playlistBrowseId, !drag.setVideoIds.isEmpty, case .loaded(let content) = model.state
        else { return }
        let before: String?
        switch target {
        case .before(let key):
            before = key
        case .after(let key):
            guard let index = content.tracks.firstIndex(where: { $0.rowKey == key }) else { return }
            before = index + 1 < content.tracks.count ? content.tracks[index + 1].rowKey : nil
        case .end:
            before = nil
        }
        withAnimation(Motion.animation(Motion.panel, reduceMotion: reduceMotion)) { model.moveRows(drag.setVideoIds, before: before) }
    }

    @ViewBuilder
    private func footer(_ content: EntityModel.Content, isOwned: Bool) -> some View {
        switch content.paging {
        case .idle: Color.clear.frame(height: 1).onAppear { model.loadMore() }
        case .loading: ProgressView().frame(maxWidth: .infinity).controlSize(.small)
        case .failed: InlineErrorRow(onRetry: model.retryMore)
        case .done:
            if content.tracks.isEmpty {
                if isOwned {
                    emptyNote("This playlist has no songs yet")
                } else {
                    emptyNote("This playlist is empty", message: "Songs added to it will show up here.")
                }
            }
            if acceptsRowDrops, !content.tracks.isEmpty {
                Color.clear.frame(height: Metrics.space32)
                    .overlay(alignment: .top) { if dropTarget == .end { DropIndicator() } }
                    .onDrop(
                        of: [.rutawavePlaylistRows],
                        delegate: PlaylistRowDrop(key: nil, isEnabled: true, allowsAfter: true, target: $dropTarget, onDrop: dropRows))
            }
            Color.clear.frame(height: 1).onAppear { model.loadSections() }
        }
    }

    private func emptyNote(_ title: LocalizedStringKey, message: LocalizedStringKey? = nil) -> some View {
        VStack(spacing: Metrics.space4) {
            Text(title).font(.rwBody).foregroundStyle(.textPrimary)
            if let message { Text(message).font(.rwCaption).foregroundStyle(.textSecondary) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Metrics.space16)
        .accessibilityElement(children: .combine)
    }

    private func shelves(_ shelves: [Shelf], hiddenArtistId: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space48) {
            ForEach(shelves.indices, id: \.self) { index in
                ShelfView(shelf: shelves[index], onMore: { navigation.push(Route(target: $0)) }, pageMargin: padding,
                    hiddenArtistId: hiddenArtistId)
            }
        }
        .padding(.horizontal, padding)
    }
}

private struct SuggestionsShelf: View {
    let shelf: Shelf
    let onAdd: (Track) -> Void

    @State private var selection = TrackSelection()

    var body: some View {
        let songs = shelf.items.compactMap { if case .track(let song) = $0 { song } else { nil } }
        let keys = TrackSelection.distinctKeys(songs.map(\.rowKey))
        return VStack(alignment: .leading, spacing: Metrics.space16) {
            Text("Suggestions")
                .font(.rwShelfTitle)
                .foregroundStyle(.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    HStack(spacing: Metrics.space12) {
                        TrackRow(
                            song: song, density: .detailed,
                            selection: $selection.row(for: song, key: keys[index], order: keys, songs: songs))
                        Button("Add") { onAdd(song) }
                            .buttonStyle(PillButtonStyle())
                            .accessibilityLabel("Add \(song.title)")
                    }
                }
            }
            .trackSelection($selection, songs: songs, keys: keys)
        }
    }
}

#if DEBUG
#Preview("Album") { EntityPreview(.album) }
#Preview("Artist") { EntityPreview(.artist) }
#Preview("Playlist") { EntityPreview(.playlist) }
#Preview("Podcast") { EntityPreview(.podcast) }
#Preview("Channel") { EntityPreview(.channel) }
#Preview("Playlist, narrow") { EntityPreview(.playlist, width: 960) }
#Preview("Own playlist") { EntityPreview(.ownPlaylist) }
#Preview("Guest") { EntityPreview(.guest) }
#Preview("Loading") { EntityPreview(.loading) }
#Preview("Not available") { EntityPreview(.notAvailable) }
#Preview("Partial error") { EntityPreview(.partialError) }

private struct EntityPreview: View {
    let variant: PreviewFixtures.EntityVariant
    let width: CGFloat
    @State private var model: EntityModel

    init(_ variant: PreviewFixtures.EntityVariant, width: CGFloat = 1100) {
        self.variant = variant
        self.width = width
        _model = State(initialValue: PreviewFixtures.entityModel(variant))
    }

    var body: some View {
        EntityScreen(model: model)
            .frame(width: width, height: 800)
            .environment(NavigationModel())
            .environment(PreviewFixtures.nowPlaying(signedIn: variant != .guest))
            .environment(ToastCenter())
            .background(.themeBase)
    }
}
#endif

/// The scroll id of a track or episode row, apart from the ids of shelves and other rows on the page.
private struct RowAnchor: Hashable {
    let index: Int
}

