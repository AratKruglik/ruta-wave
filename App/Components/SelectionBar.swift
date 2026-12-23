import AppKit
import Catalog
import SwiftUI
import TipKit

extension Binding where Value == TrackSelection {
    /// The row's selection state. ⇧ extends from the anchor over `order`.
    /// `key` overrides `song.rowKey` where the same song can sit in the list twice (History).
    func row(for song: Track, key: String? = nil, order: [String], songs: [Track] = []) -> RowSelection {
        let selection = wrappedValue
        let key = key ?? song.rowKey
        return RowSelection(
            isSelected: selection.contains(key),
            key: key,
            onSelect: { click in
                switch click {
                case .selectOnly: wrappedValue.selectOnly(key)
                case .extend: wrappedValue.extend(to: key, in: order)
                case .toggle: wrappedValue.toggle(key)
                case .play, .ignore: break
                }
            },
            onClick: { wrappedValue.requestFocus() },
            selectedSongs: { zip(songs, order).filter { selection.contains($0.1) }.map(\.0) })
    }
}

/// Moves the focused list's selected rows one step. Published only while a reorderable selection exists.
struct ReorderAction {
    let up: () -> Void
    let down: () -> Void
}

extension FocusedValues {
    @Entry var reorderSelection: ReorderAction?
    /// The selection key of the row whose controls have keyboard focus.
    @Entry var focusedTrackRow: String?
}

private struct SelectionScopeModifier: ViewModifier {
    @State private var scope = SelectionScope()

    func body(content: Content) -> some View { content.environment(scope) }
}

extension View {
    /// The track lists inside share one highlighted selection.
    func selectionScope() -> some View { modifier(SelectionScopeModifier()) }

    /// Makes a track list selectable from the keyboard (↑/↓, ⇧↑/↓, Return, ⌘A, ⌫, Esc) and pins the selection bar above it.
    /// `keys` replaces the rows' own keys where they can repeat; `onRemove` is set only where the rows belong to an own playlist, Up Next or History (`removeHelp` names the action, `canRemove` disables it);
    /// `onMove(from, to)` only where they can be reordered; `onPlay(index)` where Return must not play the song directly;
    /// `scrollTo(key)` reveals a row in the screen's own `ScrollViewProxy`.
    func trackSelection(
        _ selection: Binding<TrackSelection>, songs: [Track], keys: [String]? = nil, onRemove: (([String]) -> Void)? = nil,
        removeHelp: LocalizedStringKey = "Remove from playlist", canRemove: Bool = true,
        onMove: ((_ from: Int, _ to: Int) -> Void)? = nil, onPlay: ((Int) -> Void)? = nil, scrollTo: ((String) -> Void)? = nil
    ) -> some View {
        modifier(
            TrackSelectionModifier(
                selection: selection, songs: songs, keys: keys, onRemove: onRemove, removeHelp: removeHelp, canRemove: canRemove, onMove: onMove, onPlay: onPlay,
                scrollTo: scrollTo))
    }
}

private struct TrackSelectionModifier: ViewModifier {
    @Binding var selection: TrackSelection
    let songs: [Track]
    let keys: [String]?
    let onRemove: (([String]) -> Void)?
    let removeHelp: LocalizedStringKey
    let canRemove: Bool
    let onMove: ((_ from: Int, _ to: Int) -> Void)?
    let onPlay: ((Int) -> Void)?
    let scrollTo: ((String) -> Void)?

    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(NavigationModel.self) private var navigation
    @Environment(SelectionScope.self) private var scope: SelectionScope?
    @State private var listId = UUID()
    @State private var popover: ItemPopover?
    @State private var showsBar = false
    @State private var availableWidth: CGFloat = 0
    @State private var fullWidth: CGFloat = 0
    @FocusState private var isListFocused: Bool
    @FocusedValue(\.focusedTrackRow) private var focusedRow

    /// Labels drop to icons when the full bar does not fit, as in the narrow Up Next panel.
    private var isCompact: Bool { fullWidth > availableWidth }

    /// Read at key time: the filter's lifecycle bookkeeping can lag the real first responder when its header scrolls away.
    private var isEditingText: Bool { navigation.isEditingText || NSApp.keyWindow?.firstResponder is NSText }

    private var order: [String] { keys ?? songs.map(\.rowKey) }
    private var selectedSongs: [Track] { zip(songs, order).filter { selection.contains($0.1) }.map(\.0) }

    /// Arrows and Return belong to this list only while its container or one of its rows has focus,
    /// so a header button or a shelf on the same page keeps them.
    private func ownsKeyboard(_ order: [String]) -> Bool {
        !isEditingText && !order.isEmpty && (isListFocused || focusedRow.map(order.contains) == true)
    }

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($isListFocused)
            .focusEffectDisabled()
            .onDeleteCommand { if !isEditingText { remove() } }
            .onExitCommand { if !isEditingText { selection.clear() } }
            .onKeyPress(.space) {
                guard !isEditingText else { return .ignored }
                nowPlaying.togglePlay()
                return .handled
            }
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                let flags = press.modifiers.intersection([.shift, .command, .option, .control])
                let order = order
                guard flags.isEmpty || flags == .shift, ownsKeyboard(order) else { return .ignored }
                return step(up: press.key == .upArrow, extending: flags == .shift, in: order)
            }
            .onKeyPress(.return) {
                let order = order
                guard !isEditingText, let key = selection.activeCursor, let index = order.firstIndex(of: key), songs.indices.contains(index)
                else { return .ignored }
                if songs[index].isAvailable {
                    if let onPlay { onPlay(index) } else { nowPlaying.play(.track(songs[index])) }
                }
                return .handled
            }
            .focusedValue(\.reorderSelection, reorderAction)
            .onKeyPress("a", phases: .down) { press in
                guard press.modifiers == .command, !songs.isEmpty, !isEditingText else { return .ignored }
                selection.selectAll(order)
                return .handled
            }
            .onChange(of: order) { selection.retain(keys: order) }
            .onChange(of: selection.keys) {
                guard !selection.isEmpty else { return }
                let selection = $selection
                scope?.claim(listId) { selection.wrappedValue.clear() }
            }
            .onChange(of: selection.focusRequests) { isListFocused = true }
            // From two rows, and it outlives a narrowing: rows must not move between the clicks of a double click.
            .safeAreaInset(edge: .top, spacing: 0) {
                if showsBar {
                    bar.opacity(selection.isEmpty ? 0 : 1)
                        .disabled(selection.isEmpty)
                        .accessibilityHidden(selection.isEmpty)
                }
            }
            .task(id: selection.count) {
                if selection.count < 2, showsBar {
                    try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
                }
                if !Task.isCancelled { showsBar = selection.count > 1 }
            }
            .background {
                if selection.count == 1 {
                    Button("Clear") { selection.clear() }
                        .cancelShortcut(if: !navigation.isEditingText)
                        .hidden()
                }
            }
    }

    private func step(up: Bool, extending: Bool, in order: [String]) -> KeyPress.Result {
        let previous = selection.cursor
        guard let cursor = selection.move(up: up, extending: extending, in: order) else { return .ignored }
        isListFocused = true
        scrollTo?(cursor)
        if cursor != previous, let index = order.firstIndex(of: cursor), songs.indices.contains(index) {
            let song = songs[index]
            AccessibilityNotification.Announcement(([song.title] + song.artists.map(\.name)).joined(separator: ", ")).post()
        }
        return .handled
    }

    private var reorderAction: ReorderAction? {
        guard onMove != nil, !selection.isEmpty else { return nil }
        return ReorderAction(up: { moveSelection(up: true) }, down: { moveSelection(up: false) })
    }

    private func moveSelection(up: Bool) {
        guard let move = selection.blockMove(in: order, up: up) else { return }
        onMove?(move.from, move.to)
    }

    private func remove() {
        guard let onRemove, canRemove, !selection.isEmpty else { return }
        onRemove(selection.ordered(in: order))
        selection.clear()
    }

    private var bar: some View {
        let queueable = selectedSongs.filter(\.isAvailable).map(\.videoId)
        return HStack(spacing: Metrics.space12) {
            countLabel
            Spacer(minLength: 0)
            barButton(.playNext, help: "Play next", disabled: queueable.isEmpty || !nowPlaying.canEditQueue) {
                nowPlaying.enqueue(queueable, playNext: true)
            }
            barButton(.queue, help: "Add to queue", disabled: queueable.isEmpty || !nowPlaying.canEditQueue) {
                nowPlaying.enqueue(queueable, playNext: false)
            }
            barButton(.playlist, help: "Add to playlist…", disabled: queueable.isEmpty) {
                popover = nowPlaying.isSignedIn
                    ? .addToPlaylist(videoIds: queueable) : .signIn(reason: String(localized: "Sign in to add songs to playlists"))
            }
            .itemPopover($popover)
            if onRemove != nil {
                barButton(.remove, help: removeHelp, disabled: !canRemove, action: remove)
            }
            barButton(.clear, help: "Clear", disabled: false) { selection.clear() }
                .cancelShortcut(if: !navigation.isEditingText)
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { availableWidth = $0 }
        .background { fullWidthProbe }
        .padding(.horizontal, Metrics.space16)
        .frame(height: Metrics.topBarHeight - Metrics.space16)
        .glassSurface(in: Capsule())
        .padding(.horizontal, Metrics.space16)
        .padding(.vertical, Metrics.space8)
        .accessibilityElement(children: .contain)
    }

    private var countLabel: some View {
        Text("\(selection.count) selected")
            .font(.rwTitle)
            .foregroundStyle(.textPrimary)
            .lineLimit(1)
    }

    /// The bar's natural width with full labels; never drawn, only measured.
    private var fullWidthProbe: some View {
        HStack(spacing: Metrics.space12) {
            countLabel
            ForEach(BarLabel.shown(includingRemove: onRemove != nil), id: \.systemImage) { label($0, compact: false) }
        }
        .fixedSize()
        .hidden()
        .accessibilityHidden(true)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { fullWidth = $0 }
    }

    private func label(_ label: BarLabel, compact: Bool) -> some View {
        Label {
            Text(label.title)
        } icon: {
            Image(systemName: label.systemImage)
        }
        .labelStyle(BarLabelStyle(compact: compact))
        .font(.rwButton)
        .lineLimit(1)
        .fixedSize()
    }

    private func barButton(
        _ barLabel: BarLabel, help: LocalizedStringKey, disabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { label(barLabel, compact: isCompact) }
            .buttonStyle(IconButtonStyle())
            .foregroundStyle(.textPrimary)
            .disabled(disabled)
            .help(help)
            .accessibilityLabel(help)
    }
}

/// Shown once above lists whose rows can be selected and dragged; closing it is remembered.
struct SelectionTip: Tip {
    var title: Text { Text("Select several tracks with ⌘ or ⇧ and drag them onto a playlist") }
}

private struct BarLabel {
    let title: LocalizedStringResource
    let systemImage: String

    static let playNext = BarLabel(
        title: LocalizedStringResource(
            "Play next (short)", defaultValue: "Next", comment: "Selection bar: play the selected songs next"),
        systemImage: "text.line.first.and.arrowtriangle.forward")
    static let queue = BarLabel(title: "Queue", systemImage: "text.line.last.and.arrowtriangle.forward")
    static let playlist = BarLabel(title: "Playlist", systemImage: "text.badge.plus")
    static let remove = BarLabel(title: "Remove", systemImage: "minus.circle")
    static let clear = BarLabel(title: "Clear", systemImage: "xmark")

    static func shown(includingRemove: Bool) -> [BarLabel] {
        includingRemove ? [playNext, queue, playlist, remove, clear] : [playNext, queue, playlist, clear]
    }
}

private struct BarLabelStyle: LabelStyle {
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        if compact {
            configuration.icon
        } else {
            HStack(spacing: Metrics.space4) {
                configuration.icon
                configuration.title
            }
        }
    }
}
