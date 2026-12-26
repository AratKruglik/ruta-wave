import Foundation
import os
import SharedKernel
import Testing
@testable import InnerTube

private func credentials(_ value: String) -> Credentials {
    Credentials(cookies: [HTTPCookie(properties: [.name: "SAPISID", .value: value, .domain: ".youtube.com", .path: "/"])!])
}

/// Records what the client reports as rejected; its own type so the shared `StubSession` stays untouched.
final class ReportingSession: SessionProvider, Sendable {
    private let state: OSAllocatedUnfairLock<(current: Credentials?, reported: [[String]])>
    private let endsSession: Bool

    init(_ current: Credentials?, endsSession: Bool = true) {
        state = OSAllocatedUnfairLock(initialState: (current, []))
        self.endsSession = endsSession
    }

    var reported: [[String]] { state.withLock { $0.reported } }
    func replace(with value: String) { state.withLock { $0.current = credentials(value) } }
    func currentCredentials() async -> Credentials? { state.withLock { $0.current } }

    func expireSession(cookies: [HTTPCookie]) async -> Bool {
        state.withLock { $0.reported.append(cookies.map(\.value)) }
        return endsSession
    }

    static func signedIn(endsSession: Bool = true) -> ReportingSession {
        ReportingSession(credentials("old"), endsSession: endsSession)
    }

    /// Answers every request with `status`, after running `whileInFlight`.
    func client(status: Int, whileInFlight: @escaping @Sendable () -> Void = {}) -> InnerTubeClient {
        InnerTubeClient(session: self, transport: { request in
            whileInFlight()
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data("{}".utf8), response)
        }, retryDelay: .zero)
    }
}

@Suite struct RevokedSessionReportAcceptanceTests {
    /// AC-13: the session is told which cookies were rejected, not the ones it holds by now.
    @Test func a401ReportsTheCookiesThatWereSentEvenIfTheyWereReplacedMeanwhile() async {
        let session = ReportingSession.signedIn()
        let client = session.client(status: 401) { session.replace(with: "new") }
        _ = try? await client.rate(videoId: "v", .like)
        session.replace(with: "old")
        _ = try? await client.home()
        #expect(session.reported == [["old"], ["old"]])
    }

    /// AC-16: a guest 401 reports nothing. The signed-in half keeps this from passing when nothing is ever reported.
    @Test func onlyASignedRequestCanEndTheSession() async {
        let guest = ReportingSession(nil)
        _ = try? await guest.client(status: 401).home()
        #expect(guest.reported.isEmpty)
        let signedIn = ReportingSession.signedIn()
        _ = try? await signedIn.client(status: 401).home()
        #expect(signedIn.reported == [["old"]])
    }
}
