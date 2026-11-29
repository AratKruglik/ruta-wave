public struct Page<Item: Sendable>: Sendable {
    public let items: [Item]
    public let continuation: String?

    public init(items: [Item], continuation: String?) {
        self.items = items
        self.continuation = continuation
    }
}

extension Page: Equatable where Item: Equatable {}
