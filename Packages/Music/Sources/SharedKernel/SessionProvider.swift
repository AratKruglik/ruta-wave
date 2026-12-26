import Foundation

/// Signed-in identity for a request.
public struct Credentials: Sendable {
    public let cookies: [HTTPCookie]
    /// The brand account (YouTube channel) to act as; `nil` is the personal profile.
    public let pageId: String?

    public init(cookies: [HTTPCookie], pageId: String? = nil) {
        self.cookies = cookies
        self.pageId = pageId
    }
}

public protocol SessionProvider: Sendable {
    /// `nil` is a guest.
    func currentCredentials() async -> Credentials?
    /// The server rejected these cookies. Returns true when the session they belong to is over or ending.
    func expireSession(cookies: [HTTPCookie]) async -> Bool
}
