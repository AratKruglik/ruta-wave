import Foundation

/// Signed-in identity for a request.
public struct Credentials: Sendable {
    public let cookies: [HTTPCookie]

    public init(cookies: [HTTPCookie]) {
        self.cookies = cookies
    }
}

public protocol SessionProvider: Sendable {
    /// `nil` is a guest.
    func currentCredentials() async -> Credentials?
}
