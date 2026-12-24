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
    /// Ordered by `position`, the page's index in its stack (-1 for a root).
    /// A page covered by a pushed one gets no second `onAppear` after Back, so its registration has to outlive the cover.
    /// The page names itself: a rebuilt stack shows covered pages too, when the current path is not theirs.
    @ObservationIgnored private var reveals: [(owner: UUID, section: SidebarSection, page: Route?, position: Int, scroll: @MainActor () -> Bool)] = []
    private struct Location: Equatable {
        var section: SidebarSection
        var path: [Route]
    }

    private var paths: [SidebarSection: [Route]] = [:]
    /// Screens visited across sections, the newest last. Not restored after a relaunch.
    private var backLocations: [Location] = []
    /// The first location is the next one forward.
    private var forwardLocations: [Location] = []
    private var currentLocation: Location { Location(section: selection, path: path(for: selection)) }

    /// What survives a relaunch: the section and each section's back stack. History and the player page do not.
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

    var canGoBack: Bool { !backLocations.isEmpty || !path(for: selection).isEmpty }
    var canGoForward: Bool { !forwardLocations.isEmpty }
    /// A search page, or one opened from it, belongs to no sidebar row.
    var isShowingSearch: Bool {
        path(for: selection).contains { if case .search = $0 { true } else { false } }
    }

    func path(for section: SidebarSection) -> [Route] {
        paths[section] ?? []
    }

    /// The stack's own changes. A shorter path is the system Back, with or without a recorded visit to return to.
    func setPath(_ newPath: [Route], for section: SidebarSection) {
        changePath(newPath, for: section, popsAsBack: true)
    }

    private func changePath(_ newPath: [Route], for section: SidebarSection, popsAsBack: Bool) {
        let old = path(for: section)
        guard newPath != old else { return }
        if section == selection {
            let isPop = newPath.count < old.count && old.starts(with: newPath)
            if isPop, let index = earlierVisit(of: Location(section: section, path: newPath)) {
                forwardLocations = Array(backLocations[(index + 1)...]) + [currentLocation] + forwardLocations
                backLocations.removeSubrange(index...)
            } else if isPop, popsAsBack {
                forwardLocations.insert(currentLocation, at: 0)
            } else {
                record()
            }
        }
        paths[section] = newPath
    }

    func select(_ section: SidebarSection) {
        isPlayerPagePresented = false
        if section == selection {
            popToRoot(section)
        } else {
            record()
            selection = section
        }
    }

    func push(_ route: Route) {
        isPlayerPagePresented = false
        isRevealPending = false
        record()
        paths[selection, default: []].append(route)
    }

    /// A filter change swaps the page instead of stacking another one.
    func replaceLast(_ route: Route) {
        isPlayerPagePresented = false
        var current = path(for: selection)
        guard !current.isEmpty else {
            push(route)
            return
        }
        // A page reused for the new route gets no second `onAppear`.
        let replaced = current[current.count - 1]
        if let index = reveals.lastIndex(where: {
            $0.section == selection && $0.page == replaced && $0.position == current.count - 1
        }) {
            reveals[index].page = route
        }
        current[current.count - 1] = route
        paths[selection] = current
        forwardLocations = []
    }

    /// A page's way to scroll to the playing row; `scroll` returns false when the page does not list it.
    /// `page` is the route the page was pushed with, nil for a section root.
    func setReveal(owner: UUID, page: Route? = nil, scroll: @escaping @MainActor () -> Bool) {
        clearReveal(owner: owner)
        // A rebuilt stack appears top first, so the order of calls says nothing about the order of pages.
        let copies = path(for: selection).indices.filter { path(for: selection)[$0] == page }
        let taken = reveals.filter { $0.section == selection && $0.page == page }.map(\.position)
        let position = copies.last { !taken.contains($0) } ?? copies.last ?? -1
        let index = reveals.firstIndex { $0.section == selection && $0.position > position } ?? reveals.endIndex
        reveals.insert((owner, selection, page, position, scroll), at: index)
    }

    func clearReveal(owner: UUID) {
        reveals.removeAll { $0.owner == owner }
    }

    func revealDone() {
        isRevealPending = false
    }

    /// The visible page scrolls to the playing row if it lists it; otherwise the playback source opens and scrolls once
    /// loaded; with no source page, the player page opens.
    func showCurrentTrack(source: Route?) {
        isPlayerPagePresented = false
        if reveals.last(where: { $0.section == selection && $0.page == path(for: selection).last })?.scroll() == true { return }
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
        // A restored stack has no history, so Back walks the stack itself.
        var target = currentLocation
        if let visited = backLocations.popLast() {
            target = visited
        } else if target.path.popLast() == nil {
            return
        }
        forwardLocations.insert(currentLocation, at: 0)
        show(target)
    }

    func forward() {
        isPlayerPagePresented = false
        guard !forwardLocations.isEmpty else { return }
        let target = forwardLocations.removeFirst()
        backLocations.append(currentLocation)
        show(target)
    }

    func dropAccountRoutes() {
        for section in SidebarSection.allCases where section.requiresAccount {
            paths[section] = []
        }
        dropRoutes(where: \.requiresAccount)
        if selection.requiresAccount { selection = .home }
        dropLocations { $0.section.requiresAccount || $0.path.contains(where: \.requiresAccount) }
    }

    func dropIdentityRoutes() {
        dropRoutes(where: \.requiresAccount)
        dropLocations { $0.path.contains(where: \.requiresAccount) }
    }

    /// Truncates each stack at the first match, because later pages were reached through it.
    private func dropRoutes(where isDropped: (Route) -> Bool) {
        for section in SidebarSection.allCases {
            if let index = path(for: section).firstIndex(where: isDropped) {
                paths[section] = Array(path(for: section)[..<index])
            }
        }
    }

    private func dropLocations(where isDropped: (Location) -> Bool) {
        backLocations.removeAll(where: isDropped)
        forwardLocations.removeAll(where: isDropped)
        backLocations = backLocations.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
        forwardLocations = forwardLocations.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
        while backLocations.last == currentLocation { backLocations.removeLast() }
        while forwardLocations.first == currentLocation { forwardLocations.removeFirst() }
    }

    private func record() {
        if backLocations.last != currentLocation { backLocations.append(currentLocation) }
        forwardLocations = []
    }

    /// The latest visit to `target` with nothing but its own section in between.
    private func earlierVisit(of target: Location) -> Int? {
        for index in backLocations.indices.reversed() {
            if backLocations[index].section != target.section { return nil }
            if backLocations[index] == target { return index }
        }
        return nil
    }

    private func show(_ location: Location) {
        selection = location.section
        paths[location.section] = location.path
    }

    private func popToRoot(_ section: SidebarSection) {
        changePath([], for: section, popsAsBack: false)
        scrollToTopRequests[section, default: 0] += 1
    }
}
