import Catalog
import SwiftUI

struct ShelfView: View {
    let shelf: Shelf
    let onMore: (BrowseTarget) -> Void
    var isPanel = false
    var pageMargin: CGFloat = 0
    var hiddenArtistId: String?

    @Environment(NavigationModel.self) private var navigation
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var firstVisible: Int?
    @State private var width: CGFloat = 0
    @State private var selection = TrackSelection()

    private var isCarousel: Bool {
        guard !shelf.isExploreTiles, !shelf.isLinkGrid else { return false }
        return shelf.layout == .cards || (shelf.layout == .rows && !isPanel)
    }

    private var rowFit: (count: Int, itemWidth: CGFloat) {
        let isArtists = if case .artist = shelf.items.first { true } else { false }
        return ShelfGeometry.fit(
            width: width, minimum: isArtists ? Metrics.artistColumnWidth : Metrics.rowColumnWidth, spacing: Metrics.space16)
    }

    private var cardMinimum: CGFloat { shelf.items.first?.isVideoCard == true ? Metrics.videoCardWidth : Metrics.cardSize }

    private var cardFit: (count: Int, itemWidth: CGFloat) {
        ShelfGeometry.fit(width: width, minimum: cardMinimum, spacing: Metrics.space16)
    }

    private var columns: [[MusicItem]] {
        stride(from: 0, to: shelf.items.count, by: Metrics.quickPickRows).map {
            Array(shelf.items[$0..<min($0 + Metrics.quickPickRows, shelf.items.count)])
        }
    }

    private var carouselCount: Int { shelf.layout == .rows ? columns.count : shelf.items.count }

    private var visibleCount: Int {
        shelf.layout == .rows ? rowFit.count : cardFit.count
    }

    var body: some View {
        let content = VStack(alignment: .leading, spacing: Metrics.space16) {
            if shelf.title != nil || shelf.strapline != nil { header }
            selectableBody
        }
        .accessibilityElement(children: .contain)
        if let label = shelf.title ?? shelf.strapline {
            content.accessibilityLabel(label)
        } else {
            content
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: Metrics.space12) {
            VStack(alignment: .leading, spacing: 2) {
                if let strapline = shelf.strapline {
                    Text(strapline.uppercased())
                        .font(.rwShelfStrapline)
                        .foregroundStyle(.textSecondary)
                }
                if let title = shelf.title {
                    Text(title)
                        .font(.rwShelfTitle)
                        .foregroundStyle(.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            Spacer(minLength: Metrics.space16)
            if let more = shelf.more {
                Button("Show all") { onMore(more) }
                    .buttonStyle(PillButtonStyle())
            }
            if isCarousel, width > 0, carouselCount > visibleCount {
                ScrollArrowButton(symbol: "chevron.left", label: "Scroll left", isEnabled: (firstVisible ?? 0) > 0) {
                    scroll(by: -visibleCount)
                }
                ScrollArrowButton(
                    symbol: "chevron.right", label: "Scroll right", isEnabled: (firstVisible ?? 0) + visibleCount < carouselCount
                ) { scroll(by: visibleCount) }
            }
        }
    }

    private func scroll(by delta: Int) {
        let target = min(max((firstVisible ?? 0) + delta, 0), max(carouselCount - 1, 0))
        withAnimation(Motion.animation(Motion.panel, reduceMotion: reduceMotion)) { firstVisible = target }
    }

    private var tracks: [(index: Int, song: Track)] {
        shelf.items.enumerated().compactMap { if case .track(let song) = $0.element { ($0.offset, song) } else { nil } }
    }

    @ViewBuilder
    private var selectableBody: some View {
        let songs = tracks.map(\.song)
        if songs.isEmpty {
            shelfBody(keys: [:], order: [])
        } else {
            let keys = TrackSelection.distinctKeys(songs.map(\.rowKey))
            shelfBody(keys: Dictionary(uniqueKeysWithValues: zip(tracks.map(\.index), keys)), order: keys)
                .trackSelection(
                    $selection, songs: songs, keys: keys,
                    onPlay: shelf.layout == .rows ? { nowPlaying.startRadio(songs[$0]) } : nil)
        }
    }

    @ViewBuilder
    private func shelfBody(keys: [Int: String], order: [String]) -> some View {
        if shelf.isExploreTiles {
            ExploreTiles(links: links)
        } else if shelf.isLinkGrid {
            LinkChipGrid(links: links, maxRows: shelf.more == nil ? nil : 2) { navigation.push(Route(target: $0.target)) }
        } else {
            switch shelf.layout {
            case .cards where isPanel: carousel { index in MusicCard(item: shelf.items[index]) }
            case .cards:
                carousel { index in
                    MusicCard(item: shelf.items[index], width: cardFit.itemWidth)
                        .containerRelativeFrame(.horizontal, count: cardFit.count, spacing: Metrics.space16)
                }
            case .rows where isPanel:
                LazyVStack(spacing: 0) {
                    ForEach(Array(shelf.items.enumerated()), id: \.offset) { index, item in
                        listRow(item, key: keys[index], order: order, startsRadio: true)
                    }
                }
            case .rows: carousel { index in rowColumn(column: index, keys: keys, order: order) }
            case .grid:
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: cardMinimum), spacing: Metrics.space16, alignment: .top)],
                    alignment: .leading, spacing: Metrics.space24
                ) {
                    ForEach(Array(shelf.items.enumerated()), id: \.offset) { _, item in MusicCard(item: item) }
                }
            case .list:
                LazyVStack(spacing: 0) {
                    ForEach(Array(shelf.items.enumerated()), id: \.offset) { index, item in listRow(item, key: keys[index], order: order) }
                }
            }
        }
    }

    private var links: [Catalog.NavigationLink] {
        shelf.items.compactMap { if case .link(let link) = $0 { link } else { nil } }
    }

    private func carousel<Content: View>(@ViewBuilder _ content: @escaping (Int) -> Content) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Metrics.space16) {
                ForEach(0..<carouselCount, id: \.self) { index in content(index).id(index) }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, pageMargin, for: .scrollContent)
        .scrollPosition(id: $firstVisible, anchor: .leading)
        .scrollIndicators(.hidden)
        .onGeometryChange(for: CGFloat.self) { max($0.size.width - 2 * pageMargin, 0) } action: { width = $0 }
        .padding(.horizontal, -pageMargin)
    }

    private func rowColumn(column: Int, keys: [Int: String], order: [String]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(columns[column].enumerated()), id: \.offset) { row, item in
                listRow(item, key: keys[column * Metrics.quickPickRows + row], order: order, startsRadio: true)
            }
        }
        .containerRelativeFrame(.horizontal, count: rowFit.count, spacing: Metrics.space16)
    }

    @ViewBuilder
    private func listRow(_ item: MusicItem, key: String?, order: [String], startsRadio: Bool = false) -> some View {
        if case .track(let song) = item {
            let density: TrackRow.Density = song.rank != nil ? .numbered : (shelf.layout == .list ? .detailed : .compact)
            TrackRow(
                song: song, density: density,
                selection: $selection.row(for: song, key: key, order: order, songs: tracks.map(\.song)),
                onPlay: startsRadio ? { nowPlaying.startRadio(song) } : nil, hiddenArtistId: hiddenArtistId)
        } else if case .artist(let artist) = item, artist.rank != nil {
            ArtistRow(artist: artist, isRanked: true)
        } else {
            MusicCard(item: item)
        }
    }
}

#if DEBUG
#Preview("Shelves") {
    ScrollView {
        VStack(alignment: .leading, spacing: Metrics.space48) {
            ForEach(Array(PreviewFixtures.shelves.enumerated()), id: \.offset) { _, shelf in
                ShelfView(shelf: shelf, onMore: { _ in })
            }
        }
        .padding(Metrics.space32)
    }
    .frame(width: 1100, height: 900)
    .environment(NavigationModel())
    .environment(PreviewFixtures.nowPlaying())
    .background(.themeBase)
}
#endif
