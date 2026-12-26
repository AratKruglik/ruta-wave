import Catalog

extension MusicItem {
    var cardSubtitle: String? {
        switch self {
        case .track(let song): song.subtitle
        case .album(let album): album.subtitle
        case .artist(let artist): artist.subtitle
        case .playlist(let playlist): playlist.subtitle
        case .link: nil
        case .podcast(let podcast): podcast.subtitle
        case .episode(let episode): episode.subtitle
        }
    }

    static let subtitleSeparator = " • "

    /// The subtitle split into its parts, the parts that name the item's artist, album or show made links.
    /// Nil when no part can link, so the caller keeps the plain, wrapping text.
    var subtitleRefs: [ItemRef]? {
        guard let subtitle = cardSubtitle else { return nil }
        let known = linkableRefs.filter { $0.browseId != nil }
        guard !known.isEmpty else { return nil }
        let parts = subtitle.components(separatedBy: Self.subtitleSeparator).map { part in
            known.first { $0.name == part } ?? ItemRef(name: part, browseId: nil)
        }
        return parts.contains { $0.browseId != nil } ? parts : nil
    }

    private var linkableRefs: [ItemRef] {
        switch self {
        case .track(let song): song.artists + [song.album].compactMap { $0 }
        case .album(let album): album.artists
        case .episode(let episode): [episode.podcast].compactMap { $0 }
        case .artist, .playlist, .link, .podcast: []
        }
    }
}
