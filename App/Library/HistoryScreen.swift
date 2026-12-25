import Catalog
import SwiftUI

struct HistoryScreen: View {
    let model: HistoryModel

    @Environment(NavigationModel.self) private var navigation
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageRoute) private var pageRoute
    @Environment(\.pageWidth) private var width
    @State private var selection = TrackSelection()
    @State private var revealOwner = UUID()

    private var padding: CGFloat { width >= Metrics.widePageWidth ? Metrics.space32 : Metrics.space24 }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .task(id: model.loadKey) { await model.load() }
            .onReconnect { model.reloadIfFailed() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.space24) {
                    title
                    VStack(alignment: .leading, spacing: Metrics.space8) {
                        Text(verbatim: "Placeholder day").font(.rwTitle)
                        ForEach(0..<8, id: \.self) { _ in TrackRow(song: .placeholder, density: .detailed) }
                    }
                    .placeholderStyle()
                }
                .padding(padding)
            }
            .scrollDisabled(true)
        case .failed:
            LoadErrorView(title: "Couldn't load History", onRetry: model.retry)
        case .empty:
            VStack(alignment: .leading, spacing: Metrics.space16) {
                title
                Text("Songs you play appear here")
                    .font(.rwBody)
                    .foregroundStyle(.textSecondary)
            }
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .loaded(let days):
            let entries = days.flatMap(\.entries)
            let songs = entries.map(\.song)
            let order = entries.selectionKeys
            let rowIds = scrollIds(songs)
            let firstIndices = days.reduce(into: [0]) { $0.append($0.last! + $1.entries.count) }
            ScrollViewReader { proxy in
                ScrollView {
                    // Not lazy: scrollTo cannot reach a row in a day that has not been created.
                    VStack(alignment: .leading, spacing: Metrics.space24) {
                        title
                        ForEach(Array(days.enumerated()), id: \.element.title) { dayIndex, day in
                            VStack(alignment: .leading, spacing: Metrics.space8) {
                                Text(day.title)
                                    .font(.rwTitle)
                                    .foregroundStyle(.textSecondary)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(Array(day.entries.enumerated()), id: \.offset) { entryIndex, entry in
                                    let index = firstIndices[dayIndex] + entryIndex
                                    let key = order[index]
                                    TrackRow(
                                        song: entry.song, density: .detailed, selection: $selection.row(for: entry.song, key: key, order: order),
                                        place: entry.feedbackToken == nil ? .plain : .historyRow,
                                        onAction: { if $0 == .removeFromHistory { model.remove([entry]) } })
                                        .id(rowIds[index])
                                }
                            }
                        }
                    }
                    .padding(padding)
                }
                .trackSelection(
                    $selection, songs: songs, keys: order,
                    onRemove: { keys in model.remove(keys.compactMap { order.firstIndex(of: $0) }.map { entries[$0] }) },
                    removeHelp: "Remove from history",
                    canRemove: zip(order, entries).contains { selection.contains($0.0) && $0.1.feedbackToken != nil },
                    scrollTo: { key in order.firstIndex(of: key).map { proxy.scrollTo(rowIds[$0]) } })
                .onAppear { navigation.setReveal(owner: revealOwner, page: pageRoute) { scrollToCurrent(proxy) } }
                .onDisappear { navigation.clearReveal(owner: revealOwner) }
            }
        }
    }

    /// Scroll ids stay song-based: a refresh with new tokens must not recreate every row.
    private func scrollIds(_ songs: [Track]) -> [TrackRowID] {
        TrackSelection.distinctKeys(songs.map(\.rowKey)).map(TrackRowID.init)
    }

    /// The newest entry wins: the queue position says nothing about History's order.
    private func scrollToCurrent(_ proxy: ScrollViewProxy) -> Bool {
        guard case .loaded(let days) = model.state else { return false }
        let songs = days.flatMap(\.entries).map(\.song)
        guard let index = songs.firstIndex(where: { $0.videoId == nowPlaying.trackToReveal }) else { return false }
        withAnimation(Motion.animation(Motion.panel, reduceMotion: reduceMotion)) {
            proxy.scrollTo(scrollIds(songs)[index], anchor: .center)
        }
        return true
    }

    private var title: some View {
        Text("History")
            .font(.rwShelfTitle)
            .foregroundStyle(.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }
}

#if DEBUG
#Preview("History") { HistoryPreview(.loaded) }
#Preview("Empty") { HistoryPreview(.empty) }
#Preview("Loading") { HistoryPreview(.loading) }
#Preview("Failed") { HistoryPreview(.failed) }

private struct HistoryPreview: View {
    @State private var model: HistoryModel

    init(_ variant: PreviewFixtures.HistoryVariant) {
        _model = State(initialValue: PreviewFixtures.historyModel(variant))
    }

    var body: some View {
        HistoryScreen(model: model)
            .frame(width: 1000, height: 800)
            .environment(NavigationModel())
            .environment(PreviewFixtures.nowPlaying())
            .environment(ToastCenter())
            .background(.themeBase)
    }
}
#endif
