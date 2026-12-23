import Foundation
import Security
import Testing
@testable import Auth

private final class CountingKeychain: KeychainStore, @unchecked Sendable {
    let service = "acceptance"
    var stored: Data?
    var deleteError: KeychainError?
    private(set) var deleteCount = 0

    func read() throws(KeychainError) -> Data? { stored }
    func write(_ data: Data) { stored = data }

    func delete() throws(KeychainError) {
        deleteCount += 1
        if let deleteError { throw deleteError }
        stored = nil
    }
}

@MainActor @Suite struct ExpireSessionResultAcceptanceTests {
    private func signedInSession(_ keychain: CountingKeychain) throws -> (AuthSession, [HTTPCookie]) {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(true, forKey: "singleAccountMigrated")
        keychain.stored = try SessionCookies.encode(SessionCookies.requiredNames.map {
            HTTPCookie(properties: [.name: $0, .value: "v", .domain: ".youtube.com", .path: "/"])!
        })
        let session = AuthSession(keychain: keychain, defaults: defaults)
        guard case .signedIn(let cookies) = session.state else { throw KeychainError(status: errSecItemNotFound) }
        return (session, cookies)
    }

    /// AC-14: both callers learn the session is over, and it is ended once.
    @Test func twoOverlapping401sEndTheSessionOnceAndBothSaySo() async throws {
        let keychain = CountingKeychain()
        let (session, cookies) = try signedInSession(keychain)
        async let first = session.expireSession(cookies: cookies)
        async let second = session.expireSession(cookies: cookies)
        let results = await [first, second]
        #expect(results == [true, true])
        #expect(session.isSessionExpired)
        #expect(keychain.deleteCount == 1)
    }

    /// AC-15
    @Test func aFailedKeychainDeleteReportsThatTheSessionDidNotEnd() async throws {
        let keychain = CountingKeychain()
        let (session, cookies) = try signedInSession(keychain)
        keychain.deleteError = KeychainError(status: errSecInteractionNotAllowed)
        let ended = await session.expireSession(cookies: cookies)
        #expect(!ended)
        #expect(session.state.isSignedIn)
        #expect(!session.isSessionExpired)
    }
}
