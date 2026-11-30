import Foundation
import os
import SharedKernel
import Testing
@testable import InnerTube

private let signedIn = Credentials(
    cookies: [HTTPCookie(properties: [.name: "SAPISID", .value: "test-sapisid", .domain: ".youtube.com", .path: "/"])!])

@Suite struct SessionProviderClientTests {
    @Test func theSessionIsReadOnEveryCallNotAtInit() async throws {
        let script = Script([try Step.fixture("home")])
        let session = StubSession()
        let client = script.client(session: session)
        _ = try await client.home()
        session.credentials = signedIn
        _ = try await client.home()
        #expect(script.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
        #expect(script.requests[1].value(forHTTPHeaderField: "Authorization")?.hasPrefix("SAPISIDHASH") == true)
    }

    @Test func aGuestMutationThrowsBeforeAnyRequest() async {
        let script = Script([.status(200, "{}")])
        await #expect(throws: InnerTubeError.signInRequired) { try await script.client().rate(videoId: "v", .like) }
        #expect(script.requests.isEmpty)
    }

    @Test func sidebarPlaylistsSendsBothRequestsAsTheSameSession() async throws {
        let script = Script([try Step.fixture("guide-guest"), try Step.fixture("library-playlists")])
        _ = try await script.client(signedIn).sidebarPlaylists()
        #expect(script.requests.map { $0.url?.path } == ["/youtubei/v1/guide", "/youtubei/v1/browse"])
        #expect(script.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization")?.hasPrefix("SAPISIDHASH") == true })
    }

    @Test func aGuestMutationWithABadArgumentIsInvalidNotSignInRequired() async {
        let script = Script([.status(200, "{}")])
        await #expect(throws: InnerTubeError.invalidArgument) { try await script.client().rate(videoId: "", .like) }
        #expect(script.requests.isEmpty)
    }

    @Test func sessionlessBehavesAsAGuest() async {
        await #expect(throws: InnerTubeError.signInRequired) { try await InnerTubeClient.sessionless().rate(videoId: "v", .like) }
    }

    @Test func aRetryReusesTheSnapshotEvenIfTheSessionChangesBetweenAttempts() async throws {
        let session = StubSession()
        let home = try Fixture.data("home")
        let seen = OSAllocatedUnfairLock<[String?]>(initialState: [])
        let client = InnerTubeClient(session: session, transport: { request in
            let attempt = seen.withLock { seen in
                seen.append(request.value(forHTTPHeaderField: "Authorization"))
                return seen.count
            }
            session.credentials = signedIn
            let code = attempt == 1 ? 503 : 200
            return (attempt == 1 ? Data() : home, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }, retryDelay: .zero)
        _ = try await client.home()
        #expect(seen.withLock { $0 } == [nil, nil])
    }
}
