import Catalog
extension PlaylistPage {
    // Both the two-column page (album-like header) and the single-column page (artist Top songs, Videos) are playlists.
    init(playlist json: JSONValue) throws(InnerTubeError) {
        guard json["contents"] != nil else { throw .notAvailable }
        let header: PageHeader
        let blocks: [JSONValue]
        var sectionsContinuation: String?
        if let renderer = json.twoColumnHeader {
            guard let parsed = PageHeader(responsive: renderer) else { throw .unexpectedResponse }
            header = parsed
            blocks = json.twoColumnSections?["contents"]?.array ?? []
            sectionsContinuation = json.twoColumnSections?.nextContinuation
        } else if let title = json["header"]?["musicHeaderRenderer"]?["title"].flatMap(text) {
            header = PageHeader(title: title)
            blocks = json.sectionList?["contents"]?.array ?? []
        } else {
            throw .unexpectedResponse
        }
        let shelf = playlistShelf(blocks)
        self.init(
            header: header,
            tracks: Page(items: parseBlocks(shelf?["contents"]?.array ?? [], ItemParser.playlistRow), continuation: shelf?.nextContinuation),
            sectionsContinuation: sectionsContinuation,
            isOwned: json.twoColumnFirstItem?["musicEditablePlaylistDetailHeaderRenderer"] != nil,
            privacy: json.twoColumnFirstItem?["musicEditablePlaylistDetailHeaderRenderer"]?["editHeader"]?["musicPlaylistEditHeaderRenderer"]?["privacy"]?
                .string.flatMap(PlaylistPrivacy.init(rawValue:)))
    }
}

private func playlistShelf(_ blocks: [JSONValue]) -> JSONValue? {
    blocks.lazy.compactMap { $0["musicPlaylistShelfRenderer"] }.first
}

extension Page where Item == Track {
    init(playlistContinuation json: JSONValue) throws(InnerTubeError) {
        try self.init(playlistContinuation: json, rows: ItemParser.playlistRow)
    }
}

extension Page where Item == Episode {
    /// `VLSE`. No header is required: the page shows its own title. A page without a shelf is empty, not an error.
    init(episodesPlaylist json: JSONValue) throws(InnerTubeError) {
        guard json["contents"] != nil else { throw .notAvailable }
        let blocks = json.twoColumnSections?["contents"]?.array ?? json.sectionList?["contents"]?.array ?? []
        let shelf = playlistShelf(blocks)
        self.init(items: parseBlocks(shelf?["contents"]?.array ?? [], ItemParser.episode), continuation: shelf?.nextContinuation)
    }

    init(episodesContinuation json: JSONValue) throws(InnerTubeError) {
        try self.init(playlistContinuation: json, rows: ItemParser.episode)
    }
}

extension Page {
    init(playlistContinuation json: JSONValue, rows parse: (JSONValue) -> Item?) throws(InnerTubeError) {
        guard let rows = json["onResponseReceivedActions"]?.array?.lazy.compactMap({
            $0["appendContinuationItemsAction"]?["continuationItems"]?.array
        }).first else { throw .unexpectedResponse }
        self.init(items: parseBlocks(rows, parse), continuation: JSONValue.array(rows).nextContinuation)
    }
}
