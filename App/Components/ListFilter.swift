import Catalog
import Foundation

/// The match rule of the Library, playlist and album filter fields. Every word of the query must be found in some field.
struct ListFilter {
    private let words: [String]

    init(_ query: String) {
        words = query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    var isActive: Bool { !words.isEmpty }

    func matches(_ song: Track) -> Bool {
        matches(fields: [song.title] + song.artists.map(\.name) + [song.album?.name])
    }

    func matches(_ item: MusicItem) -> Bool {
        switch item {
        case .track(let song): matches(song)
        case .album(let album): matches(fields: [album.title] + album.artists.map(\.name))
        case .playlist(let playlist): matches(fields: [playlist.title])
        case .artist(let artist): matches(fields: [artist.name])
        case .link(let link): matches(fields: [link.title])
        case .podcast(let podcast): matches(fields: [podcast.title])
        case .episode(let episode): matches(fields: [episode.title])
        }
    }

    private func matches(fields: [String?]) -> Bool {
        let present = fields.compactMap { $0 }
        return words.allSatisfy { word in
            present.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
