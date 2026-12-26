import Catalog
import Foundation
import Library
import SharedKernel
import Testing

private struct NotAvailable: ClassifiedFailure {
    var remoteFailure: RemoteFailure { .notAvailable }
}

private func show(_ id: String) -> MusicItem { .podcast(Podcast(browseId: id, title: id)) }
private func card(_ id: String) -> MusicItem { .playlist(Playlist(browseId: id, title: id)) }
private func episode(_ id: String) -> Episode { Episode(videoId: VideoID(id)!, title: id) }

private func channel(_ id: String) -> Artist { Artist(browseId: id, name: id) }

private func channelsPage(_ ids: [String], next: String? = nil) -> Page<Artist> {
    Page(items: ids.map(channel), continuation: next)
}

private let emptyChannels: @Sendable () async throws -> Page<Artist> = { Page(items: [], continuation: nil) }

private func showsPage(_ items: [MusicItem], next: String? = nil) -> LibraryPage {
    LibraryPage(sections: [], sortOptions: [], items: Page(items: items, continuation: next))
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor
private func showIds(_ model: PodcastsModel) -> [String]? {
    if case .loaded(let feed) = model.shows { feed.items.map(\.browseId) } else { nil }
}

@MainActor
private func episodeIds(_ model: PodcastsModel) -> [String]? {
    if case .loaded(let feed) = model.episodes { feed.items.map(\.videoId.rawValue) } else { nil }
}

@MainActor
private func channelIds(_ model: PodcastsModel) -> [String]? {
    if case .loaded(let feed) = model.channels { feed.items.map(\.browseId) } else { nil }
}

@MainActor
private func channelsPaging(_ model: PodcastsModel) -> PodcastsModel.Paging? {
    if case .loaded(let feed) = model.channels { feed.paging } else { nil }
}

@MainActor
private func showsPaging(_ model: PodcastsModel) -> PodcastsModel.Paging? {
    if case .loaded(let feed) = model.shows { feed.paging } else { nil }
}

@MainActor
private func isFailed<Item>(_ section: PodcastsModel.Section<Item>) -> Bool {
    if case .failed = section { true } else { false }
}

@MainActor
struct PodcastsModelTests {
    @Test func loadsShowsAndEpisodes() async {
        var loader = LibraryLoader.stub
        loader.page = { _ in showsPage([show("MPSPb"), show("MPSPa")]) }
        loader.episodesForLater = { Page(items: [episode("episode2"), episode("episode1")], continuation: nil) }
        let model = PodcastsModel(loader: loader)
        await model.load()
        #expect(showIds(model) == ["MPSPb", "MPSPa"])
        #expect(episodeIds(model) == ["episode2", "episode1"])
    }

    @Test func showsKeepOnlyPodcastItems() async {
        var loader = LibraryLoader.stub
        loader.page = { _ in showsPage([card("VLPL1"), show("MPSPa"), card("VLSE")]) }
        loader.episodesForLater = { Page(items: [], continuation: nil) }
        let model = PodcastsModel(loader: loader)
        await model.load()
        #expect(showIds(model) == ["MPSPa"])
    }

    @Test func pagingDeDuplicatesShowsByBrowseIdAndEpisodesByVideoId() async {
        var loader = LibraryLoader.stub
        loader.page = { _ in showsPage([show("MPSPa")], next: "t1") }
        loader.more = { _ in Page(items: [show("MPSPa"), show("MPSPb")], continuation: nil) }
        loader.episodesForLater = { Page(items: [episode("episode1")], continuation: "e1") }
        loader.moreEpisodesForLater = { _ in Page(items: [episode("episode1"), episode("episode2")], continuation: nil) }
        let model = PodcastsModel(loader: loader)
        await model.load()
        model.loadMoreShows()
        model.loadMoreEpisodes()
        #expect(await waitUntil { showIds(model) == ["MPSPa", "MPSPb"] && episodeIds(model) == ["episode1", "episode2"] })
    }

    @Test func staleTokenEndsPaging() async {
        var loader = LibraryLoader.stub
        loader.page = { _ in showsPage([show("MPSPa")], next: "t1") }
        loader.more = { _ in Page(items: [show("MPSPb")], continuation: "t1") }
        loader.episodesForLater = { Page(items: [], continuation: nil) }
        let model = PodcastsModel(loader: loader)
        await model.load()
        model.loadMoreShows()
        #expect(await waitUntil { showsPaging(model) == .done })
        #expect(showIds(model) == ["MPSPa", "MPSPb"])
    }

    @Test func playlistOnlyPageDoesNotEndShowPaging() async {
        var loader = LibraryLoader.stub
        loader.page = { _ in showsPage([show("MPSPa")], next: "t1") }
        loader.more = { _ in Page(items: [card("VLPL1")], continuation: "t2") }
        loader.episodesForLater = { Page(items: [], continuation: nil) }
        let model = PodcastsModel(loader: loader)
        await model.load()
        model.loadMoreShows()
        #expect(await waitUntil { showsPaging(model) == .idle })
        #expect(showIds(model) == ["MPSPa"])
    }

    @Test func episodesNotAvailableIsAnEmptySection() async {
        var loader = LibraryLoader.stub
        loader.page = { _ in showsPage([show("MPSPa")]) }
        loader.episodesForLater = { throw NotAvailable() }
        let model = PodcastsModel(loader: loader)
        await model.load()
        #expect(episodeIds(model) == [])
        #expect(showIds(model) == ["MPSPa"])
    }

    @Test func episodesFailureLeavesShowsLoaded() async {
        var loader = LibraryLoader.stub
        loader.podcastChannels = emptyChannels
        loader.page = { _ in showsPage([show("MPSPa")]) }
        let model = PodcastsModel(loader: loader)
        await model.load()
        #expect(showIds(model) == ["MPSPa"])
        #expect(isFailed(model.episodes))
        #expect(!model.allFailed)
    }

    @Test func showsFailureLeavesEpisodesLoaded() async {
        var loader = LibraryLoader.stub
        loader.podcastChannels = emptyChannels
        loader.episodesForLater = { Page(items: [episode("episode1")], continuation: nil) }
        let model = PodcastsModel(loader: loader)
        await model.load()
        #expect(isFailed(model.shows))
        #expect(episodeIds(model) == ["episode1"])
    }

    @Test func retryAfterFailureReloads() async {
        var loader = LibraryLoader.stub
        let calls = CallLog()
        loader.page = { _ in
            calls.record("page")
            if calls.all.count == 1 { throw LibraryStubFailure() }
            return showsPage([show("MPSPa")])
        }
        let model = PodcastsModel(loader: loader)
        await model.load()
        #expect(model.allFailed)
        model.retry()
        await model.load()
        #expect(showIds(model) == ["MPSPa"])
        #expect(!model.allFailed)
    }

    @Test func cancelInFlightDropsLateResults() async {
        var loader = LibraryLoader.stub
        loader.page = { _ in
            try await Task.sleep(for: .milliseconds(40))
            return showsPage([show("MPSPa")])
        }
        let model = PodcastsModel(loader: loader)
        let task = Task { await model.load() }
        try? await Task.sleep(for: .milliseconds(10))
        model.cancelInFlight()
        await task.value
        guard case .loading = model.shows else { Issue.record("a retired model must not settle"); return }
    }

    @Test func invalidateReloadsKeepingContent() async {
        var loader = LibraryLoader.stub
        loader.podcastChannels = emptyChannels
        let calls = CallLog()
        loader.page = { _ in
            calls.record("page")
            return showsPage([show("MPSPa")])
        }
        loader.episodesForLater = { Page(items: [], continuation: nil) }
        let model = PodcastsModel(loader: loader)
        await model.load()
        model.invalidate()
        let reload = Task { await model.load() }
        guard case .loaded = model.shows else { Issue.record("content must stay on screen while reloading"); return }
        await reload.value
        #expect(calls.all.count == 2)
        #expect(showIds(model) == ["MPSPa"])
    }

    @Test func loadsChannels() async {
        var loader = LibraryLoader.stub
        loader.podcastChannels = { channelsPage(["UCb", "UCa"]) }
        let model = PodcastsModel(loader: loader)
        await model.load()
        #expect(channelIds(model) == ["UCb", "UCa"])
    }

    @Test func channelPagingDeDuplicatesByBrowseId() async {
        var loader = LibraryLoader.stub
        loader.podcastChannels = { channelsPage(["UCa"], next: "c1") }
        loader.morePodcastChannels = { _ in channelsPage(["UCa", "UCb"], next: "c2") }
        let model = PodcastsModel(loader: loader)
        await model.load()
        model.loadMoreChannels()
        #expect(await waitUntil { channelIds(model) == ["UCa", "UCb"] })
        #expect(channelsPaging(model) == .idle)
    }

    @Test func staleChannelTokenEndsPaging() async {
        var loader = LibraryLoader.stub
        loader.podcastChannels = { channelsPage(["UCa"], next: "c1") }
        loader.morePodcastChannels = { _ in channelsPage(["UCb"], next: "c1") }
        let model = PodcastsModel(loader: loader)
        await model.load()
        model.loadMoreChannels()
        #expect(await waitUntil { channelsPaging(model) == .done })
        #expect(channelIds(model) == ["UCa", "UCb"])
    }

    @Test func channelTokenCycleEndsPaging() async {
        var loader = LibraryLoader.stub
        loader.podcastChannels = { channelsPage(["UCa"], next: "c1") }
        loader.morePodcastChannels = { token in
            token == "c1" ? channelsPage(["UCb"], next: "c2") : channelsPage(["UCa"], next: "c1")
        }
        let model = PodcastsModel(loader: loader)
        await model.load()
        model.loadMoreChannels()
        #expect(await waitUntil { channelIds(model) == ["UCa", "UCb"] && channelsPaging(model) == .idle })
        model.loadMoreChannels()
        #expect(await waitUntil { channelsPaging(model) == .done })
        #expect(channelIds(model) == ["UCa", "UCb"])
    }

    @Test func channelsFailureLeavesOtherSectionsLoaded() async {
        var loader = LibraryLoader.stub
        loader.page = { _ in showsPage([show("MPSPa")]) }
        loader.episodesForLater = { Page(items: [episode("episode1")], continuation: nil) }
        let model = PodcastsModel(loader: loader)
        await model.load()
        #expect(isFailed(model.channels))
        #expect(showIds(model) == ["MPSPa"])
        #expect(episodeIds(model) == ["episode1"])
        #expect(!model.allFailed)
    }

    @Test func allFailedOnlyWhenEverySectionFails() async {
        var loader = LibraryLoader.stub
        loader.podcastChannels = emptyChannels
        let model = PodcastsModel(loader: loader)
        await model.load()
        #expect(!model.allFailed)
        let allFailing = PodcastsModel(loader: .stub)
        await allFailing.load()
        #expect(allFailing.allFailed)
    }

    @Test func emptyChannelsIsAnEmptyLoadedSection() async {
        var loader = LibraryLoader.stub
        loader.podcastChannels = emptyChannels
        let model = PodcastsModel(loader: loader)
        await model.load()
        #expect(channelIds(model) == [])
        #expect(channelsPaging(model) == .done)
    }

    @Test func channelFooterFailureRetriesOnReconnect() async {
        var loader = LibraryLoader.stub
        let calls = CallLog()
        loader.page = { _ in showsPage([]) }
        loader.episodesForLater = { Page(items: [], continuation: nil) }
        loader.podcastChannels = { channelsPage(["UCa"], next: "c1") }
        loader.morePodcastChannels = { _ in
            calls.record("more")
            if calls.all.count == 1 { throw LibraryStubFailure() }
            return channelsPage(["UCb"])
        }
        let model = PodcastsModel(loader: loader)
        await model.load()
        model.loadMoreChannels()
        #expect(await waitUntil { channelsPaging(model) == .failed })
        model.reloadIfFailed()
        #expect(await waitUntil { channelIds(model) == ["UCa", "UCb"] })
        #expect(calls.all.count == 2)
    }

    @Test func cancelInFlightDropsLateChannelPage() async {
        var loader = LibraryLoader.stub
        loader.podcastChannels = { channelsPage(["UCa"], next: "c1") }
        loader.morePodcastChannels = { _ in
            try? await Task.sleep(for: .milliseconds(40))
            return channelsPage(["UCb"])
        }
        let model = PodcastsModel(loader: loader)
        await model.load()
        model.loadMoreChannels()
        model.cancelInFlight()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(channelIds(model) == ["UCa"])
    }
}
