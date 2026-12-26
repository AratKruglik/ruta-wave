import Catalog
import SharedKernel
import Testing

private func song(_ title: String, artists: [String] = [], album: String? = nil) -> Track {
    Track(
        videoId: "abcdefghijk", title: title, artists: artists.map { ItemRef(name: $0, browseId: nil) },
        album: album.map { ItemRef(name: $0, browseId: nil) })
}

struct ListFilterTests {
    @Test(arguments: ["", "   ", "\t\n"]) func blankQueryIsInactiveAndMatchesEverything(query: String) {
        let filter = ListFilter(query)
        #expect(!filter.isActive)
        #expect(filter.matches(song("Halo")))
    }

    @Test func ignoresCaseAndDiacritics() {
        let halo = song("Halo", artists: ["Beyoncé"])
        #expect(ListFilter("beyonce").matches(halo))
        #expect(ListFilter("HALO").matches(halo))
    }

    @Test func everyWordMustMatchSomeField() {
        let halo = song("Halo", artists: ["Beyoncé"], album: "I Am... Sasha Fierce")
        #expect(ListFilter("halo beyonce").matches(halo))
        #expect(ListFilter("sasha  halo").matches(halo))
        #expect(!ListFilter("halo adele").matches(halo))
    }

    @Test func ukrainianLettersFoldLikeFinder() {
        #expect(ListFilter("и").matches(song("Йод")))
        #expect(ListFilter("і").matches(song("Їжак")))
    }

    @Test func eachKindMatchesItsOwnFields() {
        let album = MusicItem.album(Album(browseId: "a", title: "Lemonade", artists: [ItemRef(name: "Beyoncé", browseId: nil)]))
        #expect(ListFilter("beyonce").matches(album))
        let playlist = MusicItem.playlist(Playlist(browseId: "p", title: "Road trip", subtitle: "Auto-generated"))
        #expect(ListFilter("road").matches(playlist))
        #expect(!ListFilter("auto").matches(playlist))
        let artist = MusicItem.artist(Artist(browseId: "u", name: "Måneskin"))
        #expect(ListFilter("maneskin").matches(artist))
    }

    @Test func surroundingWhitespaceIsIgnored() {
        #expect(ListFilter("  halo \n").matches(song("Halo")))
    }

    @Test func aQueryNeverMatchesAMissingField() {
        let bare = song("Halo")
        #expect(!ListFilter("beyonce").matches(bare))
        #expect(!ListFilter("fierce").matches(bare))
    }

    @Test func ukrainianLettersFoldBothWays() {
        #expect(ListFilter("й").matches(song("Іди")))
        #expect(ListFilter("ї").matches(song("Ліс")))
    }

    @Test func wordsMayMatchDifferentFieldsOfTheSameRow() {
        let halo = song("Halo", artists: ["Beyoncé"], album: "Lemonade")
        #expect(ListFilter("lemon halo").matches(halo))
        #expect(!ListFilter("lemon adele").matches(halo))
    }

    @Test func linksPodcastsAndEpisodesMatchTheirTitle() {
        let link = MusicItem.link(NavigationLink(title: "Chill", target: .libraryPodcasts))
        let podcast = MusicItem.podcast(Podcast(browseId: "MPSPx", title: "Радіо"))
        let episode = MusicItem.episode(Episode(videoId: VideoID("abcdefghijk"), title: "Pilot"))
        #expect(ListFilter("chi").matches(link))
        #expect(ListFilter("радіо").matches(podcast))
        #expect(ListFilter("pilot").matches(episode))
        #expect(!ListFilter("zzz").matches(episode))
    }
}
