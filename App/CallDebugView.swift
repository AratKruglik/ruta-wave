#if DEBUG
import SwiftUI
import SystemKit

struct CallDebugView: View {
    let monitor: CallMonitor
    @State private var log: [String] = []

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 12) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    row("Running", "\(monitor.isRunning)")
                    row("In call", "\(monitor.isInCall)")
                    row("Signal", "\(monitor.signal)")
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
                if !monitor.isRunning {
                    Text(verbatim: "Monitor is stopped. Turn on Settings → Playback → Pause during calls. UI-test fixture mode never starts it.")
                        .foregroundStyle(.secondary)
                }
                Table(monitor.inputProcesses) {
                    TableColumn("PID") { Text(verbatim: String($0.pid)) }
                    TableColumn("Bundle ID") { Text(verbatim: $0.bundleId ?? "—") }
                    TableColumn("Call") { Text(verbatim: "\($0.isCall)") }
                }
                .textSelection(.enabled)
            }
            .padding()
            .frame(minWidth: 380)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                .padding(8)
            }
            .frame(minWidth: 240)
            .accessibilityLabel("Event log")
        }
        .frame(minWidth: 640, minHeight: 400)
        .onChange(of: monitor.inputProcesses) { _, new in
            let list = new.map { "\($0.bundleId ?? "pid \($0.pid)")\($0.isCall ? "" : " (ignored)")" }.joined(separator: ", ")
            append("input: " + (list.isEmpty ? "none" : list))
        }
        .onChange(of: monitor.isInCall) { _, new in append("isInCall: \(new)") }
        .onChange(of: monitor.signal) { _, new in append("signal: \(new)") }
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(verbatim: title).foregroundStyle(.secondary)
            Text(verbatim: value).textSelection(.enabled)
        }
    }

    private func append(_ text: String) {
        log.append("\(Date.now.formatted(.dateTime.hour().minute().second())) \(text)")
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }
}
#endif
