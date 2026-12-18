import AppKit
import Observation
import OSLog

/// An app that is recording from an input device right now.
public struct AudioInputProcess: Sendable, Equatable, Identifiable {
    public let pid: pid_t
    public let bundleId: String?
    /// False for our own process, for processes without a bundle id and for apps on an exception list.
    public let isCall: Bool
    public var id: pid_t { pid }
}

/// Where the monitor's verdict comes from.
public enum CallSignal: Sendable, Equatable {
    /// Per-process input state (macOS 14.2+).
    case process
    /// Any input device running anywhere; cannot tell our own or excluded apps apart.
    case device
    case unavailable
}

struct RecordingProcess: Sendable, Equatable {
    let pid: pid_t
    let bundleId: String?
}

struct CallInputSnapshot: Sendable, Equatable {
    /// The processes recording input now; nil when the process list cannot be read.
    var processes: [RecordingProcess]?
    /// How many processes the list holds at all, recording or not.
    var listedProcessCount: Int
    /// Whether any input device is running; nil when devices cannot be read.
    var inputDeviceRunning: Bool?
}

enum CallRules {
    /// Consecutive failed process reads before the coarse device signal takes over.
    static let readFailuresBeforeDeviceFallback = 3

    // shortcut: provisional until the debug tool shows what dictation and Siri really report, then replace with those bundle ids.
    static let builtInExceptions = [
        "com.apple.VoiceMemos", "com.apple.Siri", "com.apple.assistantd", "com.apple.corespeechd",
        "com.apple.SpeechRecognitionCore", "com.apple.DictationIM",
        // System Settings → Sound records the input to draw its level meter.
        "com.apple.Sound-Settings.extension",
        // The system Now Playing UI taps our own output for about 5 s after each track change, which reads as recording.
        "com.apple.MediaRemoteUIService",
    ]

    /// An exception covers its own bundle id and everything under `<id>.`, so a browser's helpers count too.
    /// A process with no bundle id is a command-line tool or a daemon, not a call app.
    static func isExcluded(_ process: RecordingProcess, ownPID: pid_t, exceptions: [String]) -> Bool {
        if process.pid == ownPID { return true }
        guard let bundleId = process.bundleId else { return true }
        return (builtInExceptions + exceptions).contains { bundleId == $0 || bundleId.hasPrefix($0 + ".") }
    }

    /// `raw` is nil when nothing can be read; the caller keeps its state then, so an error never ends a call.
    /// `readFailures` counts consecutive snapshots whose process list was read but a process's state was not.
    static func raw(
        _ snapshot: CallInputSnapshot, ownPID: pid_t, exceptions: [String], readFailures: Int
    ) -> (raw: Bool?, signal: CallSignal) {
        if let processes = snapshot.processes, snapshot.listedProcessCount > 0 {
            return (processes.contains { !isExcluded($0, ownPID: ownPID, exceptions: exceptions) }, .process)
        }
        // A brief read failure is not a reason to treat dictation or any other recorder as a call.
        if snapshot.listedProcessCount > 0, readFailures < readFailuresBeforeDeviceFallback { return (nil, .process) }
        if let running = snapshot.inputDeviceRunning { return (running, .device) }
        return (nil, .unavailable)
    }
}

/// Turns raw samples into a call state that only flips after the new value has held long enough.
struct CallDebounce {
    static let enter: Duration = .milliseconds(1500)
    static let exit: Duration = .seconds(5)

    private(set) var isInCall = false
    private var since: ContinuousClock.Instant?

    /// Returns how long to wait for the pending change to hold, or nil when there is none.
    mutating func update(raw: Bool, at now: ContinuousClock.Instant) -> Duration? {
        guard raw != isInCall else {
            since = nil
            return nil
        }
        let start = since ?? now
        since = start
        let remaining = (raw ? Self.enter : Self.exit) - (now - start)
        guard remaining <= .zero else { return remaining }
        isInCall = raw
        since = nil
        return nil
    }
}

@MainActor
protocol CallInputSource: AnyObject {
    func start(onChange: @escaping @MainActor () -> Void)
    func stop()
    func read() async -> CallInputSnapshot
}

/// Tells when another app is recording from the microphone, without ever opening it.
@MainActor @Observable
public final class CallMonitor {
    public private(set) var isInCall = false
    public private(set) var isRunning = false
    public private(set) var signal: CallSignal = .unavailable
    /// The apps recording input now, excluded ones included.
    public private(set) var inputProcesses: [AudioInputProcess] = []

    @ObservationIgnored public var onCallChanged: (@MainActor (Bool) -> Void)?
    @ObservationIgnored public var exceptions: [String] = [] { didSet { if exceptions != oldValue { refresh() } } }
    /// The fallback poll, for when the input listeners stay silent. Runs only while running.
    @ObservationIgnored public var isPolling = false { didSet { updatePoll() } }

    @ObservationIgnored private let source: any CallInputSource
    @ObservationIgnored private let now: @MainActor () -> ContinuousClock.Instant
    @ObservationIgnored private var debounce = CallDebounce()
    @ObservationIgnored private var lastRaw = false
    @ObservationIgnored private var readFailures = 0
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var needsRefresh = false
    @ObservationIgnored private let logger = Logger(subsystem: "dev.kruhlyk.rutawave", category: "calls")

    public convenience init() {
        self.init(source: CoreAudioCallInput(), now: { .now })
    }

    init(source: any CallInputSource, now: @escaping @MainActor () -> ContinuousClock.Instant) {
        self.source = source
        self.now = now
    }

    var isPollActive: Bool { pollTask != nil }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        source.start { [weak self] in self?.refresh() }
        wakeTask = Task { [weak self] in
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification) {
                self?.resync()
            }
        }
        refresh()
        updatePoll()
    }

    /// Ends the watch without telling anyone the call is over, so switching the feature off never starts the music.
    public func stop() {
        guard isRunning else { return }
        isRunning = false
        debounceTask?.cancel()
        pollTask?.cancel()
        wakeTask?.cancel()
        debounceTask = nil
        pollTask = nil
        wakeTask = nil
        source.stop()
        debounce = CallDebounce()
        lastRaw = false
        readFailures = 0
        needsRefresh = false
        inputProcesses = []
        signal = .unavailable
        isInCall = false
    }

    func refresh() {
        guard isRunning else { return }
        guard !isReading else {
            needsRefresh = true
            return
        }
        isReading = true
        Task {
            let snapshot = await source.read()
            isReading = false
            guard isRunning else { return }
            apply(snapshot)
            if needsRefresh {
                needsRefresh = false
                refresh()
            }
        }
    }

    func apply(_ snapshot: CallInputSnapshot) {
        let ownPID = getpid()
        readFailures = snapshot.processes == nil && snapshot.listedProcessCount > 0 ? readFailures + 1 : 0
        let result = CallRules.raw(snapshot, ownPID: ownPID, exceptions: exceptions, readFailures: readFailures)
        let processes = (snapshot.processes ?? []).map {
            AudioInputProcess(
                pid: $0.pid, bundleId: $0.bundleId,
                isCall: !CallRules.isExcluded($0, ownPID: ownPID, exceptions: exceptions))
        }
        if processes != inputProcesses {
            inputProcesses = processes
            logger.debug("input processes: \(processes.map { "\($0.pid)=\($0.bundleId ?? "none")" }.joined(separator: ","), privacy: .private)")
        }
        if result.signal != signal {
            signal = result.signal
            switch result.signal {
            case .process: logger.info("Call signal: per-process input")
            case .device: logger.info("Call signal: input device fallback")
            case .unavailable: logger.error("Call signal: input state unreadable")
            }
        }
        guard let raw = result.raw else { return }
        lastRaw = raw
        evaluate()
    }

    func evaluate() {
        debounceTask?.cancel()
        debounceTask = nil
        let wait = debounce.update(raw: lastRaw, at: now())
        if debounce.isInCall != isInCall {
            isInCall = debounce.isInCall
            logger.notice("call \(self.isInCall ? "started" : "ended", privacy: .public) signal=\(String(describing: self.signal), privacy: .public) recording=\(self.inputProcesses.filter(\.isCall).count, privacy: .public)")
            onCallChanged?(isInCall)
        }
        guard let wait else { return }
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.evaluate()
        }
    }

    private func resync() {
        guard isRunning else { return }
        source.stop()
        source.start { [weak self] in self?.refresh() }
        refresh()
    }

    private func updatePoll() {
        guard isRunning, isPolling else {
            pollTask?.cancel()
            pollTask = nil
            return
        }
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }
}
