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
