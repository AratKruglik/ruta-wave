import Catalog
import Foundation

enum SidebarSection: CaseIterable, Hashable, Sendable, Codable {
    case home, explore, library, podcasts

    var title: LocalizedStringResource {
        switch self {
        case .home: "Home"
        case .explore: "Explore"
        case .library: "Library"
        case .podcasts: "Podcasts"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .explore: "safari"
        case .library: "books.vertical"
        case .podcasts: "mic"
        }
    }

    /// The value stored as the `startingPage` preference.
    var preference: String {
        switch self {
        case .home: "home"
        case .explore: "explore"
        case .library: "library"
        case .podcasts: "podcasts"
        }
    }

    init?(preference: String?) {
        guard let section = Self.allCases.first(where: { $0.preference == preference }) else { return nil }
        self = section
    }

    var shortcutDigit: Character {
        switch self {
        case .home: "1"
        case .explore: "2"
        case .library: "3"
        case .podcasts: "4"
        }
    }

    var requiresAccount: Bool { self == .library || self == .podcasts }
}

enum ExploreRoute: Hashable, Sendable, Codable {
    case newReleases, charts, moods
    case mood(params: String)
}

enum Route: Hashable, Sendable, Codable {
    case explore(ExploreRoute)
    case library(section: String?)
    case search(query: String, filter: String?)
    case album(browseId: String, params: String? = nil)
    case artist(channelId: String)
    case playlist(browseId: String)
    case podcast(browseId: String)
    case more(browseId: String, params: String?)
    case history

    static let likedMusicBrowseId = "VLLM"

    /// Dropped on sign-out; every playlist counts because an unlisted one loads for anyone holding its ID,
    /// and a search carries the account's own results.
    var requiresAccount: Bool {
        switch self {
        case .library, .history, .playlist, .more, .search: true
        default: false
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .explore(.newReleases): "New releases"
        case .explore(.charts): "Charts"
        case .explore(.moods), .explore(.mood): "Moods & genres"
        case .library: "Library"
        case .search: "Search"
        case .album: "Album"
        case .artist: "Artist"
        case .playlist: "Playlist"
        case .podcast: "Podcast"
        case .more: "More"
        case .history: "History"
        }
    }
}
