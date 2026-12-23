import Catalog
import SharedKernel
import SwiftUI

struct UpNextView: View {
    let isPageVisible: Bool
    let isSelectedTab: Bool
    let onClose: () -> Void
    @Binding var selection: TrackSelection

    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(NavigationModel.self) private var navigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popover: ItemPopover?

    private var songs: [Track] {
        zip(nowPlaying.queueSongs, nowPlaying.player.queue).map { song, item in
            Track(
                videoId: song.videoId, title: song.title, artists: song.artists, album: song.album,
                duration: .seconds(item.duration), thumbnailURL: song.thumbnailURL,
                playlistSetVideoId: song.playlistSetVideoId)
        }
    }
    private var currentIndex: Int? { nowPlaying.player.queue.firstIndex(where: \.isCurrent) }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space12) {
            header
            if let chips = nowPlaying.queueInfo?.chips, !chips.isEmpty {
                ChipRow(chips: chips.map { Chip(title: $0.title, isSelected: $0.isSelected, watchTarget: $0.target) }) { chip in
                    if let match = chips.first(where: { $0.title == chip.title }) { nowPlaying.selectChip(match) }
                }
                .disabled(!nowPlaying.canEditQueue)
            }
            queue
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Metrics.space12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Playing from")
                    .font(.rwCaption)
                    .foregroundStyle(.textSecondary)
                source
            }
            Spacer(minLength: 0)
            saveMenu
        }
    }

    @ViewBuilder private var source: some View {
        if let name = nowPlaying.queueInfo?.playingFrom {
            if let source = nowPlaying.sourceRoute {
                Button {
                    navigation.push(source)
                    onClose()
                } label: {
                    Text(verbatim: name).font(.rwTitle).foregroundStyle(.accentLink).lineLimit(1)
                }
                .buttonStyle(LinkButtonStyle())
            } else {
                Text(verbatim: name).font(.rwTitle).foregroundStyle(.textPrimary).lineLimit(1)
            }
        } else if isLoadingDetails {
            Capsule().fill(.surfaceFill).frame(width: 160, height: 16)
                .accessibilityHidden(true)
        }
    }

    /// Radio ids (`RD…`) have no page of their own.
    private var saveMenu: some View {
        Menu {
            Button("New playlist…") { save(newPlaylist: true) }
            Button("Add to playlist…") { save(newPlaylist: false) }
        } label: {
            Text("Save")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(PillButtonStyle())
        .fixedSize()
        .itemPopover($popover)
        .help("Save the queue as a playlist")
        .accessibilityLabel("Save the queue as a playlist")
        .disabled(songs.isEmpty)
    }

    // The queue mirror holds at most the 500 rows the page reports, so a long radio saves only those.
    private func save(newPlaylist: Bool) {
        guard nowPlaying.isSignedIn else {
            popover = .signIn(reason: String(localized: "Sign in to add songs to playlists"))
            return
        }
        let ids = songs.filter(\.isAvailable).map(\.videoId)
        if newPlaylist { navigation.requestNewPlaylist(videoIds: ids) } else { popover = .addToPlaylist(videoIds: ids) }
    }

    private var isLoadingDetails: Bool {
        nowPlaying.queueInfo == nil && nowPlaying.player.song != nil && !nowPlaying.detailsFailed
    }

    @ViewBuilder private var queue: some View {
        if songs.isEmpty {
            if isLoadingDetails {
                VStack(spacing: 0) {
                    ForEach(0..<6, id: \.self) { _ in TrackRow(song: .placeholder, density: .compact) }
                }
                .placeholderStyle()
            } else {
                PanelMessage(text: "Your queue is empty", message: "Play a song, or use Play next or Add to queue.")
            }
        } else {
            queueList
        }
    }

    private var queueList: some View {
        let songs = songs
        let order = songs.map(\.rowKey)
        let canEdit = nowPlaying.canEditQueue
        let reorderRows: ((IndexSet, Int) -> Void)? = canEdit ? { move(from: $0, to: $1) } : nil
        let reorderSelection: ((Int, Int) -> Void)? = canEdit ? { moveSelected(from: $0, to: $1) } : nil
        return ScrollViewReader { proxy in
            List {
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    TrackRow(
                        song: song, density: .compact, selection: $selection.row(for: song, order: order, songs: songs),
                        onPlay: { nowPlaying.jump(to: index) }, canPlay: canEdit,
                        isCurrentRow: index == currentIndex, place: .queueRow, onAction: { handle($0, index: index) })
                        .id(index)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                .onMove(perform: reorderRows)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .dropDestination(for: TrackDrag.self) { drags, _ in
                nowPlaying.enqueue(drags, playNext: false)
            }
            .trackSelection($selection, songs: songs, onRemove: { keys in
                nowPlaying.removeQueueItems(at: keys.compactMap(NowPlayingModel.queueIndex))
            }, canRemove: canEdit, onMove: reorderSelection, onPlay: { nowPlaying.jump(to: $0) }, scrollTo: { key in
                if let index = NowPlayingModel.queueIndex(of: key) { proxy.scrollTo(index) }
            })
            .onChange(of: currentIndex) { _, index in
                guard let index else { return }
                if reduceMotion || !isPageVisible || !isSelectedTab {
                    proxy.scrollTo(index, anchor: .center)
                } else {
                    withAnimation(.easeInOut(duration: Motion.panel)) { proxy.scrollTo(index, anchor: .center) }
                }
            }
            .onAppear { if let currentIndex { proxy.scrollTo(currentIndex, anchor: .center) } }
            .onChange(of: isSelectedTab) { if isSelectedTab, let currentIndex { proxy.scrollTo(currentIndex, anchor: .center) } }
            // Ready for the next opening: scrolling at that moment rebuilds the rows while the page slides in.
            .onChange(of: isPageVisible) { if !isPageVisible, let currentIndex { proxy.scrollTo(currentIndex, anchor: .center) } }
        }
    }

    private func handle(_ action: ItemAction, index: Int) {
        switch action {
        case .playNext: nowPlaying.playNext(queueIndex: index)
        case .removeFromQueue: nowPlaying.removeQueueItem(at: index)
        default: break
        }
    }

    private func moveSelected(from: Int, to: Int) {
        guard nowPlaying.canEditQueue else { return }
        nowPlaying.moveQueueItem(from: from, to: to)
        selection.shiftQueueKeys(by: from < to ? -1 : 1)
    }

    private func move(from source: IndexSet, to destination: Int) {
        guard let from = source.first else { return }
        nowPlaying.moveQueueItem(from: from, to: destination > from ? destination - 1 : destination)
    }
}
