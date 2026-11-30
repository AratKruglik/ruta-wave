import Catalog
import SwiftUI

struct PodcastsScreen: View {
    let model: PodcastsModel

    @State private var width = Metrics.defaultWindowWidth

    private var padding: CGFloat { width >= Metrics.widePageWidth ? Metrics.space32 : Metrics.space24 }

    var body: some View {
        Group {
            if model.allFailed {
                LoadErrorView(title: "Couldn't load your podcasts", onRetry: model.retry)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Metrics.space16) {
                        Text("Podcasts")
                            .font(.rwShelfTitle)
                            .foregroundStyle(.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        sectionTitle("Saved shows")
                        showsSection
                        sectionTitle("Episodes for Later")
                        episodesSection
                        sectionTitle("Channels")
                        channelsSection
                    }
                    .padding(.bottom, padding)
                }
            }
        }
        .padding([.horizontal, .top], padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: model.loadKey) { await model.load() }
        .onReconnect { model.reloadIfFailed() }
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.rwTitle)
            .foregroundStyle(.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var showsSection: some View {
        switch model.shows {
        case .loading:
            grid { ForEach(0..<8, id: \.self) { _ in MusicCard(item: .placeholder) } }
                .placeholderStyle()
        case .failed:
            InlineErrorRow(onRetry: model.retry)
        case .loaded(let feed):
            if feed.items.isEmpty, feed.paging == .done {
                hint("Podcasts you save appear here")
            } else {
                grid {
                    ForEach(Array(feed.items.enumerated()), id: \.element.browseId) { index, show in
                        MusicCard(item: .podcast(show)).onAppear { if index >= feed.items.count - 10 { model.loadMoreShows() } }
                    }
                }
            }
            footer(feed.paging, more: model.loadMoreShows, retry: model.retryMoreShows)
        }
    }

    @ViewBuilder
    private var episodesSection: some View {
        switch model.episodes {
        case .loading:
            VStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { _ in EpisodeRow(episode: .placeholder) }
            }
            .placeholderStyle()
        case .failed:
            InlineErrorRow(onRetry: model.retry)
        case .loaded(let feed):
            if feed.items.isEmpty, feed.paging == .done {
                hint("Episodes you save for later appear here")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(feed.items.enumerated()), id: \.element.videoId) { index, episode in
                        EpisodeRow(episode: episode).onAppear { if index >= feed.items.count - 10 { model.loadMoreEpisodes() } }
                    }
                }
            }
            footer(feed.paging, more: model.loadMoreEpisodes, retry: model.retryMoreEpisodes)
        }
    }

    @ViewBuilder
    private var channelsSection: some View {
        switch model.channels {
        case .loading:
            VStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { _ in ArtistRow(artist: .placeholder) }
            }
            .placeholderStyle()
        case .failed:
            InlineErrorRow(onRetry: model.retry)
        case .loaded(let feed):
            if feed.items.isEmpty, feed.paging == .done {
                hint("Channels you subscribe to appear here")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(feed.items.enumerated()), id: \.element.browseId) { index, channel in
                        ArtistRow(artist: channel).onAppear { if index >= feed.items.count - 10 { model.loadMoreChannels() } }
                    }
                }
            }
            footer(feed.paging, more: model.loadMoreChannels, retry: model.retryMoreChannels)
        }
    }

    private func grid(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: Metrics.cardSize), spacing: Metrics.space16, alignment: .topLeading)],
            alignment: .leading, spacing: Metrics.space24, content: content)
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.rwBody)
            .foregroundStyle(.textSecondary)
            .padding(.vertical, Metrics.space16)
    }

    @ViewBuilder
    private func footer(_ paging: PodcastsModel.Paging, more: @escaping () -> Void, retry: @escaping () -> Void) -> some View {
        switch paging {
        case .loading: ProgressView().frame(maxWidth: .infinity).controlSize(.small)
        case .failed: InlineErrorRow(onRetry: retry)
        case .idle: Color.clear.frame(height: 1).onAppear(perform: more)
        case .done: EmptyView()
        }
    }
}

#if DEBUG
#Preview("Loaded") { PodcastsPreview(.loaded) }
#Preview("Empty") { PodcastsPreview(.empty) }
#Preview("Loading") { PodcastsPreview(.loading) }
#Preview("Failed") { PodcastsPreview(.failed) }
#Preview("Episodes failed") { PodcastsPreview(.episodesFailed) }

private struct PodcastsPreview: View {
    @State private var model: PodcastsModel

    init(_ variant: PreviewFixtures.PodcastsVariant) {
        _model = State(initialValue: PreviewFixtures.podcastsModel(variant))
    }

    var body: some View {
        PodcastsScreen(model: model)
            .frame(width: 1100, height: 800)
            .environment(NavigationModel())
            .environment(PreviewFixtures.nowPlaying())
            .environment(ToastCenter())
            .background(.themeBase)
    }
}
#endif
