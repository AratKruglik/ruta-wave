/// What a caller outside the adapter needs to know about a failed request.
public enum RemoteFailure: Sendable, Equatable {
    /// The item is private, deleted or never existed.
    case notAvailable
    /// The request may have reached the server, so a write must not be resent.
    case outcomeUnknown
    case failed
}

/// Adapters' errors conform so contexts can react to a failure without importing the adapter.
public protocol ClassifiedFailure: Error {
    var remoteFailure: RemoteFailure { get }
}

extension Error {
    public var remoteFailure: RemoteFailure { (self as? any ClassifiedFailure)?.remoteFailure ?? .failed }
}
