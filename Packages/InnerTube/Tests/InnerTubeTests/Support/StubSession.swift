import Foundation
import os
import SharedKernel

final class StubSession: SessionProvider, Sendable {
    private let state: OSAllocatedUnfairLock<Credentials?>

    init(_ credentials: Credentials? = nil) {
        state = OSAllocatedUnfairLock(initialState: credentials)
    }

    var credentials: Credentials? {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    func currentCredentials() async -> Credentials? { credentials }
    func expireSession(cookies: [HTTPCookie]) async -> Bool { false }
}
