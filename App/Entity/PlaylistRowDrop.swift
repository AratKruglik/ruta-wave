import SwiftUI

enum PlaylistDropTarget: Equatable {
    case before(String)
    case after(String)
    case end
}

/// Drop target of one playlist row (`key`) or of the zone below the last row (`key == nil`).
/// The half of the row under the cursor decides whether the drop lands before or after it.
struct PlaylistRowDrop: DropDelegate {
    let key: String?
    let isEnabled: Bool
    /// False for the last loaded row while more pages are coming: nothing is known to follow it yet.
    let allowsAfter: Bool
    @Binding var target: PlaylistDropTarget?
    let onDrop: @MainActor @Sendable (TrackDrag, PlaylistDropTarget) -> Void

    private func resolve(_ info: DropInfo) -> PlaylistDropTarget? {
        guard let key else { return .end }
        if info.location.y < Metrics.rowHeightDetailed / 2 { return .before(key) }
        return allowsAfter ? .after(key) : nil
    }

    private var owned: (PlaylistDropTarget?) -> Bool {
        { current in
            switch current {
            case .before(let other), .after(let other): other == key
            case .end: key == nil
            case nil: false
            }
        }
    }

    func validateDrop(info: DropInfo) -> Bool {
        isEnabled && info.hasItemsConforming(to: [.rutawavePlaylistRows])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let resolved = resolve(info)
        if target != resolved { target = resolved }
        return DropProposal(operation: resolved == nil ? .forbidden : .move)
    }

    /// Leaving row A can be reported after entering row B, so only a line that is still A's goes away.
    func dropExited(info: DropInfo) {
        if owned(target) { target = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        // The playlist-rows type only marks the drag while hovering; its data never reaches the drop, so the ids come from the tracks type.
        guard let landing = resolve(info), let provider = info.itemProviders(for: [.rutawaveTracks]).first else { return false }
        target = nil
        let onDrop = onDrop
        _ = provider.loadTransferable(type: TrackDrag.self) { result in
            guard case .success(let drag) = result else { return }
            Task { @MainActor in onDrop(drag, landing) }
        }
        return true
    }
}
