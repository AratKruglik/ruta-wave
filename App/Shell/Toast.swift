import Observation
import SharedKernel
import SwiftUI

struct Toast {
    let message: LocalizedStringResource
    var undo: UndoStep?
    /// The undo-stack entry the Undo button stands for; nil when the window's `UndoManager` is not involved.
    var entry: Int?
    var owner: ObjectIdentifier?
    /// The action Undo cancels: it runs when the toast closes any way but Undo or `reset()`, including replacement by another toast.
    var commit: (@MainActor () async -> Void)?
}

@MainActor @Observable
final class ToastCenter {
    private(set) var toast: Toast?
    @ObservationIgnored private(set) var dismissal: Task<Void, Never>?
    @ObservationIgnored private var isHeld = false
    @ObservationIgnored private let sleep: @MainActor (Duration) async -> Void
    @ObservationIgnored private weak var manager: UndoManager?
    @ObservationIgnored private var entryCounter = 0
    /// The newest registration made by `show`; only that entry can be undone from the toast without skipping others.
    @ObservationIgnored private var top: (entry: Int, owner: ObjectIdentifier)?
    /// Bumped by `reset()`. A request that awaits captures it first, and stays silent if an account change came in between.
    @ObservationIgnored private(set) var epoch = 0

    init(sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    var message: LocalizedStringResource? { toast?.message }

    var hasPendingCommit: Bool { toast?.commit != nil }

    /// The main window's manager takes the undo entries, so Edit > Undo and Redo and the shortcuts work on them.
    func attach(_ manager: UndoManager?) {
        self.manager = manager
    }

    func show(_ message: LocalizedStringResource) {
        runPendingCommit()
        present(Toast(message: message))
    }

    /// Silent when the session ended: the sign-in sheet explains the failure.
    func showFailure(_ message: LocalizedStringResource, _ error: (any Error)?) {
        if error?.remoteFailure != .sessionEnded { show(message) }
    }

    /// A newer toast hides the older one's Undo button, but the older entry stays on the stack.
    /// With no manager attached the toast button alone can undo, once.
    /// With `commit`, the change is only pending while the toast shows: once committed it leaves the undo stack, so
    /// ⌘Z can never claim to undo what was already sent.
    func show(
        _ message: LocalizedStringResource, undoName: LocalizedStringResource, owner: AnyObject, undo step: UndoStep,
        commit: (@MainActor () async -> Void)? = nil
    ) {
        runPendingCommit()
        let id = ObjectIdentifier(owner)
        var pending: (@MainActor () async -> Void)?
        if let commit {
            pending = { [weak self] in
                self?.forgetUndo(of: owner)
                await commit()
            }
        }
        guard let manager else {
            present(Toast(message: message, undo: step, owner: id, commit: pending))
            return
        }
        entryCounter += 1
        let entry = entryCounter
        manager.beginUndoGrouping()
        register(step, name: undoName, owner: owner, entry: entry, in: manager)
        manager.endUndoGrouping()
        top = (entry, id)
        present(Toast(message: message, undo: step, entry: entry, owner: id, commit: pending))
    }

    /// Closes the toast and awaits its commit, for quitting while a removal is still pending.
    func commitNow() async {
        let commit = toast?.commit
        hide()
        await commit?()
    }

    private func runPendingCommit() {
        guard let commit = toast?.commit else { return }
        toast?.commit = nil
        Task { await commit() }
    }

    private func forgetUndo(of owner: AnyObject) {
        manager?.removeAllActions(withTarget: owner)
        if top?.owner == ObjectIdentifier(owner) { top = nil }
    }

    private func present(_ toast: Toast) {
        self.toast = toast
        scheduleDismissal()
    }

    // The inverse is registered inside the handler, so it lands on the redo stack (and back on the undo stack when redone).
    private func register(_ step: UndoStep, name: LocalizedStringResource, owner: AnyObject, entry: Int, in manager: UndoManager) {
        manager.registerUndo(withTarget: owner) { [weak self] owner in
            guard let self else { return }
            if top?.entry == entry { top = nil }
            if toast?.entry == entry { hide() }
            if let next = step.run(), let manager = self.manager {
                entryCounter += 1
                register(next, name: name, owner: owner, entry: entryCounter, in: manager)
            }
        }
        manager.setActionName(String(localized: name))
    }

    /// Pointer or keyboard focus on the toast pauses dismissal; releasing restarts the full duration.
    func setHeld(_ held: Bool) {
        isHeld = held
        scheduleDismissal()
    }

    private func scheduleDismissal() {
        dismissal?.cancel()
        dismissal = nil
        guard let toast, !isHeld else { return }
        let duration = toast.undo == nil ? Motion.toastDuration : Motion.toastActionDuration
        dismissal = Task { [weak self, sleep] in
            await sleep(duration)
            guard !Task.isCancelled else { return }
            self?.runPendingCommit()
            self?.hide()
        }
    }

    /// The toast button: undoes through the manager so Redo names the action and the entry cannot be undone twice.
    func undo() {
        guard let current = toast, let step = current.undo else { return }
        hide()
        guard let entry = current.entry else {
            _ = step.run()
            return
        }
        if top?.entry == entry, manager?.canUndo == true { manager?.undo() }
    }

    /// Forgets the undo entries of one owner, such as a playlist page that is gone.
    func dropUndo(owner: AnyObject) {
        let id = ObjectIdentifier(owner)
        manager?.removeAllActions(withTarget: owner)
        if top?.owner == id { top = nil }
        if toast?.owner == id {
            toast?.undo = nil
            toast?.entry = nil
            scheduleDismissal()
        }
    }

    func hide() {
        dismissal?.cancel()
        toast = nil
    }

    /// A new account: nothing of the old one may be undone.
    func reset() {
        hide()
        manager?.removeAllActions()
        top = nil
        epoch += 1
    }
}

struct ToastView: View {
    let toast: Toast
    var onUndo: () -> Void = {}
    var onHold: (Bool) -> Void = { _ in }
    @State private var isHovered = false
    @FocusState private var isUndoFocused: Bool

    var body: some View {
        HStack(spacing: Metrics.space12) {
            Text(toast.message)
            if toast.undo != nil {
                Button("Undo", action: onUndo)
                    .buttonStyle(LinkButtonStyle())
                    .help("Undo")
                    .focused($isUndoFocused)
            }
        }
        .font(.rwBody)
        .foregroundStyle(.textPrimary)
        .padding(.horizontal, Metrics.space16)
        .padding(.vertical, Metrics.space12)
        .glassSurface(in: Capsule())
        .onHover { isHovered = $0 }
        .onChange(of: isHovered || isUndoFocused) { _, held in onHold(held) }
        .onDisappear { onHold(false) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.updatesFrequently)
        .onChange(of: String(localized: toast.message), initial: true) { _, text in
            AccessibilityNotification.Announcement(text).post()
        }
    }
}

#Preview {
    ToastView(toast: Toast(message: "This track is unavailable", undo: UndoStep { nil }))
        .padding()
        .background(.themeBase)
}
