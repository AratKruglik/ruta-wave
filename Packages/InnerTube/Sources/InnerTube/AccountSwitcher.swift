import Auth
import Foundation

extension AccountSwitcher {
    /// Personal profile first, then channels in a stable order (array order, then sorted object keys). Items of other Google accounts
    /// (authuser != 0) and ambiguous items are dropped, never guessed.
    init(accountSwitcher json: JSONValue) {
        let items = json.values(forKey: "accountItem")
        let all = items.compactMap(Self.identity)
        var seen = Set<String>()
        let unique = all.filter { seen.insert($0.id).inserted }
        self.init(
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
