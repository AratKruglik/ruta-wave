import Foundation
import Testing

@testable import SystemKit

@MainActor
private final class FakeCallInput: CallInputSource {
    var snapshot = CallInputSnapshot(processes: [], listedProcessCount: 1, inputDeviceRunning: false)
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var reads = 0

    func start(onChange: @escaping @MainActor () -> Void) { starts += 1 }
    func stop() { stops += 1 }
    func read() async -> CallInputSnapshot {
        reads += 1
        return snapshot
    }
}

private func recording(_ bundleId: String?, pid: pid_t = 100) -> CallInputSnapshot {
    CallInputSnapshot(processes: [RecordingProcess(pid: pid, bundleId: bundleId)], listedProcessCount: 3, inputDeviceRunning: true)
}

private let idle = CallInputSnapshot(processes: [], listedProcessCount: 3, inputDeviceRunning: false)
private let unreadable = CallInputSnapshot(processes: nil, listedProcessCount: 0, inputDeviceRunning: nil)
/// The process list was read, but one process's input state was not.
private let failedRead = CallInputSnapshot(processes: nil, listedProcessCount: 5, inputDeviceRunning: true)

struct CallDebounceTests {
    private let t0 = ContinuousClock.Instant.now

    @Test func enteringNeedsOneAndAHalfSeconds() {
        var debounce = CallDebounce()
        #expect(debounce.update(raw: true, at: t0) == .milliseconds(1500))
        #expect(debounce.update(raw: true, at: t0 + .milliseconds(1490)) != nil)
        #expect(!debounce.isInCall)
        #expect(debounce.update(raw: true, at: t0 + .milliseconds(1500)) == nil)
        #expect(debounce.isInCall)
    }

    @Test func leavingNeedsFiveSeconds() {
        var debounce = CallDebounce()
        _ = debounce.update(raw: true, at: t0)
        _ = debounce.update(raw: true, at: t0 + .seconds(2))
        #expect(debounce.isInCall)
        _ = debounce.update(raw: false, at: t0 + .seconds(10))
        _ = debounce.update(raw: false, at: t0 + .milliseconds(14990))
        #expect(debounce.isInCall)
        _ = debounce.update(raw: false, at: t0 + .seconds(15))
        #expect(!debounce.isInCall)
    }

    @Test func aSampleThatAgreesRestartsTheWait() {
        var debounce = CallDebounce()
        _ = debounce.update(raw: true, at: t0)
        _ = debounce.update(raw: false, at: t0 + .seconds(1))
        #expect(debounce.update(raw: true, at: t0 + .seconds(2)) == .milliseconds(1500))
        #expect(!debounce.isInCall)
    }
}

struct CallRulesTests {
    @Test func ownProcessAndBuiltInsAreExcluded() {
        #expect(CallRules.isExcluded(RecordingProcess(pid: 7, bundleId: "x"), ownPID: 7, exceptions: []))
        #expect(CallRules.isExcluded(RecordingProcess(pid: 8, bundleId: "com.apple.Siri"), ownPID: 7, exceptions: []))
        #expect(CallRules.isExcluded(
            RecordingProcess(pid: 9, bundleId: "com.apple.Sound-Settings.extension"), ownPID: 7, exceptions: []))
        #expect(CallRules.isExcluded(
            RecordingProcess(pid: 10, bundleId: "com.apple.MediaRemoteUIService"), ownPID: 7, exceptions: []))
    }

    @Test func exceptionCoversItsHelpersButNotAPrefixSibling() {
        let exceptions = ["com.google.Chrome"]
        func excluded(_ id: String) -> Bool {
            CallRules.isExcluded(RecordingProcess(pid: 8, bundleId: id), ownPID: 7, exceptions: exceptions)
        }
        #expect(excluded("com.google.Chrome"))
        #expect(excluded("com.google.Chrome.helper.Renderer"))
        #expect(!excluded("com.google.ChromeBeta"))
    }

    @Test func aProcessWithoutBundleIdIsIgnored() {
        #expect(CallRules.isExcluded(RecordingProcess(pid: 8, bundleId: nil), ownPID: 7, exceptions: []))
    }

    @Test func fallsBackToTheDeviceWhenProcessesAreUnavailable() {
        let noProcesses = CallInputSnapshot(processes: nil, listedProcessCount: 0, inputDeviceRunning: true)
        #expect(CallRules.raw(noProcesses, ownPID: 1, exceptions: [], readFailures: 0) == (true, .device))
        let emptyList = CallInputSnapshot(processes: [], listedProcessCount: 0, inputDeviceRunning: true)
        #expect(CallRules.raw(emptyList, ownPID: 1, exceptions: [], readFailures: 0).signal == .device)
        #expect(CallRules.raw(unreadable, ownPID: 1, exceptions: [], readFailures: 0) == (nil, .unavailable))
    }

    @Test func aFailedProcessReadHoldsTheStateBeforeFallingBack() {
        #expect(CallRules.raw(failedRead, ownPID: 1, exceptions: [], readFailures: 1) == (nil, .process))
        #expect(CallRules.raw(failedRead, ownPID: 1, exceptions: [], readFailures: 2) == (nil, .process))
        #expect(CallRules.raw(failedRead, ownPID: 1, exceptions: [], readFailures: 3) == (true, .device))
    }

    @Test func onlyExcludedRecordersMeanNoCall() {
        let own = CallInputSnapshot(processes: [RecordingProcess(pid: 1, bundleId: nil)], listedProcessCount: 2, inputDeviceRunning: true)
        #expect(CallRules.raw(own, ownPID: 1, exceptions: [], readFailures: 0) == (false, .process))
    }
}

@MainActor
struct CallMonitorTests {
    private let source = FakeCallInput()
    private let clock = Clock()

    @MainActor final class Clock {
        var instant = ContinuousClock.Instant.now
    }

    private func monitor() -> CallMonitor {
        let clock = clock
        return CallMonitor(source: source, now: { clock.instant })
    }

    @Test func aCallEndsOnlyAfterTheDebounce() {
        let monitor = monitor()
        var changes: [Bool] = []
        monitor.onCallChanged = { changes.append($0) }
        monitor.apply(recording("com.zoom"))
        clock.instant += .milliseconds(1500)
        monitor.evaluate()
        #expect(monitor.isInCall && changes == [true])
        #expect(monitor.inputProcesses.map(\.bundleId) == ["com.zoom"])
        monitor.apply(idle)
        clock.instant += .seconds(5)
        monitor.evaluate()
        #expect(!monitor.isInCall && changes == [true, false])
    }

    @Test func anUnreadableSnapshotKeepsTheState() {
        let monitor = monitor()
        monitor.apply(recording("com.zoom"))
        clock.instant += .seconds(2)
        monitor.evaluate()
        monitor.apply(unreadable)
        clock.instant += .seconds(30)
        monitor.evaluate()
        #expect(monitor.isInCall)
        #expect(monitor.signal == .unavailable)
    }

    @Test func briefProcessReadFailuresDoNotStartACall() {
        let monitor = monitor()
        monitor.apply(idle)
        monitor.apply(failedRead)
        monitor.apply(failedRead)
        monitor.apply(idle)
        monitor.apply(failedRead)
        monitor.apply(failedRead)
        clock.instant += .seconds(2)
        monitor.evaluate()
        #expect(!monitor.isInCall)
        #expect(monitor.signal == .process)
    }

    @Test func lastingProcessReadFailuresFallBackToTheDevice() {
        let monitor = monitor()
        monitor.apply(idle)
        for _ in 0..<3 { monitor.apply(failedRead) }
        clock.instant += .seconds(2)
        monitor.evaluate()
        #expect(monitor.isInCall)
        #expect(monitor.signal == .device)
    }

    @Test func stopTearsDownWithoutReportingTheCallOver() {
        let monitor = monitor()
        var changes: [Bool] = []
        monitor.onCallChanged = { changes.append($0) }
        monitor.start()
        monitor.apply(recording("com.zoom"))
        clock.instant += .seconds(2)
        monitor.evaluate()
        monitor.stop()
        #expect(!monitor.isInCall && !monitor.isRunning && monitor.inputProcesses.isEmpty)
        #expect(changes == [true])
        #expect(source.stops == 1)
    }

    @Test func pollRunsOnlyWhileRunningAndWatching() {
        let monitor = monitor()
        monitor.isPolling = true
        #expect(!monitor.isPollActive)
        monitor.start()
        #expect(monitor.isPollActive)
        monitor.isPolling = false
        #expect(!monitor.isPollActive)
        monitor.isPolling = true
        monitor.stop()
        #expect(!monitor.isPollActive)
    }

    @Test func startReadsOnce() async {
        let monitor = monitor()
        monitor.start()
        monitor.start()
        for _ in 0..<200 where source.reads == 0 { await Task.yield() }
        #expect(source.starts == 1 && source.reads == 1)
        monitor.stop()
    }
}
