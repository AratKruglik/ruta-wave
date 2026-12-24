import Catalog
import SwiftUI
import TipKit

struct LibraryScreen: View {
    let model: LibraryModel

    @Environment(NavigationModel.self) private var navigation
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageRoute) private var pageRoute
    @Environment(\.pageWidth) private var width
    @State private var selection = TrackSelection()
    @State private var filter = ""
    @State private var loadsAllOwner = UUID()
    @State private var revealOwner = UUID()

    private var rule: ListFilter { ListFilter(filter) }
    private var isFilterLoading: Bool {
        guard rule.isActive, case .loaded(let content) = model.state else { return false }
        return content.paging == .idle || content.paging == .loading
    }

    private var padding: CGFloat { width >= Metrics.widePageWidth ? Metrics.space32 : Metrics.space24 }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space16) {
            header
            if !model.sections.isEmpty {
                sectionPicker
            } else if case .loading = model.state {
                Picker("Library", selection: .constant(0)) {
                    ForEach(0..<4, id: \.self) { Text(verbatim: "Placeholder").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .placeholderStyle()
            }
            pageBody
        }
        .padding([.horizontal, .top], padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: model.loadKey) { await model.load() }
        .onAppear { model.setLoadsAll(rule.isActive, owner: loadsAllOwner) }
        .onChange(of: rule.isActive) { _, isActive in model.setLoadsAll(isActive, owner: loadsAllOwner) }
        .onDisappear { model.setLoadsAll(false, owner: loadsAllOwner) }
        .onReconnect { model.reloadIfFailed() }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.space12) {
                title
                Spacer(minLength: Metrics.space16)
                FilterField(text: $filter, isLoading: isFilterLoading)
                headerButtons
            }
            VStack(alignment: .leading, spacing: Metrics.space12) {
                HStack(spacing: Metrics.space12) {
                    title
                    Spacer(minLength: Metrics.space16)
                    headerButtons
                }
                FilterField(text: $filter, isLoading: isFilterLoading)
            }
        }
    }

    private var title: some View {
        Text("Library")
            .font(.rwShelfTitle)
            .foregroundStyle(.textPrimary)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var headerButtons: some View {
        if !model.sortOptions.isEmpty { sortMenu }
        Button { navigation.push(.history) } label: { Label("History", systemImage: "clock") }
            .buttonStyle(PillButtonStyle())
            .help("History")
            .accessibilityLabel("History")
    }

    private var sectionPicker: some View {
        let selection = Binding(
            get: { model.section },
            set: { id in if let chip = model.sections.first(where: { $0.target?.browseId == id }) { model.selectSection(chip) } }
        )
        let picker = Picker("Library", selection: selection) {
            ForEach(model.sections, id: \.title) { chip in
                Text(LibraryModel.title(of: chip)).tag(chip.target?.browseId ?? chip.title)
            }
        }
        .labelsHidden()
        .fixedSize()
        return ViewThatFits(in: .horizontal) {
            picker.pickerStyle(.segmented)
            picker.pickerStyle(.menu)
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(model.sortOptions) { option in
                Button { model.selectSort(option) } label: {
                    if option.isSelected { Label(option.title, systemImage: "checkmark") } else { Text(option.title) }
                }
            }
        } label: {
            Label { model.sortOptions.first(where: \.isSelected).map { Text($0.title) } ?? Text("Sort") } icon: { Image(systemName: "arrow.up.arrow.down") }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(PillButtonStyle())
        .fixedSize()
        .help("Sort")
        .accessibilityLabel("Sort")
    }

    @ViewBuilder
    private var pageBody: some View {
        switch model.state {
        case .loading:
            ScrollView {
                skeleton
            }
            .scrollDisabled(true)
        case .failed:
            LoadErrorView(title: "Couldn't load your library", onRetry: model.retry)
        case .loaded(let content):
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Metrics.space16) {
                        loaded(content, proxy: proxy)
                        footer(content.paging)
                    }
                    .padding(.bottom, padding)
                }
                .onAppear { navigation.setReveal(owner: revealOwner, page: pageRoute) { scrollToCurrent(proxy) } }
                .onDisappear { navigation.clearReveal(owner: revealOwner) }
            }
        }
    }

    @ViewBuilder
    private var skeleton: some View {
        switch LibraryModel.kind(of: model.section) {
        case .songs:
            VStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { _ in TrackRow(song: .placeholder, density: .detailed) }
            }
            .placeholderStyle()
        case .artists:
            VStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { _ in ArtistRow(artist: .placeholder) }
            }
            .placeholderStyle()
        case .playlists, .albums:
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: Metrics.cardSize), spacing: Metrics.space16, alignment: .topLeading)],
                alignment: .leading, spacing: Metrics.space24
            ) {
                ForEach(0..<8, id: \.self) { _ in MusicCard(item: .placeholder) }
            }
            .placeholderStyle()
        }
    }

    @ViewBuilder
    private func loaded(_ content: LibraryModel.Content, proxy: ScrollViewProxy) -> some View {
        let rule = rule
        let items = shownItems(content)
        let isLiked = content.likedMusic.map { !rule.isActive || rule.matches(.playlist($0)) } ?? false
        if rule.isActive, items.isEmpty, !isLiked, content.paging == .done || content.paging == .failed {
            ContentUnavailableView.search(text: filter)
        } else {
            switch content.kind {
            case .playlists, .albums:
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: Metrics.cardSize), spacing: Metrics.space16, alignment: .topLeading)],
                    alignment: .leading, spacing: Metrics.space24
                ) {
                    if content.kind == .playlists, !rule.isActive { NewPlaylistCard { navigation.requestNewPlaylist() } }
                    if isLiked, let liked = content.likedMusic { MusicCard(item: .playlist(liked)) }
                    ForEach(Array(items.enumerated()), id: \.element.libraryKey) { index, item in
                        MusicCard(item: item).onAppear { prefetch(index, of: items.count) }
                    }
                }
                if content.kind == .albums, content.items.isEmpty { hint("Albums you save appear here") }
            case .songs:
                let songs = songs(in: items)
                let order = songs.map(\.rowKey)
                if !content.items.isEmpty { songActions }
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.libraryKey) { index, item in
                        if case .track(let song) = item {
                            TrackRow(song: song, density: .detailed, knownRating: .like, selection: $selection.row(for: song, order: order, songs: songs))
                                .id(TrackRowID(key: song.rowKey))
                                .onAppear { prefetch(index, of: items.count) }
                        }
                    }
                }
                .trackSelection($selection, songs: songs, scrollTo: { proxy.scrollTo(TrackRowID(key: $0)) })
                .safeAreaInset(edge: .top) { if !songs.isEmpty { TipView(SelectionTip()) } }
                if content.items.isEmpty { hint("Songs you like appear here") }
            case .artists:
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.libraryKey) { index, item in
                        if case .artist(let artist) = item {
                            ArtistRow(artist: artist).onAppear { prefetch(index, of: items.count) }
                        }
                    }
                }
                if content.items.isEmpty {
                    if model.section == BrowseTarget.librarySubscriptions.browseId {
                        hint("Artists you subscribe to appear here")
                    } else {
                        hint("Artists you listen to appear here")
                    }
                }
            }
        }
    }

    private func shownItems(_ content: LibraryModel.Content) -> [MusicItem] {
        let rule = rule
        return rule.isActive ? content.items.filter { rule.matches($0) } : content.items
    }

    private func songs(in items: [MusicItem]) -> [Track] {
        items.compactMap { if case .track(let song) = $0 { song } else { nil } }
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) -> Bool {
        guard case .loaded(let content) = model.state, content.kind == .songs else { return false }
        let songs = songs(in: shownItems(content))
        guard let index = nowPlaying.currentRow(in: songs) else { return false }
        withAnimation(Motion.animation(Motion.panel, reduceMotion: reduceMotion)) {
            proxy.scrollTo(TrackRowID(key: songs[index].rowKey), anchor: .center)
        }
        return true
    }

    private var songActions: some View {
        let liked = MusicItem.playlist(Playlist(browseId: Route.likedMusicBrowseId, title: String(localized: "Liked music")))
        return HStack(spacing: Metrics.space12) {
            Button("Play") { nowPlaying.play(liked) }
                .buttonStyle(PillButtonStyle(isProminent: true))
            Button { nowPlaying.shuffle(liked) } label: { Label("Shuffle", systemImage: "shuffle") }
                .buttonStyle(PillButtonStyle())
        }
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.rwBody)
            .foregroundStyle(.textSecondary)
            .padding(.vertical, Metrics.space16)
    }

    private func prefetch(_ index: Int, of count: Int) {
        if index >= count - 10 { model.loadMore() }
    }

    @ViewBuilder
    private func footer(_ paging: LibraryModel.Paging) -> some View {
        switch paging {
        case .loading: ProgressView().frame(maxWidth: .infinity).controlSize(.small)
        case .failed: InlineErrorRow(onRetry: model.retryMore)
        case .idle: Color.clear.frame(height: 1).onAppear { model.loadMore() }
        case .done: EmptyView()
        }
    }
}

private struct NewPlaylistCard: View {
    let action: () -> Void

    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Metrics.space8) {
                Image(systemName: "plus")
                    .font(.rwIcon(Metrics.iconPlay))
                    .foregroundStyle(.textPrimary)
                    .frame(width: Metrics.cardSize, height: Metrics.cardSize)
                    .background(isHovering || isFocused ? Color.surfaceRaised : .surfaceFill, in: RoundedRectangle(cornerRadius: Metrics.radiusCard))
                    .overlay { RoundedRectangle(cornerRadius: Metrics.radiusCard).stroke(.strokeFocus, lineWidth: isFocused ? 2 : 0) }
                Text("New playlist")
                    .font(.rwTitle)
                    .foregroundStyle(.textPrimary)
                    .lineLimit(1)
            }
            .frame(width: Metrics.cardSize, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(IconButtonStyle(hover: .none))
        .modifier(LinkPointer())
        .focused($isFocused)
        .onHover { isHovering = $0 }
        .accessibilityLabel("New playlist")
    }
}

struct LibraryGuestView: View {
    var message: LocalizedStringKey = "Sign in to see your playlists, songs, albums and artists in one place."
    let onSignIn: () -> Void

    var body: some View {
        VStack(spacing: Metrics.space12) {
            Text("Enjoy your favourite music")
                .font(.rwShelfTitle)
                .foregroundStyle(.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.rwBody)
                .foregroundStyle(.textSecondary)
                .multilineTextAlignment(.center)
            Button("Sign in", action: onSignIn)
                .buttonStyle(PillButtonStyle())
        }
        .padding(Metrics.space24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension MusicItem {
    var libraryKey: String {
        switch self {
        case .track(let song): song.videoId.rawValue
        case .album(let album): album.browseId
        case .playlist(let playlist): playlist.browseId
        case .artist(let artist): artist.browseId
        case .link(let link): link.title
        case .podcast(let podcast): podcast.browseId
        case .episode(let episode): episode.videoId.rawValue
        }
    }
}

#if DEBUG
#Preview("Playlists") { LibraryPreview(.playlists) }
#Preview("Songs") { LibraryPreview(.songs) }
#Preview("Albums") { LibraryPreview(.albums) }
#Preview("Artists") { LibraryPreview(.artists) }
#Preview("Empty section") { LibraryPreview(.empty) }
#Preview("Loading") { LibraryPreview(.loading) }
#Preview("Failed") { LibraryPreview(.failed) }
#Preview("Guest") {
    LibraryGuestView(onSignIn: {}).frame(width: 900, height: 500).background(.themeBase)
}

private struct LibraryPreview: View {
    let variant: PreviewFixtures.LibraryVariant
    @State private var model: LibraryModel

    init(_ variant: PreviewFixtures.LibraryVariant) {
        self.variant = variant
        _model = State(initialValue: PreviewFixtures.libraryModel(variant))
    }

    var body: some View {
        LibraryScreen(model: model)
            .frame(width: 1100, height: 800)
            .environment(NavigationModel())
            .environment(PreviewFixtures.nowPlaying())
            .environment(ToastCenter())
            .background(.themeBase)
    }
}
#endif
