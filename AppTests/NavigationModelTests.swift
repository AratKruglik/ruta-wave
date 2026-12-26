import AppSettings
import Foundation
import Testing

@MainActor
struct NavigationModelTests {
    @Test func showCurrentTrackScrollsTheVisiblePageWhenItListsTheRow() {
        let model = NavigationModel()
        var scrolls = 0
        model.setReveal(owner: UUID()) { scrolls += 1; return true }
        model.showCurrentTrack(source: .playlist(browseId: "VLPL1"))
        #expect(scrolls == 1)
        #expect(model.path(for: model.selection).isEmpty)
        #expect(!model.isRevealPending)
        #expect(!model.isPlayerPagePresented)
    }

    @Test func aCoveredPageKeepsItsRevealButNeverAnswersForThePageAboveIt() {
        let model = NavigationModel()
        var scrolls = 0
        model.push(.history)
        // A rebuilt stack shows the covered root while the path already holds the page above it.
        model.setReveal(owner: UUID()) { scrolls += 1; return true }
        model.showCurrentTrack(source: nil)
        #expect(scrolls == 0)
        #expect(model.isPlayerPagePresented)

        let cover = UUID()
        model.setReveal(owner: cover, page: .history) { false }
        model.setPath([], for: model.selection)
        model.clearReveal(owner: cover)
        model.showCurrentTrack(source: nil)
        #expect(scrolls == 1)
    }

    @Test func aReplacedPageKeepsItsReveal() {
        let model = NavigationModel()
        var scrolls = 0
        model.push(.playlist(browseId: "VLPL1"))
        model.setReveal(owner: UUID(), page: .playlist(browseId: "VLPL1")) { scrolls += 1; return true }
        model.replaceLast(.playlist(browseId: "VLPL2"))
        model.showCurrentTrack(source: nil)
        #expect(scrolls == 1)
    }

    @Test func revealsStayWithTheirSectionAndStackPosition() {
        let model = NavigationModel()
        var answered: [String] = []
        model.setReveal(owner: UUID()) { answered.append("home"); return true }
        model.select(.library)
        model.setReveal(owner: UUID()) { answered.append("library"); return true }
        model.showCurrentTrack(source: nil)
        model.select(.home)
        model.showCurrentTrack(source: nil)

        // The same page twice in one stack: the upper copy answers until it goes, then the lower one does.
        let album = Route.album(browseId: "MPREb1")
        let upper = UUID()
        let middle = UUID()
        model.push(album)
        model.setReveal(owner: UUID(), page: album) { answered.append("lower"); return true }
        model.push(.history)
        model.setReveal(owner: middle, page: .history) { true }
        model.push(album)
        model.setReveal(owner: upper, page: album) { answered.append("upper"); return true }
        model.clearReveal(owner: middle)
        model.showCurrentTrack(source: nil)
        model.setPath([album], for: model.selection)
        model.clearReveal(owner: upper)
        model.showCurrentTrack(source: nil)

        #expect(answered == ["library", "home", "upper", "lower"])
        #expect(!model.isPlayerPagePresented)
    }

    /// The sidebar's arrow keys replace the visible playlist, which can also sit lower in the same stack.
    @Test func replacingAPageLeavesTheCoveredCopyOfItItsReveal() {
        let model = NavigationModel()
        let playlist = Route.playlist(browseId: "VLPL1")
        var scrolls = 0
        model.push(playlist)
        model.setReveal(owner: UUID(), page: playlist) { scrolls += 1; return true }
        model.push(.album(browseId: "MPREb1"))
        model.push(playlist)
        let top = UUID()
        model.setReveal(owner: top, page: playlist) { false }
        model.replaceLast(.playlist(browseId: "VLPL2"))
        model.clearReveal(owner: top)
        model.setPath([playlist], for: model.selection)
        model.showCurrentTrack(source: playlist)
        #expect(scrolls == 1)
        #expect(!model.isPlayerPagePresented)
    }

    /// A rebuilt stack registers its pages top first.
    @Test func aRebuiltStackStillKnowsWhichCopyIsOnTop() {
        let model = NavigationModel()
        let playlist = Route.playlist(browseId: "VLPL1")
        var answered: [String] = []
        model.push(playlist)
        model.push(.album(browseId: "MPREb1"))
        model.push(playlist)
        let top = UUID()
        model.setReveal(owner: top, page: playlist) { answered.append("top"); return true }
        model.setReveal(owner: UUID(), page: playlist) { answered.append("lower"); return true }
        model.showCurrentTrack(source: nil)
        model.replaceLast(.playlist(browseId: "VLPL2"))
        model.clearReveal(owner: top)
        model.setPath([playlist], for: model.selection)
        model.showCurrentTrack(source: nil)
        #expect(answered == ["top", "lower"])
    }

    @Test func showCurrentTrackOpensTheSourceAndScrollsOnceLoaded() {
        let model = NavigationModel()
        model.setReveal(owner: UUID()) { false }
        model.showCurrentTrack(source: .playlist(browseId: "VLPL1"))
        #expect(model.path(for: model.selection) == [.playlist(browseId: "VLPL1")])
        #expect(model.isRevealPending)
        model.revealDone()
        #expect(!model.isRevealPending)
    }

    @Test func showCurrentTrackFallsBackToThePlayerPage() {
        let model = NavigationModel()
        model.showCurrentTrack(source: nil)
        #expect(model.isPlayerPagePresented)

        let onSource = NavigationModel()
        onSource.push(.playlist(browseId: "VLPL1"))
        onSource.showCurrentTrack(source: .playlist(browseId: "VLPL1"))
        #expect(onSource.path(for: onSource.selection).count == 1)
        #expect(onSource.isPlayerPagePresented)
    }

    @Test func togglePlayerPageOpensSwitchesAndCloses() {
        let model = NavigationModel()
        model.togglePlayerPage(.lyrics)
        #expect(model.isPlayerPagePresented && model.playerPageTab == .lyrics)
        model.togglePlayerPage(.upNext)
        #expect(model.isPlayerPagePresented && model.playerPageTab == .upNext)
        model.togglePlayerPage(.upNext)
        #expect(!model.isPlayerPagePresented)
    }

    @Test func thePlayerPageTabSurvivesClosingAndNavigation() {
        let model = NavigationModel()
        model.togglePlayerPage(.related)
        model.select(.library)
        model.push(.playlist(browseId: "VLPL1"))
        #expect(model.playerPageTab == .related)
        model.isPlayerPagePresented = true
        #expect(model.playerPageTab == .related)
    }

    @Test func showCurrentTrackOpensUpNextWhateverTabWasLast() {
        let model = NavigationModel()
        model.playerPageTab = .lyrics
        model.showCurrentTrack(source: nil)
        #expect(model.isPlayerPagePresented && model.playerPageTab == .upNext)
    }

    @Test func aClearedRevealIsNotCalledAndAnotherPushDropsThePendingReveal() {
        let model = NavigationModel()
        let owner = UUID()
        var scrolls = 0
        model.setReveal(owner: owner) { scrolls += 1; return true }
        model.clearReveal(owner: UUID())
        model.clearReveal(owner: owner)
        model.showCurrentTrack(source: .playlist(browseId: "VLPL1"))
        #expect(scrolls == 0)
        #expect(model.isRevealPending)
        model.push(.artist(channelId: "UC1"))
        #expect(!model.isRevealPending)
    }

    @Test func pushThenBackThenForward() {
        let model = NavigationModel()
        model.push(.album(browseId: "a"))
        model.push(.artist(channelId: "b"))
        model.back()
        #expect(model.path(for: .home) == [.album(browseId: "a")])
        #expect(model.canGoForward)
        model.forward()
        #expect(model.path(for: .home) == [.album(browseId: "a"), .artist(channelId: "b")])
        #expect(!model.canGoForward)
    }

    @Test func pushClearsForward() {
        let model = NavigationModel()
        model.push(.album(browseId: "a"))
        model.back()
        model.push(.artist(channelId: "b"))
        #expect(!model.canGoForward)
    }

    @Test func systemPopFeedsForward() {
        let model = NavigationModel()
        model.push(.album(browseId: "a"))
        model.push(.artist(channelId: "b"))
        model.setPath([], for: .home)
        #expect(model.canGoForward)
        model.forward()
        model.forward()
        #expect(model.path(for: .home) == [.album(browseId: "a"), .artist(channelId: "b")])
    }

    @Test func unrelatedPathReplacementClearsForward() {
        let model = NavigationModel()
        model.push(.album(browseId: "a"))
        model.back()
        model.setPath([.history], for: .home)
        #expect(!model.canGoForward)
    }

    @Test func reselectingPopsToRootAndRequestsScroll() {
        let model = NavigationModel()
        model.push(.album(browseId: "a"))
        model.back()
        model.push(.artist(channelId: "b"))
        model.select(.home)
        #expect(model.path(for: .home).isEmpty)
        #expect(model.canGoForward)
        #expect(model.scrollToTopRequests[.home] == 1)
        model.forward()
        #expect(model.path(for: .home) == [.artist(channelId: "b")])
    }

    @Test func reselectingAtRootKeepsForward() {
        let model = NavigationModel()
        model.push(.album(browseId: "a"))
        model.back()
        model.select(.home)
        #expect(model.canGoForward)
    }

    @Test func switchingSectionKeepsStacks() {
        let model = NavigationModel()
        model.push(.album(browseId: "a"))
        model.select(.explore)
        model.push(.explore(.charts))
        model.select(.home)
        #expect(model.path(for: .home) == [.album(browseId: "a")])
        #expect(model.path(for: .explore) == [.explore(.charts)])
    }

    @Test func backAndForwardCrossSections() {
        let model = NavigationModel()
        model.select(.library)
        model.select(.explore)
        model.select(.podcasts)
        #expect(model.canGoBack)
        model.back()
        #expect(model.selection == .explore)
        model.back()
        #expect(model.selection == .library)
        model.forward()
        model.forward()
        #expect(model.selection == .podcasts)
        #expect(!model.canGoForward)
    }

    @Test func backReturnsToTheVisitedSectionRatherThanDownTheRememberedStack() {
        let model = NavigationModel()
        model.push(.history)
        model.select(.explore)
        model.select(.home)
        model.back()
        #expect(model.selection == .explore)
        model.back()
        #expect(model.selection == .home)
        #expect(model.path(for: .home) == [.history])
    }

    @Test func aSearchFilterStepBackAfterASectionSwitchStaysInItsSection() {
        let model = NavigationModel()
        model.select(.explore)
        let all = Route.search(query: "a", filter: nil)
        model.push(all)
        model.push(.search(query: "a", filter: "songs"))
        #expect(model.isShowingSearch)
        model.setPath([all], for: .explore)
        #expect(model.selection == .explore)
        #expect(model.path(for: .explore) == [all])
        model.back()
        #expect(model.path(for: .explore) == [])
        model.back()
        #expect(model.selection == .home)
        #expect(!model.isShowingSearch)
    }

    @Test func signingOutDropsTheAccountScreensFromHistory() {
        let model = NavigationModel()
        model.select(.library)
        model.select(.explore)
        model.dropAccountRoutes()
        model.back()
        #expect(model.selection == .home)
        #expect(!model.canGoBack)
    }

    @Test func dropAccountRoutesTruncatesAndFallsBackFromLibrary() {
        let model = NavigationModel()
        model.push(.album(browseId: "a"))
        model.push(.playlist(browseId: Route.likedMusicBrowseId))
        model.push(.artist(channelId: "b"))
        model.select(.library)
        model.push(.library(section: nil))
        model.dropAccountRoutes()
        #expect(model.path(for: .home) == [.album(browseId: "a")])
        #expect(model.path(for: .library).isEmpty)
        #expect(model.selection == .home)
    }

    @Test func dropAccountRoutesLeavesPodcasts() {
        let model = NavigationModel()
        model.select(.podcasts)
        model.push(.podcast(browseId: "MPSPPLa"))
        model.dropAccountRoutes()
        #expect(model.path(for: .podcasts).isEmpty)
        #expect(model.selection == .home)
    }

    @Test func guestStartingPagePodcastsOpensHome() {
        let model = NavigationModel.restored(from: nil, isSignedIn: false, startingPage: .podcasts)
        #expect(model.selection == .home)
    }

    @Test func dropAccountRoutesFiltersForward() {
        let model = NavigationModel()
        model.push(.history)
        model.back()
        model.dropAccountRoutes()
        #expect(!model.canGoForward)
    }

    @Test func everyPlaylistIsAccountOnly() {
        #expect(Route.playlist(browseId: "VLPL123").requiresAccount)
        #expect(Route.history.requiresAccount)
        #expect(Route.more(browseId: "FEmusic_x", params: nil).requiresAccount)
    }

    @Test func dropAccountRoutesClearsLibraryPlaylists() {
        let model = NavigationModel()
        model.select(.library)
        model.push(.playlist(browseId: "VLPLx"))
        model.push(.album(browseId: "a"))
        model.back()
        model.dropAccountRoutes()
        model.select(.library)
        #expect(model.path(for: .library).isEmpty)
        #expect(!model.canGoForward)
    }

    @Test func replaceLastSwapsTheTopAndClearsForward() {
        let model = NavigationModel()
        model.push(.album(browseId: "a"))
        model.push(.search(query: "q", filter: nil))
        model.replaceLast(.search(query: "q", filter: "p"))
        #expect(model.path(for: .home) == [.album(browseId: "a"), .search(query: "q", filter: "p")])
        model.back()
        model.replaceLast(.artist(channelId: "b"))
        #expect(!model.canGoForward)
        #expect(model.path(for: .home) == [.artist(channelId: "b")])
    }

    @Test func replaceLastPushesOnAnEmptyStack() {
        let model = NavigationModel()
        model.replaceLast(.history)
        #expect(model.path(for: .home) == [.history])
    }

    @Test func dropIdentityRoutesTruncatesAtTheFirstAccountRouteAndClearsForward() {
        let model = NavigationModel()
        model.push(.explore(.charts))
        model.push(.search(query: "q", filter: nil))
        model.push(.album(browseId: "a"))
        model.push(.search(query: "r", filter: nil))
        model.back()
        model.dropIdentityRoutes()
        #expect(model.path(for: .home) == [.explore(.charts)])
        #expect(!model.canGoForward)
    }

    @Test func dropIdentityRoutesCutsForwardAtTheFirstAccountRoute() {
        let model = NavigationModel()
        model.push(.explore(.charts))
        model.push(.search(query: "q", filter: nil))
        model.push(.album(browseId: "a"))
        model.back()
        model.back()
        model.dropIdentityRoutes()
        #expect(model.path(for: .home) == [.explore(.charts)])
        #expect(!model.canGoForward)
    }

    @Test func signOutDropsSearchRoutes() {
        let model = NavigationModel()
        model.push(.search(query: "q", filter: nil))
        model.dropAccountRoutes()
        #expect(model.path(for: .home).isEmpty)
    }

    @Test func requestingANewPlaylistCountsEveryRequest() {
        let model = NavigationModel()
        #expect(model.newPlaylistRequests == 0)
        model.requestNewPlaylist()
        model.requestNewPlaylist()
        #expect(model.newPlaylistRequests == 2)
    }

    @Test func newPlaylistRequestCarriesTheSongsAndResets() {
        let model = NavigationModel()
        model.requestNewPlaylist(videoIds: ["a", "b"])
        #expect(model.pendingPlaylistVideoIds == ["a", "b"] && model.newPlaylistRequests == 1)
        model.requestNewPlaylist()
        #expect(model.pendingPlaylistVideoIds.isEmpty)
    }

    @Test func pushAndReplaceLastClosePlayerPage() {
        let model = NavigationModel()
        model.isPlayerPagePresented = true
        model.push(.history)
        #expect(!model.isPlayerPagePresented)
        model.isPlayerPagePresented = true
        model.replaceLast(.history)
        #expect(!model.isPlayerPagePresented)
    }

    @Test func sidebarAndTopBarNavigationClosePlayerPage() {
        let model = NavigationModel()
        model.push(.history)
        model.isPlayerPagePresented = true
        model.back()
        #expect(!model.isPlayerPagePresented)
        #expect(model.path(for: model.selection) == [.history])

        model.isPlayerPagePresented = true
        model.select(.library)
        #expect(!model.isPlayerPagePresented)
        #expect(model.selection == .library)

        model.isPlayerPagePresented = true
        model.forward()
        #expect(!model.isPlayerPagePresented)
    }

    @Test func backFromPodcastsReturnsToHistoryAndANewVisitClearsForward() {
        let model = NavigationModel()
        model.select(.library)
        model.push(.history)
        model.select(.podcasts)
        model.back()
        #expect(model.selection == .library)
        #expect(model.path(for: .library) == [.history])
        model.forward()
        #expect(model.selection == .podcasts)
        model.back()
        model.select(.explore)
        #expect(!model.canGoForward)
    }

    @Test(arguments: SidebarSection.allCases)
    func searchFromAnySectionCanBeLeftAndReturnedTo(section: SidebarSection) {
        let model = NavigationModel()
        model.select(section)
        let search = Route.search(query: "q", filter: nil)
        model.push(search)
        #expect(model.isShowingSearch)
        let other: SidebarSection = section == .explore ? .home : .explore
        model.select(other)
        #expect(!model.isShowingSearch)
        model.back()
        #expect(model.selection == section && model.isShowingSearch)
        model.back()
        #expect(model.selection == section && !model.isShowingSearch)
        #expect(model.path(for: section).isEmpty)
    }

    @Test func aPageOpenedFromSearchStillHighlightsNoSidebarRow() {
        let model = NavigationModel()
        model.push(.search(query: "q", filter: nil))
        model.push(.album(browseId: "a"))
        #expect(model.isShowingSearch)
    }

    @Test func signingOutLeavesNoBackStepThatShowsTheSameScreen() {
        let model = NavigationModel()
        model.select(.explore)
        model.select(.library)
        model.select(.explore)
        model.select(.home)
        model.dropAccountRoutes()
        model.back()
        #expect(model.selection == .explore)
        model.back()
        #expect(model.selection == .home)
    }

    @Test func aSnapshotWithSeveralStacksFromTheOldFormatRestores() {
        let json = #"{"version":1,"section":{"library":{}},"isSignedIn":true,"paths":[{"library":{}},[{"playlist":{"browseId":"VLp"}}],{"home":{}},[{"album":{"browseId":"a"}}]]}"#
        let model = NavigationModel.restored(from: Data(json.utf8), isSignedIn: true, isLaunch: false)
        #expect(model.selection == .library)
        #expect(model.path(for: .library) == [.playlist(browseId: "VLp")])
        #expect(model.path(for: .home) == [.album(browseId: "a")])
        #expect(!model.canGoForward)
    }

    @Test func systemPopOnARestoredStackFeedsForward() throws {
        let data = try saved { model in
            model.push(.explore(.charts))
            model.push(.album(browseId: "a"))
        }
        let model = NavigationModel.restored(from: data, isSignedIn: true)
        model.setPath([.explore(.charts)], for: .home)
        #expect(model.canGoForward)
        model.back()
        #expect(model.path(for: .home).isEmpty)
    }

    private func saved(signedIn: Bool = true, build: (NavigationModel) -> Void) throws -> Data {
        let model = NavigationModel()
        build(model)
        return try JSONEncoder().encode(model.snapshot(isSignedIn: signedIn))
    }

    @Test func restoreRoundTripsSectionAndStacks() throws {
        let data = try saved { model in
            model.push(.explore(.charts))
            model.push(.album(browseId: "a"))
            model.select(.library)
            model.push(.playlist(browseId: "p"))
        }
        let model = NavigationModel.restored(from: data, isSignedIn: true)
        #expect(model.selection == .library)
        #expect(model.path(for: .library) == [.playlist(browseId: "p")])
        #expect(model.path(for: .home).isEmpty)
        #expect(!model.canGoForward)
        model.back()
        #expect(model.path(for: .library).isEmpty)
    }

    @Test func relaunchRestoresOnlyTheActiveSection() throws {
        let data = try saved { model in
            model.push(.album(browseId: "a"))
            model.select(.explore)
            model.push(.explore(.charts))
        }
        let model = NavigationModel.restored(from: data, isSignedIn: true)
        #expect(model.selection == .explore)
        #expect(model.path(for: .explore) == [.explore(.charts)])
        #expect(model.path(for: .home).isEmpty)
    }

    @Test func reopenKeepsEveryStack() throws {
        let data = try saved { model in
            model.push(.album(browseId: "a"))
            model.select(.explore)
            model.push(.explore(.charts))
        }
        let model = NavigationModel.restored(from: data, isSignedIn: true, startingPage: nil, isLaunch: false)
        #expect(model.selection == .explore)
        #expect(model.path(for: .home) == [.album(browseId: "a")])
        #expect(model.path(for: .explore) == [.explore(.charts)])
    }

    @Test func backAfterRestoreWalksTheStack() throws {
        let data = try saved { model in
            model.push(.explore(.charts))
            model.push(.album(browseId: "a"))
        }
        let model = NavigationModel.restored(from: data, isSignedIn: true)
        model.back()
        #expect(model.path(for: .home) == [.explore(.charts)])
        model.back()
        #expect(model.path(for: .home).isEmpty)
    }

    @Test func signedInSnapshotRestoredAsGuestDropsAccountRoutes() throws {
        let data = try saved { model in
            model.push(.album(browseId: "a"))
            model.push(.playlist(browseId: "p"))
            model.select(.library)
            model.push(.history)
        }
        let model = NavigationModel.restored(from: data, isSignedIn: false)
        #expect(model.selection == .home)
        #expect(model.path(for: .library).isEmpty)
        #expect(model.path(for: .home).isEmpty)
    }

    @Test func reopenWhileSignedOutDropsAccountRoutes() throws {
        let data = try saved { model in
            model.push(.album(browseId: "a"))
            model.push(.playlist(browseId: "p"))
            model.select(.library)
            model.push(.history)
        }
        let model = NavigationModel.restored(from: data, isSignedIn: false, startingPage: nil, isLaunch: false)
        #expect(model.selection == .home)
        #expect(model.path(for: .home) == [.album(browseId: "a")])
        #expect(model.path(for: .library).isEmpty)
    }

    @Test func guestSnapshotRestoredSignedInDropsIdentityRoutes() throws {
        let data = try saved(signedIn: false) { model in
            model.push(.album(browseId: "a"))
            model.push(.search(query: "q", filter: nil))
        }
        let model = NavigationModel.restored(from: data, isSignedIn: true)
        #expect(model.path(for: .home) == [.album(browseId: "a")])
    }

    @Test func snapshotSavedWithLegacyAccountIndexStillRestores() {
        let json = #"{"version":1,"section":{"home":{}},"isSignedIn":true,"authUserIndex":1,"paths":[{"home":{}},[{"history":{}}]]}"#
        let model = NavigationModel.restored(from: Data(json.utf8), isSignedIn: true)
        #expect(model.selection == .home)
        #expect(model.path(for: .home) == [.history])
    }

    @Test func unreadableVersionedOrDeepSnapshotsStartAtHome() throws {
        let deep = NavigationModel.Snapshot(section: .explore, paths: [.explore: Array(repeating: .history, count: NavigationModel.maxRestoredDepth + 1)], isSignedIn: true)
        var future = deep
        future.paths = [:]
        future.version = 2
        for data in [Data("junk".utf8), try JSONEncoder().encode(deep), try JSONEncoder().encode(future), nil] {
            let model = NavigationModel.restored(from: data, isSignedIn: true)
            #expect(model.selection == .home)
            #expect(model.path(for: .explore).isEmpty)
        }
    }
}

@MainActor
struct StartingPageTests {
    private func saved(build: (NavigationModel) -> Void) throws -> Data {
        let model = NavigationModel()
        build(model)
        return try JSONEncoder().encode(model.snapshot(isSignedIn: true))
    }

    @Test func startingPageOpensAtTheRootOfItsSection() throws {
        let data = try saved { model in
            model.push(.album(browseId: "a"))
            model.select(.explore)
            model.push(.explore(.charts))
        }
        let model = NavigationModel.restored(from: data, isSignedIn: true, startingPage: .home)
        #expect(model.selection == .home)
        #expect(model.path(for: .home).isEmpty)
        #expect(model.path(for: .explore).isEmpty)
    }

    @Test func startingPageOnReopenKeepsOtherStacks() throws {
        let data = try saved { model in
            model.select(.explore)
            model.push(.explore(.charts))
        }
        let model = NavigationModel.restored(from: data, isSignedIn: true, startingPage: .home, isLaunch: false)
        #expect(model.selection == .home)
        #expect(model.path(for: .explore) == [.explore(.charts)])
    }

    @Test func noStartingPageReopensTheLastSection() throws {
        let data = try saved { model in
            model.select(.explore)
            model.push(.explore(.charts))
        }
        let model = NavigationModel.restored(from: data, isSignedIn: true, startingPage: nil)
        #expect(model.selection == .explore)
        #expect(model.path(for: .explore) == [.explore(.charts)])
    }

    @Test func startingPageAppliesWithoutASnapshot() {
        let model = NavigationModel.restored(from: nil, isSignedIn: true, startingPage: .library)
        #expect(model.selection == .library)
    }

    @Test func guestStartingOnLibraryOpensHome() {
        let model = NavigationModel.restored(from: nil, isSignedIn: false, startingPage: .library)
        #expect(model.selection == .home)
    }

    @Test(arguments: SidebarSection.allCases)
    func sectionPreferenceRoundTrips(_ section: SidebarSection) {
        #expect(SidebarSection(preference: section.preference) == section)
    }

    @Test func preferenceValuesMatchTheSettingsStore() {
        #expect(SidebarSection.allCases.map(\.preference) == Preferences.startingPages)
    }

    @Test func unknownStartingPageIsNil() {
        #expect(SidebarSection(preference: "last") == nil)
        #expect(SidebarSection(preference: nil) == nil)
    }

    @Test func findFocusesTheFilterWhenThePageHasOneAndSearchOtherwise() {
        let model = NavigationModel()
        model.requestFind()
        #expect(model.searchFocusRequests == 1)
        #expect(model.filterFocusRequests == 0)

        model.setFilter(owner: UUID())
        model.isPlayerPagePresented = true
        model.requestFind()
        #expect(model.filterFocusRequests == 1)
        #expect(model.searchFocusRequests == 1)
        #expect(!model.isPlayerPagePresented)
    }

    @Test func aStaleFilterOwnerDoesNotClearTheCurrentOne() {
        let model = NavigationModel()
        let old = UUID()
        let current = UUID()
        model.setFilter(owner: old)
        model.setFilter(owner: current)
        model.clearFilter(owner: old)
        #expect(model.filterOwner == current)
        model.clearFilter(owner: current)
        #expect(!model.hasPageFilter)
    }

    @Test func editingTextCoversSearchAndFilter() {
        let model = NavigationModel()
        #expect(!model.isEditingText)
        model.isFilterFocused = true
        #expect(model.isEditingText)
        model.isFilterFocused = false
        model.isSearchFocused = true
        #expect(model.isEditingText)
    }
}

@MainActor
struct FullScreenPlayerTests {
    @Test func enterOpensThePageAndLeaveClosesItAgain() {
        let model = NavigationModel()
        model.toggleFullScreenPlayer()
        #expect(model.isFullScreenPlayer)
        #expect(model.isPlayerPagePresented)
        model.toggleFullScreenPlayer()
        #expect(!model.isFullScreenPlayer)
        #expect(!model.isPlayerPagePresented)
        #expect(model.fullScreenRequests == 2)
    }

    @Test func leaveRestoresTheOpenTab() {
        let model = NavigationModel()
        model.togglePlayerPage(.lyrics)
        model.toggleFullScreenPlayer()
        model.playerPageTab = .upNext
        model.leaveFullScreenPlayer()
        #expect(model.isPlayerPagePresented)
        #expect(model.playerPageTab == .lyrics)
        #expect(!model.isFullScreenPlayer)
    }

    @Test func closingThePageEndsTheModeWithoutARequestOrRestore() {
        let model = NavigationModel()
        model.togglePlayerPage(.lyrics)
        model.toggleFullScreenPlayer()
        model.playerPageTab = .related
        model.isPlayerPagePresented = false
        #expect(!model.isFullScreenPlayer)
        #expect(model.playerPageTab == .related)
        #expect(model.fullScreenRequests == 1)
    }

    @Test func otherNavigationEndsTheMode() {
        let actions: [(NavigationModel) -> Void] = [
            { $0.select(.library) }, { $0.push(.playlist(browseId: "VLPL1")) }, { $0.back() },
            { $0.showCurrentTrack(source: nil) }, { $0.requestFind() },
        ]
        for action in actions {
            let model = NavigationModel()
            model.toggleFullScreenPlayer()
            action(model)
            #expect(!model.isFullScreenPlayer)
        }
    }

    @Test func leaveIsIdempotentAndANoOpWhileOff() {
        let model = NavigationModel()
        model.leaveFullScreenPlayer()
        #expect(model.fullScreenRequests == 0)
        model.toggleFullScreenPlayer()
        model.leaveFullScreenPlayer()
        model.leaveFullScreenPlayer()
        #expect(model.fullScreenRequests == 2)
    }

    @Test func switchingTabsKeepsTheMode() {
        let model = NavigationModel()
        model.toggleFullScreenPlayer()
        model.togglePlayerPage(.lyrics)
        #expect(model.isFullScreenPlayer)
    }

    @Test func aNewModeRecordsTheCurrentState() {
        let model = NavigationModel()
        model.toggleFullScreenPlayer()
        model.isPlayerPagePresented = false
        model.togglePlayerPage(.related)
        model.toggleFullScreenPlayer()
        model.leaveFullScreenPlayer()
        #expect(model.isPlayerPagePresented)
        #expect(model.playerPageTab == .related)
    }

    @Test func enteringAndLeavingKeepsTheNavigationState() {
        let model = NavigationModel()
        model.select(.library)
        model.push(.playlist(browseId: "VLPL1"))
        model.back()
        model.toggleFullScreenPlayer()
        model.leaveFullScreenPlayer()
        #expect(model.selection == .library)
        #expect(model.path(for: .library).isEmpty)
        #expect(model.canGoForward)
    }
}
