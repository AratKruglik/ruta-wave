import Auth
import Foundation
import Testing
@testable import InnerTube

private func parse(_ json: String) throws -> JSONValue {
    try JSONValue(response: Data(json.utf8))
}

private func entry(
    _ name: String? = "Test", url: String, token: Bool = false, photo: String? = nil, handle: String? = nil
) -> String {
    var parts: [String] = []
    if let name { parts.append(#""accountName":{"runs":[{"text":"\#(name)"}]}"#) }
    if let handle { parts.append(#""channelHandle":{"simpleText":"\#(handle)"}"#) }
    if let photo { parts.append(#""accountPhoto":{"thumbnails":[{"url":"\#(photo)"}]}"#) }
    let tokens = (token ? #"{"pageIdToken":{"pageId":"x"}},"# : "") + #"{"accountSigninToken":{"signinUrl":"\#(url)"}}"#
    parts.append(#""serviceEndpoint":{"selectActiveIdentityEndpoint":{"supportedTokens":[\#(tokens)]}}"#)
    return #"{"accountItem":{\#(parts.joined(separator: ","))}}"#
}

private func identities(_ items: String...) throws -> [AccountIdentity] {
    AccountSwitcher(accountSwitcher: try parse(#"{"a":[\#(items.joined(separator: ","))]}"#)).identities
}

private let personalURL = "/signin?action_handle_signin=true&authuser=0&next=%2F"
private func brandURL(_ id: String, authuser: Int = 0) -> String { "/signin?authuser=\(authuser)&pageid=\(id)&next=%2F" }

@Suite struct AccountSwitcherTests {
    @Test func personalFirstThenChannelsInResponseOrder() throws {
        let result = try identities(
            entry("Test Channel B", url: brandURL("222222222222222222222"), token: true),
            entry("Test User", url: personalURL, photo: "https://yt3.ggpht.com/p", handle: "@testuser"),
            entry("Test Channel A", url: brandURL("111111111111111111111"), token: true)
        )
        #expect(result.map(\.name) == ["Test User", "Test Channel B", "Test Channel A"])
        #expect(result.map(\.pageId) == [nil, "222222222222222222222", "111111111111111111111"])
        #expect(result[0].avatarURL == URL(string: "https://yt3.ggpht.com/p"))
        #expect(result[0].id == "personal")
        #expect(result[1].id == "222222222222222222222")
    }

    @Test func aListWithADroppedItemIsIncomplete() throws {
        let complete = try parse(#"{"a":[\#(entry("Test User", url: personalURL)),\#(entry("Test Channel", url: brandURL("123"), token: true))]}"#)
        #expect(AccountSwitcher(accountSwitcher: complete).isComplete)
        let ambiguous = try parse(#"{"a":[\#(entry("Test User", url: personalURL)),\#(entry("Test Channel", url: personalURL, token: true))]}"#)
        let switcher = AccountSwitcher(accountSwitcher: ambiguous)
        #expect(switcher.identities.map(\.name) == ["Test User"])
        #expect(!switcher.isComplete)
    }

    @Test func itemsUnderSiblingKeysComeOutInTheSameOrderEveryTime() throws {
        let json = try parse(#"{"z":\#(entry("Z", url: brandURL("1"), token: true)),"a":\#(entry("A", url: brandURL("2"), token: true)),"m":\#(entry("M", url: brandURL("3"), token: true))}"#)
        #expect(AccountSwitcher(accountSwitcher: json).identities.map(\.name) == ["A", "M", "Z"])
    }

    @Test func emptyWhenNoItems() throws {
        #expect(AccountSwitcher(accountSwitcher: try parse(#"{"actions":[]}"#)).identities.isEmpty)
    }

    @Test func dropsItemWithoutName() throws {
        #expect(try identities(entry(nil, url: personalURL)).isEmpty)
        #expect(try identities(entry("", url: personalURL)).isEmpty)
    }

    @Test(arguments: [1, 2])
    func dropsOtherGoogleAccounts(authuser: Int) throws {
        #expect(try identities(entry(url: "/signin?authuser=\(authuser)")).isEmpty)
        #expect(try identities(entry(url: brandURL("123", authuser: authuser), token: true)).isEmpty)
    }

    @Test(arguments: ["/signin", "/signin?authuser=", "/signin?authuser=abc", "/signin?authuser=-1"])
    func dropsMissingOrInvalidAuthUser(url: String) throws {
        #expect(try identities(entry(url: url)).isEmpty)
    }

    @Test func dropsConflictingAuthUser() throws {
        let json = #"{"accountItem":{"accountName":{"simpleText":"T"},"a":{"signinUrl":"/s?authuser=0"},"b":{"signinUrl":"/s?authuser=1"}}}"#
        #expect(AccountSwitcher(accountSwitcher: try parse(json)).identities.isEmpty)
    }

    @Test func keepsRepeatedAgreeingUrls() throws {
        let json = #"{"accountItem":{"accountName":{"simpleText":"T"},"a":{"signinUrl":"/s?authuser=0&pageid=42"},"b":{"signinUrl":"/t?authuser=0&pageid=42"}}}"#
        #expect(AccountSwitcher(accountSwitcher: try parse(json)).identities.map(\.pageId) == ["42"])
    }

    @Test func dropsConflictingPageId() throws {
        let json = #"{"accountItem":{"accountName":{"simpleText":"T"},"a":{"signinUrl":"/s?authuser=0&pageid=42"},"b":{"signinUrl":"/s?authuser=0&pageid=43"}}}"#
        #expect(AccountSwitcher(accountSwitcher: try parse(json)).identities.isEmpty)
    }

    @Test func dropsPageIdPresentInOnlyOneUrl() throws {
        let json = #"{"accountItem":{"accountName":{"simpleText":"T"},"a":{"signinUrl":"/s?authuser=0&pageid=42"},"b":{"signinUrl":"/s?authuser=0"}}}"#
        #expect(AccountSwitcher(accountSwitcher: try parse(json)).identities.isEmpty)
    }

    @Test(arguments: ["12a", "", "١٢٣", "12%0A", "12%0D%0A3", "-5", "1%202"])
    func dropsInvalidPageId(id: String) throws {
        #expect(try identities(entry(url: brandURL(id), token: true)).isEmpty)
    }

    @Test func dropsTokenWithoutPageIdParam() throws {
        #expect(try identities(entry(url: personalURL, token: true)).isEmpty)
    }

    @Test func keepsFirstPersonalProfile() throws {
        let result = try identities(entry("First", url: personalURL), entry("Second", url: personalURL))
        #expect(result.map(\.name) == ["First"])
    }

    @Test func dedupesChannelsByPageId() throws {
        let result = try identities(
            entry("First", url: brandURL("77"), token: true), entry("Second", url: brandURL("77"), token: true)
        )
        #expect(result.map(\.name) == ["First"])
    }

    @Test(arguments: [
        ("https://yt3.ggpht.com/a", true), ("https://lh3.googleusercontent.com/a", true),
        ("https://evil.example/a", false), ("https://ggpht.com.evil.example/a", false), ("http://yt3.ggpht.com/a", false),
    ])
    func avatarAllowlist(url: String, kept: Bool) throws {
        let avatar = try identities(entry(url: personalURL, photo: url)).first?.avatarURL
        #expect((avatar != nil) == kept)
    }

    @Test func parsesWithXSSIPrefix() throws {
        let body = ")]}'\n" + #"{"a":[\#(entry("Test User", url: personalURL))]}"#
        let json = try JSONValue(response: Data(body.utf8))
        #expect(AccountSwitcher(accountSwitcher: json).identities.map(\.name) == ["Test User"])
    }
}

private let signedInCookies = [HTTPCookie(properties: [.name: "SAPISID", .value: "test-sapisid", .domain: ".youtube.com", .path: "/"])!]

@Suite struct AccountSwitcherClientTests {
    @Test func fetchesTheSwitcherAsASignedGetWithoutAPageId() async throws {
        let body = ")]}'" + #"{"a":[\#(entry("Test User", url: personalURL)),\#(entry("Test Channel", url: brandURL("123"), token: true))]}"#
        let script = Script([.status(200, body)])
        let result = try await script.client().accountSwitcher(cookies: signedInCookies)
        #expect(result.identities.map(\.pageId) == [nil, "123"])
        #expect(result.isComplete)
        let request = try #require(script.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://music.youtube.com/getAccountSwitcherEndpoint")
        #expect(request.httpBody == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("SAPISIDHASH ") == true)
        #expect(request.value(forHTTPHeaderField: "X-Goog-PageId") == nil)
    }

    @Test func theAccountMenuOfAChannelCarriesItsPageId() async throws {
        let menu = #"{"actions":[{"openPopupAction":{"popup":{"multiPageMenuRenderer":{"header":{"activeAccountHeaderRenderer":{"accountName":{"simpleText":"Test Channel"}}}}}}}]}"#
        let script = Script([.status(200, menu)])
        let info = try await script.client().accountMenu(cookies: signedInCookies, pageId: "123")
        #expect(info.name == "Test Channel")
        #expect(script.requests.first?.value(forHTTPHeaderField: "X-Goog-PageId") == "123")
    }
}
