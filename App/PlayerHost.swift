import AppKit
import Auth
import Catalog
import InnerTube
import Library
import PlayerEngine
import SharedKernel
import SwiftUI
import WebKit

/// Keeps the player web view in one invisible window the app owns, so playback does not depend on which windows are open.
@MainActor
final class PlayerWindow {
    private let window: NSWindow

    init(
        session: AuthSession, player: PlayerEngine, onStarted: @escaping @MainActor () -> Void,
        onIdentityChange: @escaping @MainActor () -> Void, onSignOutStarted: @escaping @MainActor () -> Void
    ) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isExcludedFromWindowsMenu = true
        window.ignoresMouseEvents = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces]
        window.contentView = NSHostingView(rootView: PlayerHostView(
            session: session, player: player, onStarted: onStarted, onIdentityChange: onIdentityChange,
            onSignOutStarted: onSignOutStarted))
        window.orderBack(nil)
    }
}

private struct PlayerHostView: View {
    let session: AuthSession
    let player: PlayerEngine
    let onStarted: @MainActor () -> Void
    let onIdentityChange: @MainActor () -> Void
    /// The account is still signed in while its web data is wiped, so a pending removal is dropped here rather than at the identity change.
    let onSignOutStarted: @MainActor () -> Void

    var body: some View {
        PlayerHost(engine: player)
            .frame(width: 1, height: 1)
            .onChange(of: session.identity) {
                InnerTubeClient.resetGuestVisitor()
                onIdentityChange()
            }
            .onChange(of: session.isSigningOut) { _, isSigningOut in
                if isSigningOut, session.state.isSignedIn { onSignOutStarted() }
            }
            .task(id: PlayerSession(session)) { await startPlayer() }
    }

    private func startPlayer() async {
        player.rate = { [session] videoId, status in
            let rating: Rating = switch status {
            case .like: .like
            case .dislike: .dislike
            case .indifferent: .indifferent
            }
            try await InnerTubeClient(session: session).rate(videoId: videoId, rating)
        }
        switch PlayerSession(session) {
        case .off:
            player.stop()
            return
        case .guest, .account:
            await player.start(session.state, pageId: session.channel?.pageId)
        }
        guard !Task.isCancelled else { return }
        onStarted()
        #if DEBUG
        if let videoId = UserDefaults.standard.string(forKey: "debugVideoId").flatMap(VideoID.init) {
            player.load(videoId: videoId, playlistId: UserDefaults.standard.string(forKey: "debugPlaylistId").flatMap(PlaylistID.init))
        }
        #endif
    }
}

// Tears the signed-in web view down as soon as sign-out starts; the wipe of the shared store may already be running.
// The channel is part of the key, so switching channels restarts the player as the new identity.
private enum PlayerSession: Equatable {
    case guest, account(pageId: String?), off

    @MainActor init(_ session: AuthSession) {
        switch session.state {
        case .keychainUnavailable: self = .off
        case .signedIn: self = session.isSigningOut ? .off : .account(pageId: session.channel?.pageId)
        case .signedOut: self = .guest
        }
    }
}

struct PlayerHost: NSViewRepresentable {
    let engine: PlayerEngine

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        container.alphaValue = 0
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        let webView = engine.webView
        if container.subviews.first === webView { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        guard let webView else { return }
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
    }
}
