import SharedKernel
import Testing
@testable import InnerTube

@Suite struct RevokedSessionErrorAcceptanceTests {
    /// AC-12 (client half): a write and a read both say the session ended, so callers can stay quiet.
    @Test func a401ThatEndsTheSessionIsReportedAsSessionEnded() async {
        let client = ReportingSession.signedIn().client(status: 401)
        await #expect(throws: InnerTubeError.sessionEnded) { try await client.rate(videoId: "v", .like) }
        await #expect(throws: InnerTubeError.sessionEnded) { try await client.home() }
        #expect(InnerTubeError.sessionEnded.remoteFailure == .sessionEnded)
    }

    /// AC-15 (client half): a session that could not be ended leaves the ordinary failure.
    @Test func a401ThatCannotEndTheSessionStaysUnauthorized() async {
        let session = ReportingSession.signedIn(endsSession: false)
        await #expect(throws: InnerTubeError.unauthorized) { try await session.client(status: 401).rate(videoId: "v", .like) }
        #expect(session.reported == [["old"]])
    }

    /// AC-6 (client half): 429 is told apart from other failures.
    @Test func a429IsClassifiedAsRateLimited() async {
        let client = ReportingSession.signedIn().client(status: 429)
        do {
            try await client.rate(videoId: "v", .like)
            Issue.record("expected a failure")
        } catch {
            #expect(error.remoteFailure == .rateLimited)
        }
    }
}
