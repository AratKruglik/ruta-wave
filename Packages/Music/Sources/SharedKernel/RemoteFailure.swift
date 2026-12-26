/// What a caller outside the adapter needs to know about a failed request.
public enum RemoteFailure: Sendable, Equatable {
    /// The item is private, deleted or never existed.
    case notAvailable
    /// The session was rejected.
    case unauthorized
    /// The session was rejected and is over or ending: the sign-in sheet explains it.
    case sessionEnded
    case rateLimited
    /// The server answered with something the adapter could not read.
    case unreadableResponse
    /// No answer, or a server error: worth retrying a read later.
    case transient
    case failed

    /// A write that failed this way may still have reached the server, so it must not be resent.
    public var isOutcomeUnknown: Bool { self == .unreadableResponse || self == .transient }
}

/// Adapters' errors conform so contexts can react to a failure without importing the adapter.
public protocol ClassifiedFailure: Error {
    var remoteFailure: RemoteFailure { get }
}

extension Error {
    public var remoteFailure: RemoteFailure { (self as? any ClassifiedFailure)?.remoteFailure ?? .failed }
}
