import Catalog
import SharedKernel

extension PodcastPage {
    // The show page has no play button; a guest gets no description. The author links to the channel when the strapline run does. Save is the same `likeEndpoint` as a playlist's, on the bare `PL…` id.
    init(podcast json: JSONValue) throws(InnerTubeError) {
        guard json["contents"] != nil else { throw .notAvailable }
        guard let renderer = json.twoColumnHeader, let parsed = PageHeader(responsive: renderer) else { throw .unexpectedResponse }
        let author = renderer["straplineTextOne"].flatMap(text)
        let authorId = renderer["straplineTextOne"]?["runs"]?[0]?["navigationEndpoint"]?["browseEndpoint"]?["browseId"]?.string.flatMap { $0.hasPrefix("UC") ? ChannelID($0)?.rawValue : nil }
        let header = PageHeader(
            title: parsed.title, subtitle: parsed.subtitle, secondSubtitle: parsed.secondSubtitle, description: parsed.description,
            thumbnailURL: parsed.thumbnailURL, artists: author.map { [ItemRef(name: $0, browseId: authorId)] } ?? [], isSaved: parsed.isSaved)
        let shelf = json.twoColumnSections?["contents"]?.array?.lazy.compactMap { $0["musicShelfRenderer"] }.first
        if shelf == nil { parserLog.notice("Show page without an episode shelf") }
        let saveEndpoints = (renderer["buttons"]?.array ?? []).flatMap { $0["menuRenderer"]?["items"]?.array ?? [] }
            .compactMap { $0["toggleMenuServiceItemRenderer"]?["toggledServiceEndpoint"]?["likeEndpoint"]?["target"]?["playlistId"]?.string }
        let playlistId = saveEndpoints.lazy.compactMap(PlaylistID.init).first
        if playlistId == nil { parserLog.notice("Show header without a save target") }
        self.init(
            header: header, playlistId: playlistId,
            episodes: Page(items: parseBlocks(shelf?["contents"]?.array ?? [], ItemParser.episode), continuation: shelf?.nextContinuation))
    }
}

extension Page where Item == Episode {
    init(podcastContinuation json: JSONValue) throws(InnerTubeError) {
        guard let shelf = json["continuationContents"]?["musicShelfContinuation"] else { throw .unexpectedResponse }
        self.init(items: parseBlocks(shelf["contents"]?.array ?? [], ItemParser.episode), continuation: shelf.nextContinuation)
    }
}
