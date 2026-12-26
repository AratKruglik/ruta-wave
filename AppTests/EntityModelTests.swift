import Catalog
import Foundation
import InnerTube
import Library
import os
import SharedKernel
import Testing

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var all: [String] { lock.withLock { recorded } }
    func record(_ call: String) { lock.withLock { recorded.append(call) } }
}

private struct Failure: Error {}

extension EntityLoader {
    static let stub = EntityLoader(
        album: { _ in throw Failure() }, artist: { _ in throw Failure() }, playlist: { _ in throw Failure() },
        podcast: { _ in throw Failure() }, moreEpisodes: { _ in throw Failure() }, moreTracks: { _ in throw Failure() }, sections: { _ in throw Failure() }, save: { _, _ in },
        subscribe: { _, _ in }, edit: { _, _ in [] })
}

private func song(_ id: String) -> Track { Track(videoId: VideoID(stringLiteral: id), title: id) }

private func playlistPage(
    _ ids: [String] = ["a", "b"], next: String? = nil, sections: String? = nil, owned: Bool = false, saved: Bool = false,
    play: WatchTarget? = nil
) -> PlaylistPage {
    PlaylistPage(
        header: PageHeader(title: "P", play: play, isSaved: saved), tracks: Page(items: ids.map(song), continuation: next),
        sectionsContinuation: sections, isOwned: owned)
}

private func episode(_ id: String, available: Bool = true) -> Episode {
    Episode(videoId: VideoID(stringLiteral: id), title: id, isAvailable: available)
}

private func podcastPage(_ episodes: [Episode], next: String? = nil, playlistId: PlaylistID? = "PLshow", saved: Bool = false) -> PodcastPage {
    PodcastPage(header: PageHeader(title: "Show", isSaved: saved), playlistId: playlistId, episodes: Page(items: episodes, continuation: next))
}

private func albumPage(audio: PlaylistID? = "OLAK1", saved: Bool = false) -> AlbumPage {
    AlbumPage(
        header: PageHeader(title: "A", play: WatchTarget(playlistId: "OLAK1"), isSaved: saved), type: "Album", year: "1997",
        audioPlaylistId: audio, tracks: [], shelves: [])
}

private func artistPage(subscribed: Bool? = false, channel: ChannelID? = "UCchan") -> ArtistPage {
    ArtistPage(
        name: "N", thumbnailURL: nil, subscriberCountText: nil, isSubscribed: subscribed, channelId: channel,
        shuffle: WatchTarget(playlistId: "RDshuffle"), radio: nil, shelves: [], description: nil, viewCountText: nil)
}

private func ownPage(_ ids: [String], privacy: PlaylistPrivacy? = .private, sections: String? = nil) -> PlaylistPage {
    PlaylistPage(
        header: PageHeader(title: "Mine", description: "d"),
        tracks: Page(items: ids.map { Track(videoId: VideoID(stringLiteral: $0), title: $0, playlistSetVideoId: "s" + $0) }, continuation: nil),
        sectionsContinuation: sections, isOwned: true, privacy: privacy)
}

@MainActor
private func makeModel(
    _ kind: EntityModel.Kind = .playlist(browseId: "VLPL1"), loader: EntityLoader, signedIn: Bool = true,
    toasts: ToastCenter = ToastCenter(), onLibraryChange: @escaping @MainActor (EntityModel.LibraryChange) -> Void = { _ in }
) -> EntityModel {
    EntityModel(
        kind: kind, loader: loader, isSignedIn: { signedIn }, toasts: toasts,
        onLibraryChange: onLibraryChange)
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
private func content(_ model: EntityModel) -> EntityModel.Content? {
    if case .loaded(let content) = model.state { content } else { nil }
}

@MainActor
private func trackIds(_ model: EntityModel) -> [String] { content(model)?.tracks.map(\.videoId.rawValue) ?? [] }

@MainActor
struct EntityModelTests {
    @Test func albumArtistAndPlaylistMapTheirPages() async {
        var loader = EntityLoader.stub
        loader.album = { _ in albumPage(saved: true) }
        loader.artist = { _ in artistPage(subscribed: true) }
        loader.playlist = { _ in playlistPage(next: "t1") }
        let album = makeModel(.album(BrowseTarget(browseId: "MPREb1")), loader: loader)
        await album.load()
        #expect(content(album)?.isSaved == true)
        let artist = makeModel(.artist(browseId: "UC1"), loader: loader)
        await artist.load()
        #expect(content(artist)?.isSubscribed == true)
        let playlist = makeModel(loader: loader)
        await playlist.load()
        #expect(trackIds(playlist) == ["a", "b"])
        #expect(content(playlist)?.paging == .idle)
    }

    @Test func answerWaitsForThePushToEnd() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        let model = makeModel(loader: loader)
        let pushEnd = ContinuousClock.now + .milliseconds(200)
        let load = Task { await model.load(notBefore: pushEnd) }
        try? await Task.sleep(for: .milliseconds(50))
        if ContinuousClock.now < pushEnd { #expect(content(model) == nil) }
        await load.value
        #expect(ContinuousClock.now >= pushEnd)
        #expect(trackIds(model) == ["a", "b"])
    }

    @Test func reconnectReloadsAFailedPageButNotAnUnavailableOne() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in throw InnerTubeError.notAvailable }
        let gone = makeModel(loader: loader)
        await gone.load()
        let goneKey = gone.loadKey
        gone.reloadIfFailed()
        #expect(gone.loadKey == goneKey)
        loader.playlist = { _ in throw Failure() }
        let failed = makeModel(loader: loader)
        await failed.load()
        let failedKey = failed.loadKey
        failed.reloadIfFailed()
        #expect(failed.loadKey != failedKey)
    }

    @Test func reconnectResetsFailedTrackPagingWithoutRequesting() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(next: "t1") }
        loader.moreTracks = { _ in
            calls.record("more")
            throw Failure()
        }
        let model = makeModel(loader: loader)
        await model.load()
        model.loadMore()
        #expect(await waitUntil { content(model)?.paging == .failed })
        model.reloadIfFailed()
        #expect(content(model)?.paging == .idle)
        #expect(calls.all == ["more"])
    }

    @Test func unavailableAndFailedPagesAreDistinctAndRetryReloads() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { id in
            calls.record(id)
            throw calls.all.count == 1 ? InnerTubeError.notAvailable : Failure()
        }
        let gone = makeModel(loader: loader)
        await gone.load()
        guard case .notAvailable = gone.state else {
            Issue.record("expected notAvailable")
            return
        }
        loader.playlist = { id in
            calls.record(id)
            if calls.all.count == 2 { throw Failure() }
            return playlistPage()
        }
        let model = makeModel(loader: loader)
        await model.load()
        guard case .failed = model.state else {
            Issue.record("expected failed")
            return
        }
        model.retry()
        await model.load()
        #expect(trackIds(model) == ["a", "b"])
    }

    @Test func notReadyMakesNoRequest() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { id in
            calls.record(id)
            return playlistPage()
        }
        let model = makeModel(loader: loader)
        model.isReady = false
        await model.load()
        #expect(calls.all.isEmpty)
        model.isReady = true
        await model.load()
        #expect(calls.all == ["VLPL1"])
    }

    @Test func pagingAppendsAndStopsOnARepeatedPage() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a", "b"], next: "t1") }
        loader.moreTracks = { token in token == "t1" ? Page(items: [song("c")], continuation: "t2") : Page(items: [song("c")], continuation: "t3") }
        let model = makeModel(loader: loader)
        await model.load()
        model.loadMore()
        #expect(await waitUntil { content(model)?.paging == .idle && trackIds(model).count == 3 })
        model.loadMore()
        #expect(await waitUntil { content(model)?.paging == .done })
        #expect(trackIds(model) == ["a", "b", "c"])
    }

    @Test func aBurstOfLoadMoreSendsOneRequest() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], next: "t1") }
        loader.moreTracks = { _ in
            calls.record("more")
            try? await Task.sleep(for: .milliseconds(50))
            return Page(items: [song("b")], continuation: nil)
        }
        let model = makeModel(loader: loader)
        await model.load()
        for _ in 0..<10 { model.loadMore() }
        #expect(await waitUntil { content(model)?.paging == .done })
        #expect(calls.all == ["more"])
    }

    @Test func guestPageOneRepeatEndsPaging() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a", "b"], next: "t1") }
        loader.moreTracks = { _ in Page(items: [song("a"), song("b")], continuation: "t2") }
        let model = makeModel(loader: loader)
        await model.load()
        model.loadMore()
        #expect(await waitUntil { content(model)?.paging == .done })
        #expect(trackIds(model) == ["a", "b"])
    }

    @Test func aFailedPageKeepsTheRowsAndRetryAsksForTheSameToken() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], next: "t1") }
        loader.moreTracks = { token in
            calls.record(token)
            if calls.all.count == 1 { throw Failure() }
            return Page(items: [song("b")], continuation: nil)
        }
        let model = makeModel(loader: loader)
        await model.load()
        model.loadMore()
        #expect(await waitUntil { content(model)?.paging == .failed })
        #expect(trackIds(model) == ["a"])
        model.retryMore()
        #expect(await waitUntil { content(model)?.paging == .done })
        #expect(calls.all == ["t1", "t1"])
        #expect(trackIds(model) == ["a", "b"])
    }

    @Test func sectionsLoadOnlyAfterTheLastPage() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], next: "t1", sections: "s1") }
        loader.moreTracks = { _ in Page(items: [], continuation: nil) }
        loader.sections = { token in
            calls.record(token)
            return Page(items: [Shelf(title: "Related", layout: .cards, items: [])], continuation: nil)
        }
        let model = makeModel(loader: loader)
        await model.load()
        model.loadSections()
        #expect(calls.all.isEmpty)
        model.loadMore()
        #expect(await waitUntil { content(model)?.paging == .done })
        model.loadSections()
        model.loadSections()
        #expect(await waitUntil { content(model)?.sections.count == 1 })
        #expect(calls.all == ["s1"])
    }

    @Test func savingSendsTheBareIdOrTheAudioPlaylistAndRevertsOnFailure() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        loader.album = { _ in albumPage() }
        loader.save = { id, saved in
            calls.record("\(id) \(saved)")
            if id == "PL1" { throw Failure() }
        }
        let toasts = ToastCenter()
        let album = makeModel(.album(BrowseTarget(browseId: "MPREb1")), loader: loader, toasts: toasts)
        await album.load()
        album.toggleSaved()
        #expect(content(album)?.isSaved == true)
        let playlist = makeModel(loader: loader, toasts: toasts)
        await playlist.load()
        playlist.toggleSaved()
        #expect(content(playlist)?.isSaved == true)
        #expect(await waitUntil { content(playlist)?.isSaved == false })
        #expect(toasts.message != nil)
        #expect(Set(calls.all) == ["OLAK1 true", "PL1 true"])
        #expect(content(album)?.isSaved == true)
    }

    @Test func guestMutationsMakeNoRequestAndLeaveStateUntouched() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        loader.save = { _, _ in calls.record("save") }
        loader.edit = { _, _ in calls.record("add"); return [] }
        let model = makeModel(loader: loader, signedIn: false)
        await model.load()
        model.toggleSaved()
        model.add(song("z"))
        #expect(content(model)?.isSaved == false)
        #expect(await waitUntil { !calls.all.isEmpty } == false)
    }

    @Test func theLastSaveIntentWinsOverAnOlderFailure() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        loader.save = { _, _ in
            calls.record("save")
            if calls.all.count == 1 {
                try await Task.sleep(for: .milliseconds(50))
                throw Failure()
            }
        }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.toggleSaved()
        model.toggleSaved()
        model.toggleSaved()
        try? await Task.sleep(for: .milliseconds(150))
        #expect(content(model)?.isSaved == true)
        #expect(toasts.message == nil)
    }

    @Test func subscribingUsesTheChannelIdAndRevertsOnFailure() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.artist = { _ in artistPage() }
        loader.subscribe = { id, subscribed in
            calls.record("\(id) \(subscribed)")
            if calls.all.count == 2 { throw Failure() }
        }
        let toasts = ToastCenter()
        let model = makeModel(.artist(browseId: "UCpage"), loader: loader, toasts: toasts)
        await model.load()
        model.toggleSubscribed()
        #expect(content(model)?.isSubscribed == true)
        #expect(await waitUntil { calls.all.count == 1 })
        model.toggleSubscribed()
        #expect(await waitUntil { calls.all.count == 2 && toasts.message != nil })
        #expect(calls.all == ["UCchan true", "UCchan false"])
        #expect(content(model)?.isSubscribed == true)
    }

    @Test func addingASuggestionRemovesItAndToasts() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], sections: "s1", owned: true) }
        loader.sections = { _ in
            Page(items: [Shelf(title: "Suggestions", layout: .list, items: [.track(song("x")), .track(song("y"))])], continuation: nil)
        }
        loader.edit = { id, edits in
            guard case .add(let videoId) = edits[0] else { return [] }
            calls.record("\(id) \(videoId)")
            if videoId == "y" { throw Failure() }
            return [AddedPlaylistRow(videoId: videoId, setVideoId: "s\(videoId)")]
        }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.loadSections()
        #expect(await waitUntil { content(model)?.sections.count == 1 })
        model.add(song("y"))
        #expect(await waitUntil { calls.all.count == 1 && toasts.message != nil })
        #expect(content(model)?.sections[0].items.count == 2)
        model.add(song("x"))
        #expect(await waitUntil { content(model)?.sections[0].items.count == 1 })
        #expect(calls.all == ["VLPL1 y", "VLPL1 x"])
        #expect(trackIds(model) == ["a", "x"])
        #expect(content(model)?.tracks.last?.playlistSetVideoId == "sx")
    }

    @Test func aFailedAddLeavesTracksAndSuggestionUnchanged() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], sections: "s1", owned: true) }
        loader.sections = { _ in
            Page(items: [Shelf(title: "Suggestions", layout: .list, items: [.track(song("x"))])], continuation: nil)
        }
        loader.edit = { _, _ in throw Failure() }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.loadSections()
        #expect(await waitUntil { content(model)?.sections.count == 1 })
        model.add(song("x"))
        #expect(await waitUntil { toasts.message != nil })
        #expect(trackIds(model) == ["a"])
        #expect(content(model)?.sections[0].items.count == 1)
    }

    @Test func aRowAddedFromSuggestionsCanBeRemovedBySetVideoId() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], sections: "s1", owned: true) }
        loader.sections = { _ in
            Page(items: [Shelf(title: "Suggestions", layout: .list, items: [.track(song("x"))])], continuation: nil)
        }
        loader.edit = { _, edits in
            if case .add(let videoId) = edits[0] { return [AddedPlaylistRow(videoId: videoId, setVideoId: "s\(videoId)")] }
            return []
        }
        let model = makeModel(loader: loader, toasts: ToastCenter())
        await model.load()
        model.loadSections()
        #expect(await waitUntil { content(model)?.sections.count == 1 })
        model.add(song("x"))
        #expect(await waitUntil { trackIds(model) == ["a", "x"] })
        model.removeRows(["sx"])
        #expect(trackIds(model) == ["a"])
    }

    @Test func addingADuplicateSuggestionLeavesTheTracks() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a", "x"], sections: "s1", owned: true) }
        loader.sections = { _ in
            Page(items: [Shelf(title: "Suggestions", layout: .list, items: [.track(song("x"))])], continuation: nil)
        }
        loader.edit = { _, _ in [] }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        let key = model.loadKey
        model.loadSections()
        #expect(await waitUntil { content(model)?.sections.count == 1 })
        model.add(song("x"))
        #expect(await waitUntil { toasts.message != nil })
        #expect(content(model)?.sections[0].items.isEmpty == true)
        #expect(trackIds(model) == ["a", "x"])
        #expect(model.loadKey == key)
    }

    @Test func anUnreadableAddResponseReloadsThePage() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], sections: "s1", owned: true) }
        loader.sections = { _ in
            Page(items: [Shelf(title: "Suggestions", layout: .list, items: [.track(song("x"))])], continuation: nil)
        }
        loader.edit = { _, _ in [] }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        let key = model.loadKey
        model.loadSections()
        #expect(await waitUntil { content(model)?.sections.count == 1 })
        model.add(song("x"))
        #expect(await waitUntil { toasts.message != nil })
        #expect(model.loadKey != key)
    }

    @Test func aRowAlreadyLoadedIsNotAppendedTwice() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], sections: "s1", owned: true) }
        loader.sections = { _ in
            Page(items: [Shelf(title: "Suggestions", layout: .list, items: [.track(song("x"))])], continuation: nil)
        }
        loader.edit = { _, _ in [AddedPlaylistRow(videoId: "x", setVideoId: "sx")] }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.loadSections()
        #expect(await waitUntil { content(model)?.sections.count == 1 })
        model.add(song("x"))
        #expect(await waitUntil { trackIds(model) == ["a", "x"] && toasts.message != nil })
        toasts.reset()
        model.add(song("x"))
        #expect(await waitUntil { toasts.message != nil })
        #expect(trackIds(model) == ["a", "x"])
    }

    @Test func cancelInFlightDropsALateResponse() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in
            try await Task.sleep(for: .milliseconds(50))
            return playlistPage()
        }
        let model = makeModel(loader: loader)
        let task = Task { await model.load() }
        try? await Task.sleep(for: .milliseconds(10))
        model.cancelInFlight()
        await task.value
        guard case .loading = model.state else {
            Issue.record("a late response must be dropped")
            return
        }
    }

    @Test func shareURLsFollowThePageKind() async {
        var loader = EntityLoader.stub
        loader.album = { _ in albumPage() }
        loader.artist = { _ in artistPage() }
        loader.playlist = { _ in playlistPage() }
        let album = makeModel(.album(BrowseTarget(browseId: "MPREb1")), loader: loader)
        await album.load()
        #expect(album.shareURL?.absoluteString == "https://music.youtube.com/playlist?list=OLAK1")
        let artist = makeModel(.artist(browseId: "UC1"), loader: loader)
        await artist.load()
        #expect(artist.shareURL?.absoluteString == "https://music.youtube.com/channel/UC1")
        let playlist = makeModel(loader: loader)
        await playlist.load()
        #expect(playlist.shareURL?.absoluteString == "https://music.youtube.com/playlist?list=PL1")
        let liked = makeModel(.playlist(browseId: "VLLM"), loader: loader)
        await liked.load()
        #expect(liked.shareURL == nil)
        loader.album = { _ in albumPage(audio: nil) }
        let bare = makeModel(.album(BrowseTarget(browseId: "MPREb2")), loader: loader)
        await bare.load()
        #expect(bare.shareURL == nil)
    }

    @Test func saveIsHiddenForLikedMusicAndOwnPlaylists() async {
        var loader = EntityLoader.stub
        loader.playlist = { id in playlistPage(owned: id == "VLOWN") }
        let liked = makeModel(.playlist(browseId: "VLLM"), loader: loader)
        await liked.load()
        let own = makeModel(.playlist(browseId: "VLOWN"), loader: loader)
        await own.load()
        let other = makeModel(loader: loader)
        await other.load()
        #expect(!liked.canSave)
        #expect(!own.canSave && own.canAddSuggestions)
        #expect(other.canSave && !other.canAddSuggestions)
    }

    @Test func aPlaylistWithoutAPlayButtonPlaysItsOwnId() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        let model = makeModel(.playlist(browseId: "VLOLAK1"), loader: loader)
        await model.load()
        #expect(model.playTarget == WatchTarget(playlistId: "OLAK1"))
        #expect(model.shuffleTarget == WatchTarget(playlistId: "OLAK1"))
    }

    @Test func storeCachesResetsAndPropagatesReadiness() {
        let store = BrowseStore(
            loader: BrowseLoader(page: { _ in throw Failure() }, more: { _ in throw Failure() }),
            searchLoader: .stub, entityLoader: .stub, libraryLoader: .stub, toasts: ToastCenter(), isSignedIn: { false }, pageId: { nil })
        let route = Route.album(browseId: "MPREb1")
        let model = store.entityModel(for: route)
        #expect(model != nil)
        #expect(store.entityModel(for: route) === model)
        #expect(store.entityModel(for: .history) == nil)
        store.setReady(false)
        #expect(model?.isReady == false)
        store.reset()
        #expect(store.entityModel(for: route) !== model)
    }

    @Test func resetBumpsTheStoreGeneration() {
        let store = BrowseStore(
            loader: BrowseLoader(page: { _ in throw Failure() }, more: { _ in throw Failure() }),
            searchLoader: .stub, entityLoader: .stub, libraryLoader: .stub, toasts: ToastCenter(), isSignedIn: { false }, pageId: { nil })
        let before = store.generation
        store.reset()
        #expect(store.generation == before + 1)
    }

    @Test func aRetiredModelIgnoresLateResultsAndMutations() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in
            try await Task.sleep(for: .milliseconds(50))
            return playlistPage()
        }
        loader.save = { id, _ in calls.record(id) }
        let model = makeModel(loader: loader)
        let task = Task { await model.load() }
        try? await Task.sleep(for: .milliseconds(10))
        model.cancelInFlight()
        await task.value
        await model.load()
        model.toggleSaved()
        model.add(song("z"))
        try? await Task.sleep(for: .milliseconds(80))
        guard case .loading = model.state else {
            Issue.record("a retired model must not load")
            return
        }
        #expect(calls.all.isEmpty)
    }

    @Test func savingAPlaylistReportsTheChangeOnlyAfterSuccess() async {
        let changes = Changes()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        let model = makeModel(loader: loader, onLibraryChange: { changes.record($0) })
        await model.load()
        model.toggleSaved()
        #expect(await waitUntil { changes.all.count == 1 })
        #expect(changes.all == [.playlist(Playlist(browseId: "VLPL1", title: "P"), saved: true)])
    }

    @Test func savingAnAlbumReportsAnAlbumChange() async {
        let changes = Changes()
        var loader = EntityLoader.stub
        loader.album = { _ in albumPage() }
        let model = makeModel(.album(BrowseTarget(browseId: "MPREb1")), loader: loader, onLibraryChange: { changes.record($0) })
        await model.load()
        model.toggleSaved()
        #expect(await waitUntil { changes.all == [.album(browseId: "MPREb1", saved: true)] })
    }

    @Test func aCardChangeWinsOverAnInFlightHeaderToggleFailure() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        loader.save = { _, _ in try? await Task.sleep(for: .milliseconds(50)); throw Failure() }
        let model = makeModel(loader: loader)
        await model.load()
        model.toggleSaved()
        model.libraryChanged(saved: true)
        try? await Task.sleep(for: .milliseconds(200))
        guard case .loaded(let content) = model.state else { Issue.record("expected loaded"); return }
        #expect(content.isSaved)
    }

    @Test func aFailedSaveReportsNothing() async {
        let changes = Changes()
        let toasts = ToastCenter()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        loader.save = { _, _ in throw Failure() }
        let model = makeModel(loader: loader, toasts: toasts, onLibraryChange: { changes.record($0) })
        await model.load()
        model.toggleSaved()
        #expect(await waitUntil { toasts.message != nil })
        #expect(changes.all.isEmpty)
    }

    @Test func aDeletedPlaylistIsNotAvailableAndCannotBeEdited() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        loader.save = { id, _ in calls.record(id) }
        let model = makeModel(loader: loader)
        await model.load()
        model.playlistRemoved(deleted: true)
        guard case .notAvailable = model.state else { Issue.record("expected notAvailable"); return }
        model.toggleSaved()
        model.add(song("z"))
        try? await Task.sleep(for: .milliseconds(30))
        #expect(calls.all.isEmpty)
    }

    @Test func aRemovedPlaylistShowsAsUnsaved() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(saved: true) }
        let model = makeModel(loader: loader)
        await model.load()
        model.playlistRemoved(deleted: false)
        guard case .loaded(let content) = model.state else { Issue.record("expected loaded"); return }
        #expect(!content.isSaved)
    }

    @Test func storeReplacesAndCancelsTheLibraryModelsOnReset() {
        let store = BrowseStore(
            loader: BrowseLoader(page: { _ in throw Failure() }, more: { _ in throw Failure() }),
            searchLoader: .stub, entityLoader: .stub, libraryLoader: .stub, toasts: ToastCenter(), isSignedIn: { false }, pageId: { nil })
        let library = store.library
        let history = store.history
        store.reset()
        #expect(store.library !== library)
        #expect(store.history !== history)
    }

    @Test func storeForwardsAPlaylistSaveAndRemovalToTheSidebarChannel() async {
        var entityLoader = EntityLoader.stub
        entityLoader.playlist = { _ in playlistPage() }
        let store = BrowseStore(
            loader: BrowseLoader(page: { _ in throw Failure() }, more: { _ in throw Failure() }),
            searchLoader: .stub, entityLoader: entityLoader, libraryLoader: .stub, toasts: ToastCenter(),
            isSignedIn: { true }, pageId: { nil })
        let route = Route.playlist(browseId: "VLPL1")
        let model = store.entityModel(for: route)
        await model?.load()
        model?.toggleSaved()
        #expect(await waitUntil { store.lastPlaylistChange?.saved == true })
        let first = store.lastPlaylistChange?.id
        model?.toggleSaved()
        #expect(await waitUntil { store.lastPlaylistChange?.id != first })
        store.playlistRemoved("VLPL1", deleted: true)
        guard case .notAvailable = model?.state else { Issue.record("expected notAvailable"); return }
    }

    enum RejectedAction: CaseIterable {
        case subscribe, addSuggestion, editDetails, removeRows, moveRows, undoRemove, redoRemove, undoMove, undoDetails

        var failingEdit: Int {
            switch self {
            case .redoRemove: 4
            case .undoRemove, .undoMove, .undoDetails: 2
            default: 1
            }
        }

        var failure: LocalizedStringResource {
            switch self {
            case .subscribe: "Couldn't update the subscription"
            case .addSuggestion: "Couldn't add to the playlist"
            case .editDetails, .removeRows, .moveRows: "Couldn't update the playlist"
            case .undoRemove, .undoMove, .undoDetails: "Couldn't undo"
            case .redoRemove: "Couldn't redo"
            }
        }
    }

    @Test(arguments: RejectedAction.allCases, [InnerTubeError.sessionEnded, .unauthorized])
    func aRejectedChangeSpeaksOnlyWhenTheSessionSurvived(action: RejectedAction, error: InnerTubeError) async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b", "c"]) }
        loader.artist = { _ in artistPage() }
        loader.subscribe = { _, _ in
            calls.record("subscribe")
            throw error
        }
        loader.edit = { _, edits in
            calls.record("edit")
            if calls.all.count == action.failingEdit { throw error }
            return edits.compactMap { if case .add(let id) = $0 { AddedPlaylistRow(videoId: id, setVideoId: "n" + id.rawValue) } else { nil } }
        }
        let manager = UndoManager()
        manager.groupsByEvent = false
        let toasts = ToastCenter()
        toasts.attach(manager)
        let model = makeModel(
            action == .subscribe ? .artist(browseId: "UC1") : .playlist(browseId: "VLPL1"), loader: loader, toasts: toasts)
        await model.load()
        var draft = model.editDraft ?? NewPlaylistDraft()
        draft.title = "Renamed"

        switch action {
        case .subscribe: model.toggleSubscribed()
        case .addSuggestion: model.add(song("x"))
        case .editDetails: _ = await model.editDetails(draft)
        case .removeRows: model.removeRows(["sb"])
        case .moveRows: model.moveRows(["sc"], before: "sa")
        case .undoRemove, .redoRemove:
            model.removeRows(["sb"])
            #expect(await waitUntil { toasts.toast?.undo != nil })
            manager.undo()
            if action == .redoRemove {
                #expect(await waitUntil { calls.all.count == 3 && manager.canRedo })
                manager.redo()
            }
        case .undoMove:
            model.moveRows(["sc"], before: "sa")
            #expect(await waitUntil { toasts.toast?.undo != nil })
            manager.undo()
        case .undoDetails:
            _ = await model.editDetails(draft)
            manager.undo()
        }

        #expect(await waitUntil { calls.all.count >= action.failingEdit })
        if error == .sessionEnded {
            // Nothing to wait on for silence: give the failure path time to run.
            try? await Task.sleep(for: .milliseconds(100))
            if action.failingEdit == 1 { #expect(toasts.message == nil) } else { #expect(toasts.message != action.failure) }
        } else {
            #expect(await waitUntil { toasts.message == action.failure })
        }
        if action == .removeRows || action == .moveRows { #expect(await waitUntil { trackIds(model) == ["a", "b", "c"] }) }
        if action == .subscribe { #expect(content(model)?.isSubscribed == false) }
    }

    @Test(arguments: [InnerTubeError.sessionEnded, .unauthorized])
    func aFailedUndoReloadsThePageOnlyWhenTheSessionSurvived(error: InnerTubeError) async {
        let edits = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b"]) }
        loader.edit = { _, _ in
            edits.record("edit")
            if edits.all.count == 2 { throw error }
            return []
        }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.removeRows(["sb"])
        #expect(await waitUntil { toasts.toast?.undo != nil })
        let key = model.loadKey
        toasts.undo()
        #expect(await waitUntil { edits.all.count == 2 })
        try? await Task.sleep(for: .milliseconds(100))
        #expect((model.loadKey == key) == (error == .sessionEnded))
    }

    enum PagingRace: CaseIterable { case allTrackIdsAnswersLate, allTrackIdsFailsLate, scrollAnswersLate, scrollFailsLate }

    @Test(arguments: PagingRace.allCases)
    func aPageAskedForTwiceIsAppliedOnce(race: PagingRace) async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let (scroll, answerScroll) = AsyncStream<Void>.makeStream()
        let (whole, answerWhole) = AsyncStream<Void>.makeStream()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], next: "t1") }
        loader.moreTracks = { token in
            guard token == "t1" else { return Page(items: [song("c")], continuation: nil) }
            let call = calls.withLock { $0 += 1; return $0 }
            for await _ in call == 1 ? scroll : whole {}
            if race == .scrollFailsLate && call == 1 || race == .allTrackIdsFailsLate && call == 2 { throw URLError(.timedOut) }
            return Page(items: [song("b")], continuation: "t2")
        }
        let model = makeModel(loader: loader)
        await model.load()
        model.loadMore()
        while calls.withLock({ $0 }) < 1 { await Task.yield() }
        let all = Task { try await model.allTrackIds() }
        while calls.withLock({ $0 }) < 2 { await Task.yield() }
        let scrollFirst = race == .allTrackIdsAnswersLate || race == .allTrackIdsFailsLate
        if scrollFirst {
            answerScroll.finish()
            #expect(await waitUntil { trackIds(model).count == 2 })
            answerWhole.finish()
        } else {
            answerWhole.finish()
        }
        #expect(try await all.value == RateAllList(ids: ["a", "b", "c"]))
        if !scrollFirst {
            answerScroll.finish()
            try? await Task.sleep(for: .milliseconds(100))
        }
        #expect(trackIds(model) == ["a", "b", "c"])
        #expect(content(model)?.paging == .done)
    }

    @Test func dislikeAllReplacingLikeAllMidPageStillRatesTheWholeList() async {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let (first, answerFirst) = AsyncStream<Void>.makeStream()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], next: "t1") }
        loader.moreTracks = { _ in
            if calls.withLock({ $0 += 1; return $0 }) == 1 {
                for await _ in first {}
                try Task.checkCancellation()
            }
            return Page(items: [song("b")], continuation: nil)
        }
        let model = makeModel(loader: loader)
        await model.load()
        var rated: [String] = []
        var notices: [LibraryNotice] = []
        let library = LibraryService(isSignedIn: { true }, rate: { id, rating in rated.append("\(id.rawValue) \(rating)") })
        library.onNotice = { notices.append($0) }
        library.rateAll(.like) { try await model.allTrackIds() }
        #expect(await waitUntil { calls.withLock { $0 } == 1 })
        library.rateAll(.dislike) { try await model.allTrackIds() }
        #expect(await waitUntil { !notices.isEmpty })
        answerFirst.finish()
        #expect(rated == ["a dislike", "b dislike"])
        #expect(notices == [.ratedAll(.dislike, done: 2, total: 2, shortfall: nil)])
    }
}

@MainActor
private final class Changes {
    private(set) var all: [EntityModel.LibraryChange] = []
    func record(_ change: EntityModel.LibraryChange) { all.append(change) }

    @Test func editDetailsSendsOnlyChangedFieldsAndUndoSendsThePreviousValues() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a"]) }
        loader.edit = { _, edits in calls.record("\(edits)"); return [] }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        var draft = model.editDraft ?? NewPlaylistDraft()
        draft.title = "Renamed"
        draft.privacy = .public
        #expect(await model.editDetails(draft))
        #expect(calls.all == ["[Library.PlaylistEdit.rename(\"Renamed\"), Library.PlaylistEdit.setPrivacy(Catalog.PlaylistPrivacy.public)]"])
        toasts.undo()
        #expect(await waitUntil { calls.all.count == 2 })
        #expect(calls.all[1].contains("rename(\"Mine\")") && calls.all[1].contains("private"))
    }

    @Test func removeRowsIsOptimisticAndRollsBackOnFailure() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b", "c"]) }
        loader.edit = { _, _ in throw Failure() }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.removeRows(["sb"])
        #expect(trackIds(model) == ["a", "c"])
        #expect(await waitUntil { trackIds(model) == ["a", "b", "c"] && toasts.message != nil })
    }

    @Test func removeUndoReAddsThenMovesEachRowBeforeItsSurvivingSuccessor() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b", "c", "d"]) }
        loader.edit = { _, edits in
            calls.record("\(edits)")
            return edits.compactMap { if case .add(let id) = $0 { AddedPlaylistRow(videoId: id, setVideoId: "n" + id.rawValue) } else { nil } }
        }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.removeRows(["sb", "sc"])
        #expect(await waitUntil { toasts.toast?.undo != nil })
        toasts.undo()
        #expect(await waitUntil { calls.all.count == 3 })
        #expect(calls.all[2].contains("move(setVideoId: \"nb\", before: Optional(\"sd\"))"))
        #expect(calls.all[2].contains("move(setVideoId: \"nc\", before: Optional(\"sd\"))"))
        #expect(calls.all[2].range(of: "nb")!.lowerBound < calls.all[2].range(of: "nc")!.lowerBound)
    }

    @Test func redoOfARemovalRemovesTheReAddedRowsByTheirNewIds() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b", "c"]) }
        loader.edit = { _, edits in
            calls.record("\(edits)")
            return edits.compactMap { if case .add(let id) = $0 { AddedPlaylistRow(videoId: id, setVideoId: "n" + id.rawValue) } else { nil } }
        }
        let manager = UndoManager()
        manager.groupsByEvent = false
        let toasts = ToastCenter()
        toasts.attach(manager)
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.removeRows(["sb"])
        #expect(await waitUntil { toasts.toast?.undo != nil })
        #expect(manager.undoActionName == "Remove from Playlist")
        manager.undo()
        #expect(await waitUntil { calls.all.count == 3 })
        #expect(manager.canRedo)
        manager.redo()
        #expect(await waitUntil { calls.all.count == 4 })
        #expect(calls.all[3].contains("remove(videoId: b, setVideoId: \"nb\")"))
        #expect(manager.canUndo)
    }

    @Test func aFailedUndoDropsTheOwnersEntries() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b", "c"]) }
        loader.edit = { _, edits in
            if case .add = edits[0] { throw Failure() }
            return []
        }
        let manager = UndoManager()
        manager.groupsByEvent = false
        let toasts = ToastCenter()
        toasts.attach(manager)
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.removeRows(["sb"])
        #expect(await waitUntil { toasts.toast?.undo != nil })
        manager.undo()
        #expect(await waitUntil { toasts.message == "Couldn't undo" })
        #expect(!manager.canUndo && !manager.canRedo)
    }

    @Test func anEditThatFinishesAfterLeavingThePageOffersNoUndo() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b"]) }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.isOnScreen = false
        model.removeRows(["sb"])
        #expect(await waitUntil { toasts.message != nil })
        #expect(toasts.toast?.undo == nil)
    }

    @Test func undoAfterTheModelIsRetiredSendsNothing() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b"]) }
        loader.edit = { _, edits in calls.record("\(edits)"); return [] }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.removeRows(["sb"])
        #expect(await waitUntil { toasts.toast?.undo != nil })
        model.cancelInFlight()
        toasts.undo()
        for _ in 0..<20 { await Task.yield() }
        #expect(calls.all.count == 1)
    }

    @Test func undoOfADetailsEditAfterTheModelIsRetiredSendsNothing() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a"]) }
        loader.edit = { _, edits in calls.record("\(edits)"); return [] }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        var draft = model.editDraft ?? NewPlaylistDraft()
        draft.title = "Renamed"
        #expect(await model.editDetails(draft))
        model.cancelInFlight()
        toasts.undo()
        for _ in 0..<20 { await Task.yield() }
        #expect(calls.all.count == 1)
    }

    @Test func undoOfAMoveAfterTheModelIsRetiredLeavesTheOrder() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b", "c"]) }
        loader.edit = { _, _ in [] }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.moveRows(["sc"], before: "sa")
        #expect(await waitUntil { toasts.toast?.undo != nil })
        model.cancelInFlight()
        toasts.undo()
        #expect(trackIds(model) == ["c", "a", "b"])
    }

    @Test func moveRowReordersOptimisticallyAndRollsBack() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b", "c"]) }
        loader.edit = { _, _ in throw Failure() }
        let model = makeModel(loader: loader)
        await model.load()
        model.moveRows(["sc"], before: "sa")
        #expect(trackIds(model) == ["c", "a", "b"])
        #expect(await waitUntil { trackIds(model) == ["a", "b", "c"] })
    }

    @Test func aFailedRemoveKeepsARowAddedMeanwhile() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in ownPage(["a", "b"], sections: "s1") }
        loader.sections = { _ in
            Page(items: [Shelf(title: "Suggestions", layout: .list, items: [.track(song("x"))])], continuation: nil)
        }
        loader.edit = { _, edits in
            if case .add(let id) = edits[0] { return [AddedPlaylistRow(videoId: id, setVideoId: "s" + id.rawValue)] }
            try await Task.sleep(for: .milliseconds(100))
            throw Failure()
        }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.loadSections()
        #expect(await waitUntil { content(model)?.sections.count == 1 })
        model.removeRows(["sb"])
        model.add(song("x"))
        #expect(await waitUntil { trackIds(model) == ["a", "x"] })
        #expect(await waitUntil { toasts.message == "Couldn't update the playlist" })
        #expect(trackIds(model) == ["a", "b", "x"])
    }

    @Test func guestOrNonOwnerCannotEdit() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        let model = makeModel(loader: loader)
        await model.load()
        #expect(!model.canEdit)
        model.removeRows(["a"])
        #expect(trackIds(model) == ["a", "b"])
    }

    @Test func allTrackIdsPagesToTheEnd() async throws {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a", "b"], next: "t1") }
        loader.moreTracks = { _ in Page(items: [song("c"), song("a")], continuation: nil) }
        let model = makeModel(loader: loader)
        await model.load()
        #expect(try await model.allTrackIds() == RateAllList(ids: ["a", "b", "c"]))
    }

    @Test func allTrackIdsIsEmptyWhenRetiredWhilePaging() async throws {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a", "b"], next: "t1") }
        var model: EntityModel!
        loader.moreTracks = { _ in
            await MainActor.run { model.cancelInFlight() }
            return Page(items: [song("c")], continuation: nil)
        }
        model = makeModel(loader: loader)
        await model.load()
        #expect(try await model.allTrackIds().ids.isEmpty)
    }

    @Test func allTrackIdsKeepsTheLoadedSongsWhenAPageIsRateLimited() async throws {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a", "b"], next: "t1") }
        loader.moreTracks = { _ in throw InnerTubeError.httpStatus(429) }
        let model = makeModel(loader: loader)
        await model.load()
        #expect(try await model.allTrackIds() == RateAllList(ids: ["a", "b"], isComplete: false))
    }

    @Test func allTrackIdsThrowsWhenTheSessionWasRejected() async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a", "b"], next: "t1") }
        loader.moreTracks = { _ in throw InnerTubeError.unauthorized }
        let model = makeModel(loader: loader)
        await model.load()
        await #expect(throws: InnerTubeError.unauthorized) { try await model.allTrackIds() }
    }

    @Test func allTrackIdsSurvivesAScrollLoadOfTheSamePage() async throws {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let (scroll, answerScroll) = AsyncStream<Void>.makeStream()
        let (whole, answerWhole) = AsyncStream<Void>.makeStream()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], next: "t1") }
        loader.moreTracks = { token in
            guard token == "t1" else { return Page(items: [song("c")], continuation: nil) }
            let call = calls.withLock { $0 += 1; return $0 }
            for await _ in call == 1 ? scroll : whole {}
            return Page(items: [song("b")], continuation: "t2")
        }
        let model = makeModel(loader: loader)
        await model.load()
        model.loadMore()
        while calls.withLock({ $0 }) < 1 { await Task.yield() }
        let all = Task { try await model.allTrackIds() }
        while calls.withLock({ $0 }) < 2 { await Task.yield() }
        answerScroll.finish()
        while trackIds(model).count < 2 { await Task.yield() }
        answerWhole.finish()
        #expect(try await all.value == RateAllList(ids: ["a", "b", "c"]))
    }

    @Test(arguments: [InnerTubeError.sessionEnded, .unauthorized])
    func aRejectedSaveSpeaksOnlyWhenTheSessionSurvived(error: InnerTubeError) async {
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        loader.save = { _, _ in throw error }
        let toasts = ToastCenter()
        let model = makeModel(loader: loader, toasts: toasts)
        await model.load()
        model.toggleSaved()
        for _ in 0..<200 where content(model)?.isSaved == true { await Task.yield() }
        #expect(content(model)?.isSaved == false)
        #expect((toasts.message == nil) == (error == .sessionEnded))
    }

    // MARK: Podcast

    private let podcastKind = EntityModel.Kind.podcast(browseId: "MPSPPLshow")

    @Test func aPodcastLoadsItsEpisodesAndPlaysTheFirstAvailableOne() async {
        var loader = EntityLoader.stub
        loader.podcast = { _ in podcastPage([episode("a", available: false), episode("b"), episode("c")], next: "e1") }
        let model = makeModel(podcastKind, loader: loader)
        await model.load()
        #expect(content(model)?.episodes.map(\.videoId.rawValue) == ["a", "b", "c"])
        #expect(content(model)?.paging == .idle)
        #expect(model.playTarget == WatchTarget(videoId: "b"))
        #expect(model.shuffleTarget == nil)
        #expect(model.isPodcast)
        #expect(model.shareURL == URL(string: "https://music.youtube.com/browse/MPSPPLshow"))
    }

    @Test func aMissingPodcastIsNotAvailable() async {
        var loader = EntityLoader.stub
        loader.podcast = { _ in throw InnerTubeError.notAvailable }
        let model = makeModel(podcastKind, loader: loader)
        await model.load()
        guard case .notAvailable = model.state else {
            Issue.record("expected notAvailable")
            return
        }
    }

    @Test func podcastLoadMoreAppendsTheNextPageWithoutDuplicates() async {
        var loader = EntityLoader.stub
        loader.podcast = { _ in podcastPage([episode("a"), episode("b")], next: "e1") }
        loader.moreEpisodes = { _ in Page(items: [episode("b"), episode("c")], continuation: nil) }
        let model = makeModel(podcastKind, loader: loader)
        await model.load()
        model.loadMore()
        #expect(await waitUntil { content(model)?.paging == .done })
        #expect(content(model)?.episodes.map(\.videoId.rawValue) == ["a", "b", "c"])
    }

    @Test func aStaleContinuationReturningPageOneEndsPodcastPaging() async {
        var loader = EntityLoader.stub
        loader.podcast = { _ in podcastPage([episode("a"), episode("b")], next: "e1") }
        loader.moreEpisodes = { _ in Page(items: [episode("a"), episode("b")], continuation: "e2") }
        let model = makeModel(podcastKind, loader: loader)
        await model.load()
        model.loadMore()
        #expect(await waitUntil { content(model)?.paging == .done })
        #expect(content(model)?.episodes.count == 2)
    }

    @Test func savingAPodcastSavesItsPlaylistAndReportsThePodcastChange() async {
        let changes = Changes()
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.podcast = { _ in podcastPage([episode("a")]) }
        loader.save = { id, saved in calls.record("\(id):\(saved)") }
        let model = makeModel(podcastKind, loader: loader, onLibraryChange: { changes.record($0) })
        await model.load()
        #expect(model.canSave)
        model.toggleSaved()
        #expect(await waitUntil { changes.all == [.podcast] })
        #expect(calls.all == ["PLshow:true"])
    }

    @Test func aGuestCannotSaveAPodcastAndAShowWithoutAPlaylistIdOffersNoSave() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.podcast = { _ in podcastPage([episode("a")]) }
        loader.save = { _, _ in calls.record("save") }
        let guest = makeModel(podcastKind, loader: loader, signedIn: false)
        await guest.load()
        guest.toggleSaved()
        #expect(content(guest)?.isSaved == false)
        #expect(await waitUntil { !calls.all.isEmpty } == false)
        loader.podcast = { _ in podcastPage([episode("a")], playlistId: nil) }
        let unsaveable = makeModel(podcastKind, loader: loader)
        await unsaveable.load()
        #expect(!unsaveable.canSave)
    }

    @Test func loadsAllPagesPlaylistTracksToTheEnd() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], next: "t1") }
        loader.moreTracks = { token in
            calls.record(token)
            return token == "t1" ? Page(items: [song("b")], continuation: "t2") : Page(items: [song("c")], continuation: nil)
        }
        let model = makeModel(loader: loader)
        await model.load()
        model.loadsAll = true
        #expect(await waitUntil { content(model)?.paging == .done })
        #expect(content(model)?.tracks.map(\.title) == ["a", "b", "c"])
        #expect(calls.all == ["t1", "t2"])
    }

    @Test func loadsAllStopsOnFailureAndResumesWhenTheNetworkReturns() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], next: "t1") }
        loader.moreTracks = { _ in
            calls.record("more")
            if calls.all.count == 1 { throw Failure() }
            return Page(items: [song("b")], continuation: nil)
        }
        let model = makeModel(loader: loader)
        await model.load()
        model.loadsAll = true
        #expect(await waitUntil { content(model)?.paging == .failed })
        model.reloadIfFailed()
        #expect(await waitUntil { content(model)?.paging == .done })
        #expect(content(model)?.tracks.map(\.title) == ["a", "b"])
    }

    @Test func clearingLoadsAllRequestsNothingMore() async {
        let calls = Calls()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage(["a"], next: "t1") }
        loader.moreTracks = { token in
            calls.record(token)
            try? await Task.sleep(for: .milliseconds(50))
            return Page(items: [song("b")], continuation: "t2")
        }
        let model = makeModel(loader: loader)
        await model.load()
        model.loadsAll = true
        model.loadsAll = false
        #expect(await waitUntil { content(model)?.paging == .idle && content(model)?.tracks.count == 2 })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(calls.all == ["t1"])
    }
}

/// Each rating request waits until the test answers it.
@MainActor
private final class Ratings {
    private(set) var sent: [String] = []
    private(set) var notices: [LibraryNotice] = []
    private var held: [CheckedContinuation<(any Error)?, Never>] = []
    private(set) lazy var library: LibraryService = {
        let library = LibraryService(isSignedIn: { true }) { id, rating in
            self.sent.append("\(id.rawValue) \(rating)")
            if let error = await withCheckedContinuation({ self.held.append($0) }) { throw error }
        }
        library.onNotice = { self.notices.append($0) }
        return library
    }()

    func waitFor(_ requests: Int) async {
        #expect(await waitUntil { held.count >= requests })
    }

    func answer(_ request: Int, _ error: (any Error)? = nil) async {
        await waitFor(request + 1)
        guard held.indices.contains(request) else { return }
        held[request].resume(returning: error)
        for _ in 0..<50 { await Task.yield() }
    }
}

@MainActor
private func likedPage(_ ids: [String], count: String, next: String?) -> PlaylistPage {
    PlaylistPage(
        header: PageHeader(title: "Liked music", secondSubtitle: count), tracks: Page(items: ids.map(song), continuation: next),
        sectionsContinuation: nil, isOwned: false)
}

@MainActor
private struct LikedMusic {
    let ratings = Ratings()
    let toasts = ToastCenter()
    let manager = UndoManager()
    let model: EntityModel

    init(
        _ ids: [String] = ["a", "b", "c"], count: String = "117 songs • 7+ hours", next: String? = nil,
        more: (@Sendable (String) async throws -> Page<Track>)? = nil
    ) async {
        var loader = EntityLoader.stub
        let page = likedPage(ids, count: count, next: next)
        loader.playlist = { _ in page }
        if let more { loader.moreTracks = more }
        manager.groupsByEvent = false
        toasts.attach(manager)
        model = EntityModel(
            kind: .playlist(browseId: Route.likedMusicBrowseId), loader: loader, isSignedIn: { true }, toasts: toasts,
            library: ratings.library)
        await model.load()
    }

    var library: LibraryService { ratings.library }

    private var visible: EntityModel.Content? {
        if case .loaded(let content) = model.visibleState { content } else { nil }
    }

    var rows: [String] { visible?.tracks.map(\.videoId.rawValue) ?? [] }
    var paging: EntityModel.Paging? { visible?.paging }

    var count: String? {
        guard case .loaded(let content) = model.state, case .playlist(let page) = content.entity else { return nil }
        return model.secondSubtitle(page.header)
    }

    func unlike(_ id: VideoID, request: Int = 0) async {
        library.rate(videoId: id, .indifferent)
        await ratings.answer(request)
    }
}

private func songs(_ count: Int, _ rest: String = " • 7+ hours") -> String { String(localized: "\(count) songs") + rest }

@MainActor
struct LikedMusicRemovalTests {
    @Test(arguments: [Rating.indifferent, .dislike])
    func theRowLeavesBeforeTheServerAnswers(rating: Rating) async {
        let page = await LikedMusic()
        #expect(page.count == "117 songs • 7+ hours")
        page.library.rate(videoId: "b", rating)
        #expect(page.rows == ["a", "c"])
        #expect(page.count == songs(116))
        #expect(page.toasts.message == nil)
        await page.ratings.answer(0)
        #expect(page.rows == ["a", "c"])
        #expect(page.toasts.message == "Removed from Liked music")
        #expect(page.toasts.toast?.undo != nil)
        #expect(page.manager.undoActionName == String(localized: "Remove from Liked Music"))
    }

    @Test func aPageThatIsNotOnScreenDropsTheRowWithoutAToast() async {
        let page = await LikedMusic()
        page.model.isOnScreen = false
        await page.unlike("b")
        #expect(page.rows == ["a", "c"])
        #expect(page.count == songs(116))
        #expect(page.toasts.message == nil)
        #expect(!page.manager.canUndo)
    }

    @Test func aFailedRemovalPutsTheRowAndTheCountBack() async {
        let page = await LikedMusic()
        page.library.rate(videoId: "b", .indifferent)
        #expect(page.rows == ["a", "c"])
        await page.ratings.answer(0, Failure())
        #expect(page.rows == ["a", "b", "c"])
        #expect(page.count == "117 songs • 7+ hours")
        #expect(page.ratings.notices == [.ratingFailed])
        #expect(page.toasts.message == nil)
        #expect(!page.manager.canUndo)
    }

    @Test func onlyTheFailedRemovalComesBack() async {
        let page = await LikedMusic()
        page.library.rate(videoId: "b", .indifferent)
        page.library.rate(videoId: "c", .indifferent)
        #expect(page.rows == ["a"])
        await page.ratings.waitFor(2)
        let failing = page.ratings.sent.firstIndex(of: "b indifferent") ?? 0
        await page.ratings.answer(failing, Failure())
        await page.ratings.answer(1 - failing)
        #expect(page.rows == ["a", "b"])
        #expect(page.count == songs(116))
    }

    @Test func anEndedSessionPutsTheRowBackQuietly() async {
        let page = await LikedMusic()
        page.library.rate(videoId: "b", .indifferent)
        #expect(page.rows == ["a", "c"])
        await page.ratings.answer(0, InnerTubeError.sessionEnded)
        #expect(page.rows == ["a", "b", "c"])
        #expect(page.ratings.notices.isEmpty)
        #expect(page.toasts.message == nil)
    }

    @Test(arguments: [Rating.indifferent, .dislike])
    func undoLikesAgainAndRedoRemovesAgainWithOneEntry(rating: Rating) async {
        let page = await LikedMusic()
        page.library.rate(videoId: "b", rating)
        await page.ratings.answer(0)
        page.manager.undo()
        await page.ratings.answer(1)
        #expect(page.ratings.sent.last == "b like")
        #expect(page.rows == ["a", "b", "c"])
        #expect(page.count == "117 songs • 7+ hours")
        #expect(page.manager.canRedo)
        page.manager.redo()
        #expect(page.rows == ["a", "c"])
        await page.ratings.answer(2)
        #expect(page.ratings.sent.last == "b \(rating)")
        #expect(page.manager.canUndo)
        page.manager.undo()
        #expect(!page.manager.canUndo)
        await page.ratings.answer(3)
    }

    @Test func likingAgainElsewhereBringsTheRowBackOnce() async {
        let page = await LikedMusic()
        await page.unlike("b")
        #expect(page.rows == ["a", "c"])
        page.library.rate(videoId: "b", .like)
        #expect(page.rows == ["a", "b", "c"])
        await page.ratings.answer(1)
        page.manager.undo()
        await page.ratings.answer(2)
        #expect(page.rows == ["a", "b", "c"])
        #expect(page.count == "117 songs • 7+ hours")
    }

    @Test func aFailedUndoRemovesTheRowAgain() async {
        let page = await LikedMusic()
        await page.unlike("b")
        page.manager.undo()
        await page.ratings.waitFor(2)
        #expect(page.rows == ["a", "b", "c"])
        await page.ratings.answer(1, Failure())
        #expect(page.rows == ["a", "c"])
        #expect(page.count == songs(116))
        #expect(page.ratings.notices == [.ratingFailed])
    }

    @Test func aSongLikedElsewhereIsNotAdded() async {
        let page = await LikedMusic()
        await page.unlike("b")
        page.library.rate(videoId: "z", .like)
        await page.ratings.answer(1)
        #expect(page.rows == ["a", "c"])
        #expect(page.count == songs(116))
    }

    @Test(arguments: [
        ("117 songs • 7+ hours", songs(116)), ("1,234 songs • 80+ hours", songs(1233, " • 80+ hours")),
        ("2 songs", songs(1, "")), ("1.2K songs • 80+ hours", nil),
    ])
    func theHeaderCountFollowsTheList(header: String, afterRemoval: String?) async {
        let page = await LikedMusic(count: header)
        #expect(page.count == header)
        await page.unlike("b")
        #expect(page.count == afterRemoval)
        page.library.rate(videoId: "b", .like)
        #expect(page.count == header)
        await page.ratings.answer(1)
    }

    @Test func removingEveryRowLeavesAnEmptyFinishedList() async {
        let page = await LikedMusic(["a", "b"], count: "2 songs")
        await page.unlike("a")
        await page.unlike("b", request: 1)
        #expect(page.rows.isEmpty)
        #expect(page.paging == .done)
    }

    @Test func aSongUnlikedBeforeItsPageLoadsStaysAway() async {
        let page = await LikedMusic(count: "5 songs", next: "t1") { _ in Page(items: [song("d"), song("e")], continuation: nil) }
        await page.unlike("d")
        page.model.loadMore()
        #expect(await waitUntil { page.paging == .done })
        #expect(page.rows == ["a", "b", "c", "e"])
        #expect(page.count == songs(4, ""))
    }

    @Test func aPageOfOnlyRemovedSongsDoesNotEndTheList() async {
        let page = await LikedMusic(count: "5 songs", next: "t1") { token in
            token == "t1" ? Page(items: [song("d")], continuation: "t2") : Page(items: [song("e")], continuation: nil)
        }
        await page.unlike("d")
        page.model.loadMore()
        #expect(await waitUntil { page.paging != .loading })
        #expect(page.paging == .idle)
        #expect(page.rows == ["a", "b", "c"])
        #expect(page.count == songs(4, ""))
    }

    @Test func dislikeAllDropsOnlyTheRatedRowsWithoutUndo() async {
        let page = await LikedMusic()
        let model = page.model
        page.library.rateAll(.dislike) { try await model.allTrackIds() }
        await page.ratings.answer(0)
        await page.ratings.answer(1, Failure())
        await page.ratings.answer(2)
        #expect(page.rows == ["b"])
        #expect(page.toasts.message == nil)
        #expect(!page.manager.canUndo)
    }

    @Test func likeAllSkipsARemovedSong() async throws {
        let page = await LikedMusic()
        await page.unlike("b")
        #expect(try await page.model.allTrackIds() == RateAllList(ids: ["a", "c"]))
    }

    @Test func undoAfterThePageIsRetiredSendsNothing() async {
        let page = await LikedMusic()
        await page.unlike("b")
        #expect(page.toasts.toast?.undo != nil)
        page.model.cancelInFlight()
        page.toasts.undo()
        for _ in 0..<50 { await Task.yield() }
        #expect(page.ratings.sent == ["b indifferent"])
    }

    enum Overlap: CaseIterable { case olderFailsLast, bothFail }

    @Test(arguments: Overlap.allCases)
    func overlappingRatingsKeepTheRowAndTheCountRight(overlap: Overlap) async {
        let page = await LikedMusic()
        page.library.rate(videoId: "b", .indifferent)
        #expect(page.rows == ["a", "c"])
        page.library.rate(videoId: "b", .like)
        await page.ratings.waitFor(2)
        if overlap == .bothFail {
            await page.ratings.answer(0, Failure())
            await page.ratings.answer(1, Failure())
        } else {
            await page.ratings.answer(1)
            await page.ratings.answer(0, Failure())
        }
        #expect(page.rows == ["a", "b", "c"])
        #expect(page.count == "117 songs • 7+ hours")
        #expect(page.toasts.message == nil)
        #expect(!page.manager.canUndo)
    }

    @Test func aFailedReLikeAfterASuccessfulUnlikeRemovesTheRowWithoutUndo() async {
        let page = await LikedMusic()
        page.library.rate(videoId: "b", .indifferent)
        page.library.rate(videoId: "b", .like)
        await page.ratings.answer(0)
        await page.ratings.answer(1, Failure())
        #expect(page.rows == ["a", "c"])
        #expect(page.ratings.notices == [.ratingFailed])
        #expect(page.toasts.message == nil)
        #expect(!page.manager.canUndo)
    }

    @Test func quickUnlikeThenDislikeOffersOneUndoForTheNewerRating() async {
        let page = await LikedMusic()
        page.library.rate(videoId: "b", .indifferent)
        page.library.rate(videoId: "b", .dislike)
        await page.ratings.answer(1)
        await page.ratings.answer(0)
        #expect(page.rows == ["a", "c"])
        #expect(page.toasts.message == "Removed from Liked music")
        page.manager.undo()
        #expect(!page.manager.canUndo)
        await page.ratings.answer(2)
        #expect(page.ratings.sent.last == "b like")
    }

    /// Regression guard: only Liked music hides rows.
    @Test func anOrdinaryPlaylistKeepsAnUnlikedRow() async {
        let ratings = Ratings()
        var loader = EntityLoader.stub
        loader.playlist = { _ in playlistPage() }
        let model = EntityModel(
            kind: .playlist(browseId: "VLPL1"), loader: loader, isSignedIn: { true }, toasts: ToastCenter(),
            library: ratings.library)
        await model.load()
        ratings.library.rate(videoId: "b", .indifferent)
        await ratings.answer(0)
        guard case .loaded(let content) = model.visibleState else {
            Issue.record("not loaded")
            return
        }
        #expect(content.tracks.map(\.videoId.rawValue) == ["a", "b"])
    }
}

private let likedRoute = Route.playlist(browseId: Route.likedMusicBrowseId)

@MainActor
private func likedStore(_ ratings: Ratings, _ toasts: ToastCenter) -> BrowseStore {
    var entities = EntityLoader.stub
    let liked = likedPage(["a", "b", "c"], count: "3 songs", next: nil)
    let ordinary = playlistPage()
    entities.playlist = { $0 == Route.likedMusicBrowseId ? liked : ordinary }
    return BrowseStore(
        loader: BrowseLoader(page: { _ in throw Failure() }, more: { _ in throw Failure() }),
        searchLoader: .stub, entityLoader: entities, libraryLoader: .stub, toasts: toasts, isSignedIn: { true }, pageId: { nil },
        library: ratings.library)
}

@MainActor
private func visibleIds(_ model: EntityModel) -> [String] {
    guard case .loaded(let content) = model.visibleState else { return [] }
    return content.tracks.map(\.videoId.rawValue)
}

@MainActor
private func headerCount(_ model: EntityModel) -> String? {
    guard case .loaded(let content) = model.state, case .playlist(let page) = content.entity else { return nil }
    return model.secondSubtitle(page.header)
}

@MainActor
struct LikedMusicWiringTests {
    @Test func theStoreHandsTheRatingsToTheLikedPageAndAnotherPlaylistLeavesThemThere() async throws {
        let ratings = Ratings()
        let toasts = ToastCenter()
        let store = likedStore(ratings, toasts)
        let liked = try #require(store.entityModel(for: likedRoute))
        await liked.load()
        await store.entityModel(for: .playlist(browseId: "VLPL1"))?.load()
        ratings.library.rate(videoId: "b", .indifferent)
        #expect(visibleIds(liked) == ["a", "c"])
        await ratings.answer(0)
        #expect(toasts.message == "Removed from Liked music")
        #expect(toasts.toast?.undo != nil)
    }

    @Test func thePageReopenedAfterAResetGetsTheUndo() async throws {
        let ratings = Ratings()
        let toasts = ToastCenter()
        let manager = UndoManager()
        manager.groupsByEvent = false
        toasts.attach(manager)
        let store = likedStore(ratings, toasts)
        let old = try #require(store.entityModel(for: likedRoute))
        await old.load()
        store.reset()
        ratings.library.reset()
        toasts.reset()
        let reopened = try #require(store.entityModel(for: likedRoute))
        await reopened.load()
        ratings.library.rate(videoId: "b", .indifferent)
        await ratings.answer(0)
        #expect(visibleIds(reopened) == ["a", "c"])
        #expect(toasts.message == "Removed from Liked music")
        manager.undo()
        await ratings.answer(1)
        #expect(ratings.sent == ["b indifferent", "b like"])
        #expect(visibleIds(reopened) == ["a", "b", "c"])
    }

    // Digits only: the wording and grouping of the rebuilt text follow the Mac's locale.
    @Test(arguments: [
        ("1.234 songs", "1233"), ("1 234 songs", "1233"), ("1\u{00A0}234 songs", "1233"), ("1\u{202F}234 songs", "1233"),
        ("1234 songs", "1233"), ("12,345,678 songs", "12345677"), ("117\u{00A0}пісень • понад 7 годин", "116"), ("1 song", "0"),
        ("1000+ songs", nil), ("7+ hours", nil), ("songs", nil),
    ] as [(String, String?)])
    func theServerCountIsReadInItsOwnFormats(header: String, digits: String?) async {
        let ratings = Ratings()
        var loader = EntityLoader.stub
        let page = likedPage(["a", "b"], count: header, next: nil)
        loader.playlist = { _ in page }
        let model = EntityModel(
            kind: .playlist(browseId: Route.likedMusicBrowseId), loader: loader, isSignedIn: { true }, toasts: ToastCenter(),
            library: ratings.library)
        await model.load()
        ratings.library.rate(videoId: "b", .indifferent)
        let first = headerCount(model)?.components(separatedBy: " • ").first
        #expect(first.map { $0.filter(\.isNumber) } == digits)
        await ratings.answer(0)
    }

    @Test func aReloadWithoutTheSongDoesNotSubtractItTwice() async {
        let ratings = Ratings()
        let calls = Calls()
        var loader = EntityLoader.stub
        let before = likedPage(["a", "b"], count: "117 songs", next: nil)
        let after = likedPage(["a"], count: "116 songs", next: nil)
        loader.playlist = { id in
            calls.record(id)
            return calls.all.count == 1 ? before : after
        }
        let model = EntityModel(
            kind: .playlist(browseId: Route.likedMusicBrowseId), loader: loader, isSignedIn: { true }, toasts: ToastCenter(),
            library: ratings.library)
        await model.load()
        ratings.library.rate(videoId: "b", .indifferent)
        await ratings.answer(0)
        model.retry()
        await model.load()
        #expect(calls.all.count == 2)
        #expect(visibleIds(model) == ["a"])
        #expect(headerCount(model) == "116 songs")
    }

    @Test func loadingEverythingPassesAPageOfHiddenSongsAndListAllSkipsThem() async throws {
        let ratings = Ratings()
        var loader = EntityLoader.stub
        let page = likedPage(["a"], count: "4 songs", next: "t1")
        loader.playlist = { _ in page }
        loader.moreTracks = { token in
            token == "t1" ? Page(items: [song("d")], continuation: "t2") : Page(items: [song("e")], continuation: nil)
        }
        let model = EntityModel(
            kind: .playlist(browseId: Route.likedMusicBrowseId), loader: loader, isSignedIn: { true }, toasts: ToastCenter(),
            library: ratings.library)
        await model.load()
        ratings.library.rate(videoId: "d", .indifferent)
        await ratings.answer(0)
        model.loadsAll = true
        #expect(await waitUntil { if case .loaded(let content) = model.visibleState { content.paging == .done } else { false } })
        #expect(visibleIds(model) == ["a", "e"])
        #expect(try await model.allTrackIds() == RateAllList(ids: ["a", "e"]))
    }
}
