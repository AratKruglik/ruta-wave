import Foundation
import Observation
import SharedKernel

enum PlayerPageTab: CaseIterable, Hashable {
    case upNext, lyrics, related
}

@MainActor @Observable
final class NavigationModel {
    private(set) var selection: SidebarSection = .home
    var isPlayerPagePresented = false {
        didSet { if !isPlayerPagePresented { fullScreenPlayerReturn = nil } }
    }
    /// The page state Full Screen Player restores on leaving; nil while the mode is off.
    private var fullScreenPlayerReturn: (isPresented: Bool, tab: PlayerPageTab)?
    /// Bumped whenever the window should follow `isFullScreenPlayer` into or out of native full screen.
    private(set) var fullScreenRequests = 0
    /// Kept for the window's session only; not part of `Snapshot`.
    var playerPageTab: PlayerPageTab = .upNext
    private(set) var scrollToTopRequests: [SidebarSection: Int] = [:]
    private(set) var searchFocusRequests = 0
    private(set) var newPlaylistRequests = 0
    private(set) var pendingPlaylistVideoIds: [VideoID] = []
    var isSearchFocused = false
    var isFilterFocused = false
    private(set) var filterFocusRequests = 0
    /// The visible page's filter field; a page without one leaves it nil and ⌘F falls back to search.
    private(set) var filterOwner: UUID?
    /// Set when "Show current track" opened the playback source; the page scrolls to the playing row once it lists it.
    private(set) var isRevealPending = false
    @ObservationIgnored private var reveal: (owner: UUID, scroll: @MainActor () -> Bool)?
    private var paths: [SidebarSection: [Route]] = [:]
    /// The first route is the next one forward.
    private var forwardRoutes: [SidebarSection: [Route]] = [:]

    /// What survives a relaunch: the section and each section's back stack. Forward stacks and the player page do not.
    struct Snapshot: Codable, Equatable {
        var version = 1
        var section: SidebarSection
        var paths: [SidebarSection: [Route]]
        var isSignedIn: Bool
    }

    static let maxRestoredDepth = 32

    func snapshot(isSignedIn: Bool) -> Snapshot {
        Snapshot(section: selection, paths: paths.filter { !$0.value.isEmpty }, isSignedIn: isSignedIn)
    }

    /// Anything unreadable, of another version or implausibly deep starts at Home. Routes that belonged to another
    /// identity than the current one are dropped with the same rules sign-out uses.
    /// A launch keeps only the active section's stack, so a sidebar click never lands on a stale page; a window reopen
    /// keeps every stack. A `startingPage` opens at the root of that section.
    static func restored(
        from data: Data?, isSignedIn: Bool, startingPage: SidebarSection? = nil, isLaunch: Bool = true
    ) -> NavigationModel {
        let model = NavigationModel()
        if let data, let saved = try? JSONDecoder().decode(Snapshot.self, from: data), saved.version == 1,
           saved.paths.values.allSatisfy({ $0.count <= maxRestoredDepth }) {
            model.selection = saved.section
            model.paths = isLaunch ? saved.paths.filter { $0.key == saved.section } : saved.paths
            if saved.isSignedIn, !isSignedIn {
                model.dropAccountRoutes()
            } else if saved.isSignedIn != isSignedIn {
                model.dropIdentityRoutes()
            }
        }
        if let startingPage {
            model.selection = startingPage.requiresAccount && !isSignedIn ? .home : startingPage
            if isLaunch { model.paths = [:] }
            model.paths[model.selection] = []
        }
        return model
    }

    var canGoBack: Bool { !path(for: selection).isEmpty }
    var canGoForward: Bool { !(forwardRoutes[selection] ?? []).isEmpty }

    func path(for section: SidebarSection) -> [Route] {
        paths[section] ?? []
    }

    func setPath(_ newPath: [Route], for section: SidebarSection) {
        let old = path(for: section)
        if newPath.count < old.count, old.starts(with: newPath) {
            forwardRoutes[section] = Array(old[newPath.count...]) + (forwardRoutes[section] ?? [])
        } else if newPath != old {
            forwardRoutes[section] = []
        }
        paths[section] = newPath
    }

    func select(_ section: SidebarSection) {
        isPlayerPagePresented = false
        if section == selection {
            popToRoot(section)
        } else {
            selection = section
        }
    }

    func push(_ route: Route) {
        isPlayerPagePresented = false
        isRevealPending = false
        paths[selection, default: []].append(route)
        forwardRoutes[selection] = []
    }

    /// A filter change swaps the page instead of stacking another one.
    func replaceLast(_ route: Route) {
        isPlayerPagePresented = false
        var current = path(for: selection)
        guard !current.isEmpty else {
            push(route)
            return
        }
        current[current.count - 1] = route
        paths[selection] = current
        forwardRoutes[selection] = []
    }

    /// The visible page's way to scroll to the playing row; `scroll` returns false when the page does not list it.
    func setReveal(owner: UUID, scroll: @escaping @MainActor () -> Bool) {
        reveal = (owner, scroll)
    }

    func clearReveal(owner: UUID) {
        if reveal?.owner == owner { reveal = nil }
    }

    func revealDone() {
        isRevealPending = false
    }

    /// The visible page scrolls to the playing row if it lists it; otherwise the playback source opens and scrolls once
    /// loaded; with no source page, the player page opens.
    func showCurrentTrack(source: Route?) {
        isPlayerPagePresented = false
        if reveal?.scroll() == true { return }
        if let source, path(for: selection).last != source {
            push(source)
            isRevealPending = true
        } else {
            playerPageTab = .upNext
            isPlayerPagePresented = true
        }
    }

    /// Opens the page on `tab`, or closes it when it already shows that tab.
    func togglePlayerPage(_ tab: PlayerPageTab) {
        if isPlayerPagePresented, playerPageTab == tab {
            isPlayerPagePresented = false
        } else {
            playerPageTab = tab
            isPlayerPagePresented = true
        }
    }

    var isFullScreenPlayer: Bool { fullScreenPlayerReturn != nil }

    func toggleFullScreenPlayer() {
        if isFullScreenPlayer {
            leaveFullScreenPlayer()
        } else {
            fullScreenPlayerReturn = (isPlayerPagePresented, playerPageTab)
            isPlayerPagePresented = true
            fullScreenRequests += 1
        }
    }

    func leaveFullScreenPlayer() {
        guard let saved = fullScreenPlayerReturn else { return }
        // Cleared first so the restore below is not read as the page closing another way.
        fullScreenPlayerReturn = nil
        playerPageTab = saved.tab
        isPlayerPagePresented = saved.isPresented
        fullScreenRequests += 1
    }

    var isEditingText: Bool { isSearchFocused || isFilterFocused }
    var hasPageFilter: Bool { filterOwner != nil }

    func setFilter(owner: UUID) {
        filterOwner = owner
    }

    func clearFilter(owner: UUID) {
        if filterOwner == owner { filterOwner = nil }
    }

    /// ⌘F: the page's filter when it has one, otherwise search.
    func requestFind() {
        if filterOwner != nil {
            isPlayerPagePresented = false
            filterFocusRequests += 1
        } else {
            requestSearchFocus()
        }
    }

    func requestSearchFocus() {
        isPlayerPagePresented = false
        searchFocusRequests += 1
    }

    func requestNewPlaylist(videoIds: [VideoID] = []) {
        pendingPlaylistVideoIds = videoIds
        newPlaylistRequests += 1
    }

    /// With the player page open, Back only closes it.
    func back() {
        if isPlayerPagePresented {
            isPlayerPagePresented = false
            return
        }
        guard let route = paths[selection]?.popLast() else { return }
        forwardRoutes[selection, default: []].insert(route, at: 0)
    }

    func forward() {
        isPlayerPagePresented = false
        guard var queued = forwardRoutes[selection], !queued.isEmpty else { return }
        let route = queued.removeFirst()
        forwardRoutes[selection] = queued
        paths[selection, default: []].append(route)
    }

    func dropAccountRoutes() {
        for section in SidebarSection.allCases where section.requiresAccount {
            paths[section] = []
            forwardRoutes[section] = []
        }
        dropRoutes(where: \.requiresAccount)
        if selection.requiresAccount { selection = .home }
    }

    func dropIdentityRoutes() {
        dropRoutes(where: \.requiresAccount)
    }

    /// Truncates each stack at the first match, because later pages were reached through it.
    /// Forward entries follow the same rule: a truncated back path clears them, otherwise they are cut at the first match.
    private func dropRoutes(where isDropped: (Route) -> Bool) {
        for section in SidebarSection.allCases {
            if let index = path(for: section).firstIndex(where: isDropped) {
                paths[section] = Array(path(for: section)[..<index])
                forwardRoutes[section] = []
            } else if let forward = forwardRoutes[section], let index = forward.firstIndex(where: isDropped) {
                forwardRoutes[section] = Array(forward[..<index])
            }
        }
    }

    private func popToRoot(_ section: SidebarSection) {
        setPath([], for: section)
        scrollToTopRequests[section, default: 0] += 1
    }
}
