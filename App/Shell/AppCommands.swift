import Catalog
import SwiftUI

struct AppCommands: Commands {
    let nowPlaying: NowPlayingModel
    let updates: UpdateController?
    let showMainWindow: @MainActor () -> Void
    @FocusedValue(\.navigation) private var navigation: NavigationModel?
    @FocusedValue(\.reorderSelection) private var reorder: ReorderAction?

    private var hasSong: Bool { nowPlaying.player.song != nil }
    /// A disabled item does not take its key, so the text field gets ⌘←, ⌘→ and friends.
    private var isEditingText: Bool { navigation?.isEditingText == true }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if let updates {
                Button("Check for Updates…", action: updates.checkForUpdates)
                    .disabled(!updates.canCheckForUpdates)
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Playlist…") { navigation?.requestNewPlaylist() }
                .keyboardShortcut("n")
                .disabled(navigation == nil)
        }
        CommandGroup(replacing: .printItem) {}
        CommandGroup(replacing: .saveItem) {}
        CommandGroup(after: .sidebar) {
            Button(navigation?.isFullScreenPlayer == true ? "Exit Full Screen Player" : "Full Screen Player") {
                navigation?.toggleFullScreenPlayer()
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .disabled(navigation == nil)
        }
        CommandGroup(before: .windowList) {
            Button { showMainWindow() } label: { Text(verbatim: "RutaWave") }
                .keyboardShortcut("0")
        }
        CommandMenu("Go") {
            Button("Back") { navigation?.back() }
                .keyboardShortcut("[")
                .disabled(navigation?.canGoBack != true)
            Button("Forward") { navigation?.forward() }
                .keyboardShortcut("]")
                .disabled(navigation?.canGoForward != true)
            Divider()
            ForEach(SidebarSection.allCases, id: \.self) { section in
                Button(String(localized: section.title)) { navigation?.select(section) }
                    .keyboardShortcut(KeyEquivalent(section.shortcutDigit))
                    .disabled(navigation == nil)
            }
            Divider()
            Button(navigation?.hasPageFilter == true ? "Filter" : "Search") { navigation?.requestFind() }
                .keyboardShortcut("f")
                .disabled(navigation == nil)
            if navigation?.hasPageFilter == true {
                Button("Search") { navigation?.requestSearchFocus() }
                    .keyboardShortcut("l")
            }
        }
        CommandMenu("Controls") {
            Group {
                Button("Play / Pause", action: nowPlaying.togglePlay)
                    .help("Space")
                Button("Previous", action: nowPlaying.previous)
                    .keyboardShortcut(.leftArrow)
                    .disabled(isEditingText)
                Button("Next", action: nowPlaying.next)
                    .keyboardShortcut(.rightArrow)
                    .disabled(isEditingText)
                Button("Seek Back 10 Seconds") { nowPlaying.skip(by: -10) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
                    .disabled(isEditingText)
                Button("Seek Forward 10 Seconds") { nowPlaying.skip(by: 10) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
                    .disabled(isEditingText)
                Divider()
                Button("Volume Up") { nowPlaying.adjustVolume(steps: 1) }
                    .keyboardShortcut(.upArrow)
                    .disabled(isEditingText)
                Button("Volume Down") { nowPlaying.adjustVolume(steps: -1) }
                    .keyboardShortcut(.downArrow)
                    .disabled(isEditingText)
                // A disabled item does not take its key, so ⌥⌘↓ moves rows while a list has a reorderable selection.
                Button("Mute", action: nowPlaying.toggleMute)
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                    .disabled(reorder != nil)
                Divider()
                Button("Repeat", action: nowPlaying.cycleRepeat)
                    .keyboardShortcut("r")
                Button("Shuffle", action: nowPlaying.toggleShuffle)
                    .keyboardShortcut("s")
                Button("Like", action: nowPlaying.toggleLike)
                    .keyboardShortcut("l", modifiers: [.command, .option])
                Button("Dislike", action: nowPlaying.toggleDislike)
                    .keyboardShortcut("d", modifiers: [.command, .option])
            }
            .disabled(!hasSong)
            Divider()
            Button("Move Up") { reorder?.up() }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(reorder == nil)
            Button("Move Down") { reorder?.down() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(reorder == nil)
            Divider()
            Button("Player Page") { navigation?.isPlayerPagePresented.toggle() }
                .keyboardShortcut("p")
                .disabled(navigation == nil)
            Button("Up Next") { navigation?.togglePlayerPage(.upNext) }
                .keyboardShortcut("u", modifiers: [.command, .option])
                .disabled(navigation == nil)
            // ⌘L, Apple Music's key for this, already focuses search here.
            Button("Show Current Track") { navigation?.showCurrentTrack(source: nowPlaying.sourceRoute) }
                .keyboardShortcut("j")
                .disabled(navigation == nil || !hasSong)
        }
    }
}
