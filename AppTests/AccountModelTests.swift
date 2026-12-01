import Auth
import Foundation
import InnerTube
import Testing

private struct Failure: Error {}

private let cookies = [HTTPCookie(properties: [.name: "SAPISID", .value: "v", .domain: ".youtube.com", .path: "/"])!]
private let info = AccountInfo(name: "Ann", handle: "@ann", avatarURL: nil)
private let channel = SelectedChannel(pageId: "123", name: "Test Channel")
private let personal = AccountIdentity(name: "Ann", avatarURL: nil, pageId: nil)
private let brand = AccountIdentity(name: "Test Channel", avatarURL: nil, pageId: "123")
private func listed(_ identities: AccountIdentity..., complete: Bool = true) -> AccountSwitcher {
    AccountSwitcher(identities: identities, isComplete: complete)
}
private func keep() -> Bool { Issue.record("must keep the channel"); return true }

@MainActor
struct AccountModelTests {
    @Test func unauthorizedExpiresTheSession() async {
        let model = AccountModel(list: { _ in listed() }, fetch: { _, _ in throw InnerTubeError.unauthorized })
        var expired: [[HTTPCookie]] = []
        await model.load(cookies: cookies, channel: nil, onChannelLost: { true }) { expired.append($0); return false }
        #expect(expired == [cookies])
        guard case .loading = model.state else { Issue.record("expected loading after sign-out"); return }
    }

    @Test func unauthorizedKeptSessionFails() async {
        let model = AccountModel(list: { _ in listed() }, fetch: { _, _ in throw InnerTubeError.unauthorized })
        await model.load(cookies: cookies, channel: nil, onChannelLost: { true }) { _ in true }
        guard case .failed = model.state else { Issue.record("expected failed"); return }
    }

    @Test func otherErrorFailsWithoutExpiring() async {
        let model = AccountModel(list: { _ in listed() }, fetch: { _, _ in throw Failure() })
        var expireCalls = 0
        await model.load(cookies: cookies, channel: nil, onChannelLost: { true }) { _ in expireCalls += 1; return true }
        #expect(expireCalls == 0)
        guard case .failed = model.state else { Issue.record("expected failed"); return }
    }

    @Test func successLoadsInfo() async {
        let model = AccountModel(list: { _ in listed() }, fetch: { _, _ in info })
        await model.load(cookies: cookies, channel: nil, onChannelLost: { true }) { _ in Issue.record("must not expire"); return true }
        guard case .loaded(let loaded) = model.state else { Issue.record("expected loaded"); return }
        #expect(loaded == info)
    }

    @Test func aChannelStillInTheAccountLoadsAsThatChannel() async {
        var asked: [String?] = []
        let model = AccountModel(list: { _ in listed(personal, brand) }, fetch: { _, pageId in asked.append(pageId); return info })
        await model.load(cookies: cookies, channel: channel, onChannelLost: keep) { _ in true }
        #expect(asked == ["123"])
        #expect(model.identities == [personal, brand])
        #expect(model.lostChannel == nil)
    }

    @Test func aChannelGoneFromTheAccountFallsBackAndIsReported() async {
        var lost = 0
        let model = AccountModel(list: { _ in listed(personal) }, fetch: { _, _ in Issue.record("must not load the lost channel"); return info })
        await model.load(cookies: cookies, channel: channel, onChannelLost: { lost += 1; return true }) { _ in true }
        #expect(lost == 1)
        #expect(model.lostChannel == "Test Channel")
    }

    @Test func aModelThatDoesNotListNeverDropsTheChannel() async {
        var asked: [String?] = []
        let model = AccountModel(list: nil, fetch: { _, pageId in asked.append(pageId); return info })
        await model.load(cookies: cookies, channel: channel, onChannelLost: keep) { _ in true }
        #expect(asked == ["123"])
        #expect(model.identities.isEmpty)
    }

    @Test(arguments: [false, true])
    func aListThatFailsOrComesBackEmptyKeepsTheChannel(_ throwsError: Bool) async {
        var asked: [String?] = []
        let model = AccountModel(
            list: { _ in if throwsError { throw Failure() } else { listed() } },
            fetch: { _, pageId in asked.append(pageId); return info })
        await model.load(cookies: cookies, channel: channel, onChannelLost: keep) { _ in true }
        #expect(asked == ["123"])
        guard case .loaded = model.state else { Issue.record("expected loaded"); return }
    }

    @Test func anIncompleteListWithoutTheChannelKeepsIt() async {
        var asked: [String?] = []
        let model = AccountModel(list: { _ in listed(personal, complete: false) }, fetch: { _, pageId in asked.append(pageId); return info })
        await model.load(cookies: cookies, channel: channel, onChannelLost: keep) { _ in true }
        #expect(asked == ["123"])
        #expect(model.lostChannel == nil)
    }

    @Test func aChannelPickedWhileTheListLoadedIsNotDropped() async {
        let model = AccountModel(list: { _ in listed(personal) }, fetch: { _, _ in info })
        // The session already holds another channel, so the loss of the old one is not applied or reported.
        await model.load(cookies: cookies, channel: channel, onChannelLost: { false }) { _ in true }
        #expect(model.lostChannel == nil)
    }

    @Test func anUnconfirmedChannelWhoseMenuFailsIsKept() async {
        // An unreadable menu may be a format change, not a removed channel.
        let model = AccountModel(list: { _ in listed(personal, complete: false) }, fetch: { _, _ in throw InnerTubeError.unexpectedResponse })
        await model.load(cookies: cookies, channel: channel, onChannelLost: keep) { _ in true }
        guard case .failed = model.state else { Issue.record("expected failed"); return }
    }

    @Test func aFailedListKeepsTheChannelEvenIfTheMenuFails() async {
        let model = AccountModel(list: { _ in throw Failure() }, fetch: { _, _ in throw InnerTubeError.unexpectedResponse })
        await model.load(cookies: cookies, channel: channel, onChannelLost: keep) { _ in true }
        guard case .failed = model.state else { Issue.record("expected failed"); return }
    }

    @Test func anEmptyListKeepsTheChannelEvenIfTheMenuFails() async {
        let model = AccountModel(list: { _ in listed() }, fetch: { _, _ in throw InnerTubeError.unexpectedResponse })
        await model.load(cookies: cookies, channel: channel, onChannelLost: keep) { _ in true }
        guard case .failed = model.state else { Issue.record("expected failed"); return }
    }

    @Test func aFailedListClearsChannelsFromAnEarlierLoad() async {
        var fails = false
        let model = AccountModel(list: { _ in if fails { throw Failure() } else { listed(personal, brand) } }, fetch: { _, _ in info })
        await model.load(cookies: cookies, channel: nil, onChannelLost: keep) { _ in true }
        fails = true
        await model.load(cookies: cookies, channel: nil, onChannelLost: keep) { _ in true }
        #expect(model.identities.isEmpty)
    }

    @Test func aConfirmedChannelWhoseMenuFailsIsKept() async {
        let model = AccountModel(list: { _ in listed(personal, brand) }, fetch: { _, _ in throw InnerTubeError.unexpectedResponse })
        await model.load(cookies: cookies, channel: channel, onChannelLost: keep) { _ in true }
        guard case .failed = model.state else { Issue.record("expected failed"); return }
    }

    @Test func theSettingsModelNeverDropsTheChannelOnAFailedMenu() async {
        let model = AccountModel(list: nil, fetch: { _, _ in throw InnerTubeError.unexpectedResponse })
        await model.load(cookies: cookies, channel: channel, onChannelLost: keep) { _ in true }
        guard case .failed = model.state else { Issue.record("expected failed"); return }
    }
}
