/// One rule for every YouTube identifier: 1 to 64 ASCII letters, digits, `-` or `_`.
func isValidID(_ value: String) -> Bool {
    (1...64).contains(value.utf8.count) && value.utf8.allSatisfy {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0)
            || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
            || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "-")
    }
}

public struct VideoID: Hashable, Sendable {
    public let rawValue: String
    public init?(_ rawValue: String) {
        guard isValidID(rawValue) else { return nil }
        self.rawValue = rawValue
    }
}

public struct PlaylistID: Hashable, Sendable {
    public let rawValue: String
    public init?(_ rawValue: String) {
        guard isValidID(rawValue) else { return nil }
        self.rawValue = rawValue
    }
}

public struct BrowseID: Hashable, Sendable {
    public let rawValue: String
    public init?(_ rawValue: String) {
        guard isValidID(rawValue) else { return nil }
        self.rawValue = rawValue
    }
}

public struct ChannelID: Hashable, Sendable {
    public let rawValue: String
    public init?(_ rawValue: String) {
        guard isValidID(rawValue) else { return nil }
        self.rawValue = rawValue
    }
}

// Literals are written by developers (constants, fixtures), so an invalid one is a programming error.
extension VideoID: ExpressibleByStringLiteral, CustomStringConvertible {
    public init(stringLiteral value: String) {
        guard let id = VideoID(value) else { preconditionFailure("Invalid video id literal: \(value)") }
        self = id
    }
    public var description: String { rawValue }
}

extension PlaylistID: ExpressibleByStringLiteral, CustomStringConvertible {
    public init(stringLiteral value: String) {
        guard let id = PlaylistID(value) else { preconditionFailure("Invalid playlist id literal: \(value)") }
        self = id
    }
    public var description: String { rawValue }
}

extension BrowseID: ExpressibleByStringLiteral, CustomStringConvertible {
    public init(stringLiteral value: String) {
        guard let id = BrowseID(value) else { preconditionFailure("Invalid browse id literal: \(value)") }
        self = id
    }
    public var description: String { rawValue }
}

extension ChannelID: ExpressibleByStringLiteral, CustomStringConvertible {
    public init(stringLiteral value: String) {
        guard let id = ChannelID(value) else { preconditionFailure("Invalid channel id literal: \(value)") }
        self = id
    }
    public var description: String { rawValue }
}
