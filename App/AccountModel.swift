import Auth
import Foundation
import SharedKernel
import Observation

@MainActor @Observable
final class AccountModel {
    enum State {
        case loading
        case loaded(AccountInfo)
        case failed
    }

    typealias List = @MainActor (_ cookies: [HTTPCookie]) async throws -> AccountSwitcher
    typealias Fetch = @MainActor (_ cookies: [HTTPCookie], _ pageId: String?) async throws -> AccountInfo
    /// Ends the session the cookies belong to; returns whether the user is still signed in afterwards.
    typealias Expire = @MainActor (_ cookies: [HTTPCookie]) async -> Bool

    private(set) var state: State = .loading
    /// The personal profile and the channels of the account; empty until the list loads.
    private(set) var identities: [AccountIdentity] = []
    /// The name of a selected channel the account no longer has, until the user has seen the alert.
    var lostChannel: String?

    /// `nil` skips the list: identities stay empty and the selected channel is never dropped.
    @ObservationIgnored private let list: List?
    @ObservationIgnored private let fetch: Fetch

    init(list: List?, fetch: @escaping Fetch) {
        self.list = list
        self.fetch = fetch
    }

    func load(session: AuthSession) async {
        guard case .signedIn(let cookies) = session.state else {
            state = .loading
            identities = []
            return
        }
        let channel = session.channel
        // A channel picked while this load ran is not the one it found missing.
        let dropLost = { () -> Bool in
            guard session.channel == channel else { return false }
            session.selectChannel(nil)
            return true
        }
        await load(cookies: cookies, channel: channel, onChannelLost: dropLost) { cookies in
            await session.expireSession(cookies: cookies)
            return session.state.isSignedIn
        }
    }

    func load(
        cookies: [HTTPCookie], channel: SelectedChannel?, onChannelLost: () -> Bool, expire: Expire
    ) async {
        state = .loading
        var listed: AccountSwitcher?
        // An empty list proves as little as a failed one, so both count as no list.
        if let list { listed = (try? await list(cookies)).flatMap { $0.identities.isEmpty ? nil : $0 } }
        guard !Task.isCancelled else { return }
        identities = listed?.identities ?? []
        // Only a complete list that lacks the channel proves it is gone; a failed, empty or partial one proves nothing.
        if let channel, let listed, listed.isComplete, !listed.identities.contains(where: { $0.pageId == channel.pageId }) {
            lose(channel, onChannelLost)
            return
        }
        do {
            let info = try await fetch(cookies, channel?.pageId)
            guard !Task.isCancelled else { return }
            state = .loaded(info)
        } catch where error.remoteFailure == .unauthorized {
            let stillSignedIn = await expire(cookies)
            guard !Task.isCancelled, stillSignedIn else { return }
            state = .failed
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed
        }
    }

    // Never act as the personal profile without telling the user: likes and edits would land there.
    private func lose(_ channel: SelectedChannel, _ onChannelLost: () -> Bool) {
        if onChannelLost() { lostChannel = channel.name }
    }
}
