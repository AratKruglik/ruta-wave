import Foundation

/// The signed-in account as the account menu shows it.
public struct AccountInfo: Sendable, Equatable {
    public let name: String
    public let handle: String?
    public let avatarURL: URL?

    public init(name: String, handle: String?, avatarURL: URL?) {
        self.name = name
        self.handle = handle
        self.avatarURL = avatarURL
    }
}
