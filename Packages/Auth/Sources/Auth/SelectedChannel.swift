import Foundation

/// The brand account (YouTube channel) the user acts as instead of the personal profile.
public struct SelectedChannel: Codable, Equatable, Sendable {
    public let pageId: String
    /// Kept so the app can name the channel after it disappears from the account.
    public let name: String

    public init(pageId: String, name: String) {
        self.pageId = pageId
        self.name = name
    }

    /// A brand account id is ASCII digits; anything else never reaches a header or a URL.
    public static func isValid(pageId: String) -> Bool {
        !pageId.isEmpty && pageId.utf8.allSatisfy { (0x30...0x39).contains($0) }
    }
}

/// Who the app acts as. Data, the player and cached pages belong to one identity.
public enum SessionIdentity: Hashable, Sendable {
    case guest
    case personal
    case channel(pageId: String)

    public var isSignedIn: Bool { self != .guest }
}
