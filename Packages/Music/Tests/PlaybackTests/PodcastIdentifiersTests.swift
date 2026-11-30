import Catalog
import SharedKernel
import Testing

struct PodcastIdentifiersTests {
    @Test func showBrowseIdMapsToItsBarePlaylistId() {
        #expect(Podcast(browseId: "MPSPPLabc", title: "Show").playlistId?.rawValue == "PLabc")
    }

    @Test func nonShowBrowseIdHasNoPlaylistId() {
        #expect(Podcast(browseId: "MPREb_x", title: "Album").playlistId == nil)
    }

    @Test func episodeBrowseIdMapsToItsVideoId() {
        #expect(Episode.videoId(fromBrowseId: "MPEDdQw4w9WgXcQ")?.rawValue == "dQw4w9WgXcQ")
    }

    @Test func otherBrowseIdsAreNotEpisodes() {
        #expect(Episode.videoId(fromBrowseId: "MPSPPLabc") == nil)
        #expect(Episode.videoId(fromBrowseId: "dQw4w9WgXcQ") == nil)
    }
}
