import AppKit
import Catalog
import SharedKernel
import SwiftUI

@MainActor
func activate(_ item: MusicItem, navigation: NavigationModel, nowPlaying: NowPlayingModel) {
    if let route = item.route {
        navigation.push(route)
    } else {
        nowPlaying.play(item)
    }
}

extension ItemAction {
    var title: LocalizedStringKey {
        switch self {
        case .play: "Play"
        case .playNext: "Play next"
        case .addToQueue: "Add to queue"
        case .startRadio: "Start radio"
        case .shuffle: "Shuffle"
        case .open: "Open"
        case .addToPlaylist: "Add to playlist…"
        case .goToAlbum: "Go to album"
        case .goToArtist: "Go to artist"
        case .like: "Like"
        case .copyLink: "Copy link"
        case .share: "Share"
        case .removeFromPlaylist: "Remove from playlist"
        case .removeFromHistory: "Remove from history"
        case .removeFromQueue: "Remove from queue"
        case .edit: "Edit playlist…"
        case .likeAll: "Like all"
        case .dislikeAll: "Dislike all"
        case .saveToLibrary: "Save to library"
        case .removeFromLibrary: "Remove from library"
        }
    }

    var signInReason: String {
        switch self {
        case .like, .likeAll: String(localized: "Sign in to like songs")
        case .dislikeAll: String(localized: "Sign in to dislike songs")
        case .edit, .removeFromPlaylist: String(localized: "Sign in to edit playlists")
        case .removeFromHistory: String(localized: "Sign in to manage your history")
        case .saveToLibrary, .removeFromLibrary: String(localized: "Sign in to save to your library")
        default: String(localized: "Sign in to add songs to playlists")
        }
    }
}

/// The one menu body behind every context menu and ⋮ button. The host owns `popover` and shows it with `.itemPopover`.
struct ItemMenu: View {
    let item: MusicItem
    var place: ItemPlace = .plain
    @Binding var popover: ItemPopover?
    /// Handles the actions only the host can do (removals, editing, whole-list rating, queue positions). Others run here.
    var onHostAction: ((ItemAction) -> Void)?
    /// Rows the "Add to playlist…" action applies to; the item's own song when `nil`.
    var videoIds: [VideoID]?

    @Environment(NavigationModel.self) private var navigation
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(ToastCenter.self) private var toasts
    @Environment(BrowseStore.self) private var store: BrowseStore?
    @Environment(SidebarModel.self) private var sidebar: SidebarModel?

    var body: some View {
        ForEach(ItemActions.actions(for: item, at: place, library: libraryToggle), id: \.self) { action in
            if action == .share, let url = item.shareURL {
                ShareLink(item: url)
            } else if action == .goToArtist, case .track(let song) = item, song.navigableArtists.count > 1 {
                Menu(action.title) {
                    ForEach(song.navigableArtists, id: \.browseId) { artist in
                        Button { open(artist) } label: { Text(verbatim: artist.name) }
                    }
                }
            } else {
                Button(action.title, role: action.isDestructive ? .destructive : nil) { perform(action) }
                    .disabled(action.changesQueue && !nowPlaying.canEditQueue)
            }
        }
    }

    /// Nil without the models that know the library, as in previews.
    private var libraryToggle: LibraryToggle? {
        guard place == .plain, let store, let sidebar else { return nil }
        switch item {
        case .playlist(let playlist):
            return ItemActions.libraryToggle(
                for: item, saved: sidebar.lists(playlist.browseId), owned: sidebar.ownership(of: playlist.browseId))
        case .album(let album):
            let saved = store.albumOverrides[album.browseId] ?? store.library.contains(albumBrowseId: album.browseId)
            return ItemActions.libraryToggle(for: item, saved: saved, owned: nil)
        default:
            return nil
        }
    }

    private func perform(_ action: ItemAction) {
        if action.requiresAccount, !nowPlaying.isSignedIn {
            popover = .signIn(reason: action.signInReason)
            return
        }
        if ItemActions.handledByHost(action, at: place) {
            onHostAction?(action)
            return
        }
        switch action {
        case .play: nowPlaying.play(item)
        case .playNext: nowPlaying.enqueue(item, playNext: true)
        case .addToQueue: nowPlaying.enqueue(item, playNext: false)
        case .startRadio: nowPlaying.startRadio(item)
        case .shuffle: nowPlaying.shuffle(item)
        case .open: if let route = item.route { navigation.push(route) }
        case .addToPlaylist: popover = .addToPlaylist(videoIds: videoIds ?? songIds)
        case .goToAlbum: if case .track(let song) = item, let id = song.album?.browseId { navigation.push(.album(browseId: id)) }
        case .goToArtist:
            if case .track(let song) = item, let artist = song.navigableArtists.first { open(artist) }
        case .copyLink:
            if let url = item.shareURL {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                toasts.show("Link copied")
            }
        case .like: if case .track(let song) = item { nowPlaying.rate(videoId: song.videoId, .like) }
        case .saveToLibrary, .removeFromLibrary: Task { await store?.setSaved(item, action == .saveToLibrary) }
        case .share: break
        case .removeFromPlaylist, .removeFromHistory, .removeFromQueue, .edit, .likeAll, .dislikeAll: break
        }
    }

    private func open(_ artist: ItemRef) {
        if let id = artist.browseId { navigation.push(.artist(channelId: id)) }
    }

    private var songIds: [VideoID] {
        if case .track(let song) = item { [song.videoId] } else { [] }
    }
}

extension ItemAction {
    fileprivate var isDestructive: Bool {
        self == .removeFromPlaylist || self == .removeFromHistory || self == .removeFromQueue
    }

    var changesQueue: Bool { self == .playNext || self == .addToQueue || self == .removeFromQueue }
}

extension View {
    /// Presents the sign-in prompt or the Add-to-playlist popover that an `ItemMenu` asked for, anchored to this host.
    func itemPopover(_ popover: Binding<ItemPopover?>) -> some View {
        modifier(ItemPopoverModifier(popover: popover))
    }
}

private struct ItemPopoverModifier: ViewModifier {
    @Binding var popover: ItemPopover?

    @Environment(\.requestSignIn) private var requestSignIn

    func body(content: Content) -> some View {
        content
            .guestPrompt(
                isPresented: Binding(
                    get: { if case .signIn = popover { true } else { false } },
                    set: { if !$0 { popover = nil } }),
                reason: LocalizedStringResource(stringLiteral: signInReason), onSignIn: requestSignIn.perform)
            .popover(
                isPresented: Binding(
                    get: { if case .addToPlaylist = popover { true } else { false } },
                    set: { if !$0 { popover = nil } })
            ) {
                if case .addToPlaylist(let videoIds) = popover {
                    AddToPlaylistPopover(videoIds: videoIds, onDismiss: { popover = nil })
                }
            }
    }

    private var signInReason: String {
        if case .signIn(let reason) = popover { reason } else { "" }
    }
}
