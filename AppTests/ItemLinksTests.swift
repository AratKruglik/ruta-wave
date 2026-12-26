import Catalog
import Testing

struct ItemLinksTests {
    private let artist = ItemRef(name: "Radiohead", browseId: "UC1")

    @Test func subtitlePartsNamingAnArtistBecomeLinks() {
        let album = MusicItem.album(Album(browseId: "MPREb1", title: "OK", subtitle: "Album • Radiohead • 1997", artists: [artist]))
        #expect(album.subtitleRefs == [
            ItemRef(name: "Album", browseId: nil), artist, ItemRef(name: "1997", browseId: nil),
        ])
    }

    @Test func aSubtitleWithNothingToLinkStaysPlain() {
        let unknown = MusicItem.album(Album(browseId: "MPREb1", title: "OK", subtitle: "Album • Various", artists: [artist]))
        let noId = MusicItem.album(Album(
            browseId: "MPREb1", title: "OK", subtitle: "Album • Radiohead", artists: [ItemRef(name: "Radiohead", browseId: nil)]))
        let playlist = MusicItem.playlist(Playlist(browseId: "VL1", title: "P", subtitle: "Playlist • Radiohead"))
        #expect(unknown.subtitleRefs == nil)
        #expect(noId.subtitleRefs == nil)
        #expect(playlist.subtitleRefs == nil)
    }
}
