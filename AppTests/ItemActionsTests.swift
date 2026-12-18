import Catalog
import Testing

private let song = Track(
    videoId: "v1", title: "T", artists: [ItemRef(name: "A", browseId: "UC1")], album: ItemRef(name: "Al", browseId: "MPREb1"))
private let album = Album(browseId: "MPREb1", title: "Al", playTarget: WatchTarget(playlistId: "OLAK1"))
private let playlist = Playlist(browseId: "VLPL1", title: "P")
private let artist = Artist(browseId: "UC1", name: "A")

struct ItemActionsTests {
    @Test func plainSongHasTheFullQueueAndNavigationSet() {
        let actions = ItemActions.actions(for: .track(song), at: .plain)
        #expect(actions == [.play, .startRadio, .playNext, .addToQueue, .addToPlaylist, .goToAlbum, .goToArtist, .copyLink, .share])
    }

    @Test(arguments: [
        ([], []),
        ([ItemRef(name: "X", browseId: nil)], []),
        ([ItemRef(name: "A", browseId: "UC_A"), ItemRef(name: "B", browseId: "UC_B")], ["A", "B"]),
        ([ItemRef(name: "A", browseId: "UC_A"), ItemRef(name: "B", browseId: "UC_B"), ItemRef(name: "A", browseId: "UC_A")], ["A", "B"]),
        ([ItemRef(name: "A", browseId: "UC_A"), ItemRef(name: "A feat.", browseId: "UC_A")], ["A"]),
        ([ItemRef(name: "A", browseId: "UC_A"), ItemRef(name: "X", browseId: nil)], ["A"]),
    ] as [([ItemRef], [String])])
    func navigableArtistsKeepOnePerPageInOrder(artists: [ItemRef], names: [String]) {
        let track = Track(videoId: "v3", title: "T", artists: artists)
        #expect(track.navigableArtists.map(\.name) == names)
        #expect(ItemActions.actions(for: .track(track), at: .plain).contains(.goToArtist) == !names.isEmpty)
    }

    @Test func artistHasNoQueueActions() {
        let actions = ItemActions.actions(for: .artist(artist), at: .plain)
        #expect(!actions.contains(.playNext) && !actions.contains(.addToQueue))
        #expect(actions.contains(.shuffle))
    }

    @Test func removalsFollowThePlace() {
        #expect(ItemActions.actions(for: .track(song), at: .ownPlaylistRow).contains(.removeFromPlaylist))
        #expect(ItemActions.actions(for: .track(song), at: .historyRow).contains(.removeFromHistory))
        #expect(ItemActions.actions(for: .track(song), at: .queueRow).contains(.removeFromQueue))
        #expect(!ItemActions.actions(for: .track(song), at: .plain).contains(.removeFromPlaylist))
    }

    @Test func unavailableSongHasNoQueueActions() {
        let gone = Track(videoId: "v2", title: "T", isAvailable: false)
        let actions = ItemActions.actions(for: .track(gone), at: .plain)
        #expect(!actions.contains(.play) && !actions.contains(.playNext) && !actions.contains(.addToPlaylist))
    }

    @Test func entityHeaderOffersEditOnlyToTheOwner() {
        #expect(ItemActions.actions(for: .playlist(playlist), at: .entityHeader(isOwned: true)).contains(.edit))
        let guestView = ItemActions.actions(for: .playlist(playlist), at: .entityHeader(isOwned: false))
        #expect(!guestView.contains(.edit) && guestView.contains(.likeAll))
    }

    @Test func entityHeaderHidesBulkRatingWhileFiltered() {
        let actions = ItemActions.actions(for: .playlist(playlist), at: .entityHeader(isOwned: true, isFiltered: true))
        #expect(!actions.contains(.likeAll) && !actions.contains(.dislikeAll))
        #expect(actions.contains(.playNext) && actions.contains(.addToQueue) && actions.contains(.edit))
    }

    @Test func accountActionsAreFlagged() {
        #expect(ItemAction.addToPlaylist.requiresAccount && ItemAction.likeAll.requiresAccount)
        #expect(!ItemAction.playNext.requiresAccount && !ItemAction.addToQueue.requiresAccount)
    }

    @Test func shareURLs() {
        #expect(MusicItem.track(song).shareURL?.absoluteString == "https://music.youtube.com/watch?v=v1")
        #expect(MusicItem.album(album).shareURL?.absoluteString == "https://music.youtube.com/playlist?list=OLAK1")
        #expect(MusicItem.playlist(playlist).shareURL?.absoluteString == "https://music.youtube.com/playlist?list=PL1")
        #expect(MusicItem.artist(artist).shareURL?.absoluteString == "https://music.youtube.com/channel/UC1")
        #expect(MusicItem.playlist(Playlist(browseId: Route.likedMusicBrowseId, title: "L")).shareURL == nil)
    }

    @Test func playNextBelongsToTheHostOnlyInTheQueue() {
        #expect(ItemActions.handledByHost(.playNext, at: .queueRow))
        for place in [ItemPlace.plain, .ownPlaylistRow, .historyRow, .playerBar, .entityHeader(isOwned: true)] {
            #expect(!ItemActions.handledByHost(.playNext, at: place))
        }
        #expect(ItemActions.handledByHost(.removeFromHistory, at: .historyRow))
        #expect(!ItemActions.handledByHost(.play, at: .plain))
    }

    @Test func podcastsAndEpisodesOfferOnlyPlayAndSharing() {
        let show = MusicItem.podcast(Podcast(browseId: "MPSPPLx", title: "S"))
        #expect(ItemActions.actions(for: show, at: .plain) == [.open, .play, .copyLink, .share])
        let episode = MusicItem.episode(Episode(videoId: "e1", title: "E"))
        #expect(ItemActions.actions(for: episode, at: .plain) == [.play, .copyLink, .share])
        let gone = MusicItem.episode(Episode(videoId: "e2", title: "E", isAvailable: false))
        #expect(ItemActions.actions(for: gone, at: .plain) == [.copyLink, .share])
        #expect(show.shareURL?.absoluteString == "https://music.youtube.com/browse/MPSPPLx")
        #expect(episode.shareURL?.absoluteString == "https://music.youtube.com/watch?v=e1")
    }

    @Test func albumToggleFollowsSavedStateAndNeedsAnAudioPlaylist() {
        let item = MusicItem.album(album)
        #expect(ItemActions.libraryToggle(for: item, saved: false, owned: nil) == .save)
        #expect(ItemActions.libraryToggle(for: item, saved: true, owned: nil) == .remove)
        let bare = MusicItem.album(Album(browseId: "MPREb2", title: "B"))
        #expect(ItemActions.libraryToggle(for: bare, saved: false, owned: nil) == nil)
    }

    @Test func playlistToggleNeedsKnownOwnershipToRemove() {
        let item = MusicItem.playlist(playlist)
        #expect(ItemActions.libraryToggle(for: item, saved: false, owned: nil) == .save)
        #expect(ItemActions.libraryToggle(for: item, saved: true, owned: false) == .remove)
        #expect(ItemActions.libraryToggle(for: item, saved: true, owned: nil) == nil)
        #expect(ItemActions.libraryToggle(for: item, saved: true, owned: true) == nil)
        #expect(ItemActions.libraryToggle(for: item, saved: false, owned: true) == nil)
    }

    @Test(arguments: ["VLLM", "RDAMPL1", "VLRDEM1", "VLSE", "VLSE1"])
    func playlistsWithoutALibraryEntryHaveNoToggle(browseId: String) {
        let item = MusicItem.playlist(Playlist(browseId: browseId, title: "X"))
        #expect(ItemActions.libraryToggle(for: item, saved: false, owned: false) == nil)
    }

    @Test func editorialRadioPlaylistsCanBeSaved() {
        let item = MusicItem.playlist(Playlist(browseId: "VLRDCLAK5uy_x", title: "X"))
        #expect(ItemActions.libraryToggle(for: item, saved: false, owned: false) == .save)
    }

    @Test func otherItemsHaveNoLibraryToggle() {
        #expect(ItemActions.libraryToggle(for: .track(song), saved: false, owned: nil) == nil)
        #expect(ItemActions.libraryToggle(for: .artist(artist), saved: false, owned: nil) == nil)
    }

    @Test func theToggleJoinsCollectionCardsOnly() {
        #expect(ItemActions.actions(for: .album(album), at: .plain, library: .save).contains(.saveToLibrary))
        #expect(ItemActions.actions(for: .playlist(playlist), at: .plain, library: .remove).contains(.removeFromLibrary))
        #expect(!ItemActions.actions(for: .album(album), at: .plain).contains(.saveToLibrary))
        #expect(!ItemActions.actions(for: .album(album), at: .entityHeader(isOwned: false), library: .save).contains(.saveToLibrary))
        #expect(!ItemActions.actions(for: .track(song), at: .plain, library: .save).contains(.saveToLibrary))
        #expect(ItemAction.saveToLibrary.requiresAccount && ItemAction.removeFromLibrary.requiresAccount)
        #expect(!ItemActions.handledByHost(.saveToLibrary, at: .plain))
    }
}
