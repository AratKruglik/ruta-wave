import Auth
import Foundation

/// One identity of the signed-in Google account: its personal profile (`pageId == nil`) or a brand channel.
public struct AccountIdentity: Sendable, Equatable, Identifiable {
    public let name: String
    public let avatarURL: URL?
    public let pageId: String?

    public var id: String { pageId ?? "personal" }

    public init(name: String, avatarURL: URL?, pageId: String?) {
        self.name = name
        self.avatarURL = avatarURL
        self.pageId = pageId
    }

    /// Personal profile first, then channels in a stable order (array order, then sorted object keys). Items of other Google accounts
    /// (authuser != 0) and ambiguous items are dropped, never guessed.
    static func identities(accountSwitcher json: JSONValue) -> [AccountIdentity] {
        switcher(json).identities
    }

    static func switcher(_ json: JSONValue) -> AccountSwitcher {
        let items = json.values(forKey: "accountItem")
        let all = items.compactMap(identity)
        var seen = Set<String>()
        let unique = all.filter { seen.insert($0.id).inserted }
        return AccountSwitcher(
            identities: unique.filter { $0.pageId == nil } + unique.filter { $0.pageId != nil },
            isComplete: all.count == items.count)
    }

    private static func identity(_ json: JSONValue) -> AccountIdentity? {
        guard let name = json["accountName"].flatMap(text) else { return nil }
        let strings = json.values(forKey: "signinUrl").compactMap(\.string)
        let urls = strings.compactMap(URLComponents.init(string:))
        guard !urls.isEmpty, urls.count == strings.count else { return nil }
        func param(_ key: String, _ url: URLComponents) -> String? {
            url.queryItems?.first { $0.name == key }?.value
        }
        guard Set(urls.map { param("authuser", $0) }) == ["0"] else { return nil }
        let pageIds = Set(urls.map { param("pageid", $0) })
        let hasToken = !json.values(forKey: "pageIdToken").isEmpty
        var pageId: String?
        if pageIds != [nil] {
            guard pageIds.count == 1, let value = pageIds.first!, SelectedChannel.isValid(pageId: value) else { return nil }
            pageId = value
        } else if hasToken {
            return nil
        }
        return AccountIdentity(
            name: name,
            avatarURL: json["accountPhoto"].flatMap(lastThumbnailURL),
            pageId: pageId
        )
    }
}

public struct AccountSwitcher: Sendable, Equatable {
    public let identities: [AccountIdentity]
    /// `false` when an item was dropped as ambiguous: a channel missing from such a list may still exist.
    public let isComplete: Bool

    public init(identities: [AccountIdentity], isComplete: Bool) {
        self.identities = identities
        self.isComplete = isComplete
    }
}

private extension JSONValue {
    func values(forKey key: String) -> [JSONValue] {
        switch self {
        case .object(let dict):
            // Sorted keys: dictionary order is random, and the popover must list channels the same way every time.
            return (dict[key].map { [$0] } ?? []) + dict.keys.sorted().flatMap { dict[$0]!.values(forKey: key) }
        case .array(let items):
            return items.flatMap { $0.values(forKey: key) }
        default:
            return []
        }
    }
}
