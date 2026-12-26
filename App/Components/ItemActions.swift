import Catalog
import Foundation
import SharedKernel

extension MusicItem {
    var canPlay: Bool {
        switch self {
        case .track, .album, .playlist, .podcast, .episode: true
        case .artist, .link: false
        }
    }

    /// Nil when the item has no public page (Liked music, a link, an album without an audio playlist).
    var shareURL: URL? {
        var components = URLComponents(string: "https://music.youtube.com")
        switch self {
        case .track(let song):
            components?.path = "/watch"
            components?.queryItems = [URLQueryItem(name: "v", value: song.videoId.rawValue)]
        case .album(let album):
            guard let id = album.playTarget?.playlistId else { return nil }
            components?.path = "/playlist"
            components?.queryItems = [URLQueryItem(name: "list", value: id.rawValue)]
        case .playlist(let playlist):
            return PlaylistLink.shareURL(browseId: playlist.browseId)
        case .artist(let artist):
            components?.path = "/channel/" + artist.browseId
        case .podcast(let podcast):
            components?.path = "/browse/" + podcast.browseId
        case .episode(let episode):
            components?.path = "/watch"
            components?.queryItems = [URLQueryItem(name: "v", value: episode.videoId.rawValue)]
        case .link:
            return nil
        }
        return components?.url
    }
}

enum ItemPlace: Equatable {
    case plain, ownPlaylistRow, historyRow, queueRow, playerBar
    /// `nil` while the owner is unknown.
    case sidebarPlaylist(owned: Bool?)
    case entityHeader(isOwned: Bool, isFiltered: Bool = false)
}

enum ItemAction: Equatable {
    case play, playNext, addToQueue, startRadio, shuffle, open
    case addToPlaylist, goToAlbum, goToArtist, like, copyLink, share
    case removeFromPlaylist, removeFromHistory, removeFromQueue
    case edit, likeAll, dislikeAll
    case saveToLibrary, removeFromLibrary

    /// A guest sees these, and using one shows the sign-in prompt.
    var requiresAccount: Bool {
        switch self {
        case .addToPlaylist, .like, .removeFromPlaylist, .removeFromHistory, .edit, .likeAll, .dislikeAll,
            .saveToLibrary, .removeFromLibrary: true
        default: false
        }
    }
}

enum ItemPopover: Equatable {
    case signIn(reason: String)
    case addToPlaylist(videoIds: [VideoID])
}

/// What a card's library toggle offers; nil means the card has none.
enum LibraryToggle: Equatable {
    case save, remove
}

enum ItemActions {
    /// Whether the list that owns the menu, not `ItemMenu`, carries the action out. Play next is the list's only at a queue row.
    static func handledByHost(_ action: ItemAction, at place: ItemPlace) -> Bool {
        switch action {
        case .removeFromPlaylist, .removeFromHistory, .removeFromQueue, .edit, .likeAll, .dislikeAll: true
        case .playNext: place == .queueRow
        default: false
        }
    }

    /// - Parameters:
    ///   - saved: whether the item is in the user's library.
    ///   - owned: a playlist's ownership, `nil` while unknown. An album has none.
    static func libraryToggle(for item: MusicItem, saved: Bool, owned: Bool?) -> LibraryToggle? {
        switch item {
        case .album(let album):
            guard album.playTarget?.playlistId != nil else { return nil }
            return saved ? .remove : .save
        case .playlist(let playlist):
            let id = playlist.browseId
            if id == Route.likedMusicBrowseId || id.hasPrefix("VLSE") || owned == true { return nil }
            if id.hasPrefix("RD") || (id.hasPrefix("VLRD") && !id.hasPrefix("VLRDCLAK")) { return nil }
            guard saved else { return .save }
            return owned == false ? .remove : nil
        default:
            return nil
        }
    }

    static func actions(for item: MusicItem, at place: ItemPlace, library: LibraryToggle? = nil) -> [ItemAction] {
        var result: [ItemAction]
        switch item {
        case .track(let song): result = songActions(song, at: place)
        case .album, .playlist: result = collectionActions(item, at: place, library: library)
        case .artist: result = [.open, .shuffle, .startRadio]
        case .link: result = [.open]
        case .podcast: result = [.open, .play]
        case .episode(let episode): result = episode.isAvailable ? [.play] : []
        }
        if item.shareURL != nil {
            if case .entityHeader = place { result += [.share] } else { result += [.copyLink, .share] }
        }
        return result
    }

    private static func songActions(_ song: Track, at place: ItemPlace) -> [ItemAction] {
        var result: [ItemAction] = []
        let canQueue = song.isAvailable
        switch place {
        case .queueRow:
            if canQueue { result += [.playNext] }
            result += [.removeFromQueue]
            if canQueue { result += [.addToPlaylist] }
        case .playerBar:
            result += [.startRadio, .addToPlaylist]
        default:
            if canQueue { result += [.play, .startRadio, .playNext, .addToQueue, .addToPlaylist] }
            if place == .ownPlaylistRow { result += [.removeFromPlaylist] }
            if place == .historyRow { result += [.removeFromHistory] }
        }
        if song.album?.browseId != nil { result += [.goToAlbum] }
        if !song.navigableArtists.isEmpty { result += [.goToArtist] }
        if place == .queueRow { result += [.like] }
        return result
    }

    private static func collectionActions(_ item: MusicItem, at place: ItemPlace, library: LibraryToggle?) -> [ItemAction] {
        switch place {
        case .entityHeader(let isOwned, let isFiltered):
            [.playNext, .addToQueue] + (isFiltered ? [] : [.likeAll, .dislikeAll]) + (isOwned ? [.edit] : [])
        case .sidebarPlaylist:
            [.play, .shuffle, .playNext, .addToQueue]
        default:
            [.open, .play, .startRadio, .playNext, .addToQueue] + (library.map { [$0 == .save ? .saveToLibrary : .removeFromLibrary] } ?? [])
        }
    }
}

extension Track {
    /// Artists that have a page, one per `browseId`, in the order the track lists them.
    var navigableArtists: [ItemRef] {
        var seen = Set<String>()
        return artists.filter { artist in
            guard let id = artist.browseId else { return false }
            return seen.insert(id).inserted
        }
    }
}
