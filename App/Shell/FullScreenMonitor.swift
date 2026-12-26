import AppKit
import SwiftUI

extension View {
    /// Moves the window toward `isFullScreen` each time `requests` changes, and reports full-screen exits it did not start.
    func fullScreenMonitor(requests: Int, isFullScreen: Bool, onExit: @escaping @MainActor () -> Void) -> some View {
        background(FullScreenMonitor(requests: requests, isFullScreen: isFullScreen, onExit: onExit))
    }
}

private struct FullScreenMonitor: NSViewRepresentable {
    let requests: Int
    let isFullScreen: Bool
    let onExit: @MainActor () -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView(requests: requests) }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.onExit = onExit
        view.update(requests: requests, isFullScreen: isFullScreen)
    }

    final class MonitorView: NSView {
        var onExit: @MainActor () -> Void = {}
        private var lastRequests: Int
        private var target: Bool?
        private var isTransitioning = false
        private var tokens: [NSObjectProtocol] = []

        init(requests: Int) {
            lastRequests = requests
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        func update(requests: Int, isFullScreen: Bool) {
            guard requests != lastRequests else { return }
            lastRequests = requests
            target = isFullScreen
            reconcile()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens = []
            guard let window else { return }
            let center = NotificationCenter.default
            func observe(_ name: Notification.Name, _ handler: @escaping @MainActor (MonitorView) -> Void) {
                tokens.append(
                    center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { if let self { handler(self) } }
                    })
            }
            observe(NSWindow.willEnterFullScreenNotification) { $0.isTransitioning = true }
            observe(NSWindow.willExitFullScreenNotification) { $0.isTransitioning = true }
            observe(NSWindow.didEnterFullScreenNotification) {
                $0.isTransitioning = false
                $0.reconcile()
            }
            observe(NSWindow.didExitFullScreenNotification) {
                $0.isTransitioning = false
                if $0.target == nil { $0.onExit() } else { $0.reconcile() }
            }
        }

        isolated deinit { tokens.forEach(NotificationCenter.default.removeObserver) }

        private func reconcile() {
            guard let window, let target, !isTransitioning else { return }
            if window.styleMask.contains(.fullScreen) != target {
                window.toggleFullScreen(nil)
            } else {
                self.target = nil
            }
        }
    }
}
