import Foundation

/// One identity of the signed-in Google account: its personal profile (`pageId == nil`) or a brand channel.
public struct AccountIdentity: Sendable, Equatable, Identifiable {
    public let name: String
    public let avatarURL: URL?
    public let pageId: String?

    public var id: String { pageId ?? "personal" }

    public init(name: String, avatarURL: URL?, pageId: String?) {
        self.name = name
        self.avatarURL = avatarURL
        self.pageId = pageId
    }
}

/// The identities the account switcher lists.
public struct AccountSwitcher: Sendable, Equatable {
    public let identities: [AccountIdentity]
    /// `false` when an item was dropped as ambiguous: a channel missing from such a list may still exist.
    public let isComplete: Bool

    public init(identities: [AccountIdentity], isComplete: Bool) {
        self.identities = identities
        self.isComplete = isComplete
    }
}
