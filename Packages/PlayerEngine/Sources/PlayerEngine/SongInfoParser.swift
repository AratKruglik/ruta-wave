import Foundation
import Playback
import SharedKernel

extension SongInfo {
    // Rebuilt per call because Regex is not Sendable and songs change rarely. Order matters and each pattern replaces its first match only, as in the original app.
    private static var cleanupPatterns: [Regex<AnyRegexOutput>] { ([
        #"\s*(- topic)$"#,
        #"\s*vevo$"#,
        #"\s*[(|\[]official(.*?)[)|\]]"#,
        #"\s*[(|\[]((lyrics?|visualizer|audio)\s*(video)?)[)|\]]"#,
        #"\s*[(|\[](performance video)[)|\]]"#,
        #"\s*[(|\[](clip official)[)|\]]"#,
        #"\s*[(|\[](video version)[)|\]]"#,
        #"\s*[(|\[](HD|HQ)\s*?(?:audio)?[)|\]]$"#,
        #"\s*[(|\[](live)[)|\]]$"#,
        #"\s*[(|\[]4K\s*?(?:upgrade)?[)|\]]$"#,
    ] as [String]).map { try! Regex($0).ignoresCase() } }

    static func cleanupName(_ name: String) -> String {
        var result = name
        for pattern in cleanupPatterns {
            if let range = result.firstRange(of: pattern) { result.replaceSubrange(range, with: "") }
        }
        return result
    }

    private static let maxNameBytes = 1024

    private struct Response: Decodable {
        struct Details: Decodable {
            let videoId: String
            let title: String
            let author: String
            let lengthSeconds: String?
            let thumbnail: Thumbnails?
            let musicVideoType: String?
        }
        struct Thumbnails: Decodable {
            struct Item: Decodable { let url: String }
            let thumbnails: [Item]
        }
        struct Microformat: Decodable {
            struct Owner: Decodable { let name: String? }
            struct Data: Decodable {
                let urlCanonical: String?
                let pageOwnerDetails: Owner?

                private enum CodingKeys: String, CodingKey { case urlCanonical, pageOwnerDetails }

                /// A type drift in one optional field must not drop the whole song message.
                init(from decoder: any Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    urlCanonical = try? container.decodeIfPresent(String.self, forKey: .urlCanonical)
                    pageOwnerDetails = try? container.decodeIfPresent(Owner.self, forKey: .pageOwnerDetails)
                }
            }
            let microformatDataRenderer: Data?
        }
        let videoDetails: Details
        let microformat: Microformat?
    }

    struct Parsed: Equatable {
        let song: SongInfo
        let artworkWithQuery: URL?
    }

    /// For a podcast episode the page's author is the show; the channel owner is the original app's default artist.
    static func parse(_ data: Data, usePodcastParticipantAsArtist: Bool = false) -> Parsed? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return make(response, usePodcastParticipantAsArtist: usePodcastParticipantAsArtist)
    }

    private static func make(_ response: Response, usePodcastParticipantAsArtist: Bool) -> Parsed? {
        let details = response.videoDetails
        guard let videoId = VideoID(details.videoId), let url = PlayerRules.watchURL(videoId: videoId) else { return nil }
        let original = details.thumbnail?.thumbnails.last
            .flatMap { PlayerRules.artworkURL(from: $0.url) }
        var stripped = original.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        stripped?.query = nil
        var artist = details.author
        if details.musicVideoType == "MUSIC_VIDEO_TYPE_PODCAST_EPISODE", !usePodcastParticipantAsArtist,
           let owner = response.microformat?.microformatDataRenderer?.pageOwnerDetails?.name, !owner.isEmpty {
            artist = owner
        }
        let song = SongInfo(
            videoId: videoId,
            title: cleanupName(String(decoding: details.title.utf8.prefix(maxNameBytes), as: UTF8.self)),
            artist: cleanupName(String(decoding: artist.utf8.prefix(maxNameBytes), as: UTF8.self)),
            album: nil,
            artworkURL: stripped?.url ?? original,
            duration: details.lengthSeconds.flatMap(Double.init).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0,
            elapsed: 0,
            isPaused: false,
            playlistId: playlistId(from: response.microformat?.microformatDataRenderer?.urlCanonical),
            url: url
        )
        return Parsed(song: song, artworkWithQuery: original)
    }

    private static func playlistId(from canonical: String?) -> PlaylistID? {
        guard let canonical, let components = URLComponents(string: canonical) else { return nil }
        let list = components.queryItems?.first { $0.name == "list" }?.value
        return list.flatMap(PlaylistID.init)
    }

    func with(artworkURL: URL?, elapsed: TimeInterval, isPaused: Bool) -> SongInfo {
        SongInfo(videoId: videoId, title: title, artist: artist, album: album, artworkURL: artworkURL,
                 duration: duration, elapsed: elapsed, isPaused: isPaused, playlistId: playlistId, url: url)
    }
}
