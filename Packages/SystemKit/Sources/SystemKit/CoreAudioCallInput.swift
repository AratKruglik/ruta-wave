import AppKit
import CoreAudio
import OSLog

/// Reads which apps record input from the CoreAudio HAL. Only properties are read: no stream is opened, so there is no
/// microphone permission prompt.
@MainActor
final class CoreAudioCallInput: CallInputSource {
    private struct Key: Hashable {
        let object: AudioObjectID
        let selector: AudioObjectPropertySelector
    }

    private struct Raw: Sendable {
        var snapshot: CallInputSnapshot
        var processIDs: [AudioObjectID]
        var deviceIDs: [AudioObjectID]
    }

    private nonisolated static let queue = DispatchQueue(label: "dev.kruhlyk.rutawave.calls", qos: .utility)
    private nonisolated static let logger = Logger(subsystem: "dev.kruhlyk.rutawave", category: "calls")
    private nonisolated static let wasFailing = OSAllocatedUnfairLock(initialState: false)
    private nonisolated static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let systemSelectors: [AudioObjectPropertySelector] = [
        kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyServiceRestarted,
    ]

    private var onChange: (@MainActor () -> Void)?
    private var listeners: [Key: AudioObjectPropertyListenerBlock] = [:]

    func start(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        for selector in Self.systemSelectors { add(Self.system, selector) }
        if #available(macOS 14.2, *) { add(Self.system, kAudioHardwarePropertyProcessObjectList) }
    }

    func stop() {
        for key in Array(listeners.keys) { remove(key) }
        onChange = nil
    }

    func read() async -> CallInputSnapshot {
        let raw = await withCheckedContinuation { continuation in
            Self.queue.async { continuation.resume(returning: Self.readRaw()) }
        }
        if onChange != nil { syncObjectListeners(processIDs: raw.processIDs, deviceIDs: raw.deviceIDs) }
        return raw.snapshot
    }

    // MARK: Listeners

    private func handle(_ selector: AudioObjectPropertySelector) {
        guard onChange != nil else { return }
        if selector == kAudioHardwarePropertyServiceRestarted {
            // Object ids from before the restart are stale.
            for key in Array(listeners.keys) where key.object != Self.system { remove(key) }
        }
        onChange?()
    }

    private func syncObjectListeners(processIDs: [AudioObjectID], deviceIDs: [AudioObjectID]) {
        var wanted = Set(deviceIDs.map { Key(object: $0, selector: kAudioDevicePropertyDeviceIsRunningSomewhere) })
        if #available(macOS 14.2, *) {
            wanted.formUnion(processIDs.map { Key(object: $0, selector: kAudioProcessPropertyIsRunningInput) })
        }
        for key in listeners.keys where key.object != Self.system && !wanted.contains(key) { remove(key) }
        for key in wanted { add(key.object, key.selector) }
    }

    private func add(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) {
        let key = Key(object: object, selector: selector)
        guard listeners[key] == nil else { return }
        var address = Self.address(selector)
        let block = Self.makeBlock { [weak self] in
            Task { @MainActor in self?.handle(selector) }
        }
        let status = AudioObjectAddPropertyListenerBlock(object, &address, Self.queue, block)
        if status == noErr {
            listeners[key] = block
        } else {
            Self.logger.error("Adding a listener failed: \(status)")
        }
    }

    private func remove(_ key: Key) {
        guard let block = listeners.removeValue(forKey: key) else { return }
        var address = Self.address(key.selector)
        AudioObjectRemovePropertyListenerBlock(key.object, &address, Self.queue, block)
    }

    // Built outside the main actor, or Swift 6 checks its isolation on the HAL's queue and traps.
    private nonisolated static func makeBlock(_ fire: @escaping @Sendable () -> Void) -> AudioObjectPropertyListenerBlock {
        { _, _ in fire() }
    }

    // MARK: Reading

    private nonisolated static func readRaw() -> Raw {
        // Input-only: a headset's running state is device-wide and would include our own playback.
        let devices = (objectIDs(system, kAudioHardwarePropertyDevices)).map { $0.filter { hasInputStreams($0) && !hasOutputStreams($0) } }
        let running = devices.map { ids in ids.contains { uint32($0, kAudioDevicePropertyDeviceIsRunningSomewhere) == 1 } }
        var raw = Raw(
            snapshot: CallInputSnapshot(processes: nil, listedProcessCount: 0, inputDeviceRunning: running),
            processIDs: [], deviceIDs: devices ?? [])
        var listFailed = devices == nil
        if #available(macOS 14.2, *), let ids = objectIDs(system, kAudioHardwarePropertyProcessObjectList) {
            raw.processIDs = ids
            raw.snapshot.listedProcessCount = ids.count
            var failed = false
            let recording: [RecordingProcess] = ids.compactMap { id in
                guard let running = uint32(id, kAudioProcessPropertyIsRunningInput) else { failed = true; return nil }
                guard running == 1 else { return nil }
                guard let pid = uint32(id, kAudioProcessPropertyPID) else { failed = true; return nil }
                return RecordingProcess(pid: pid_t(bitPattern: pid), bundleId: bundleId(of: id, pid: pid_t(bitPattern: pid)))
            }
            // A failed read is not silence: without the process list the device signal decides.
            raw.snapshot.processes = failed ? nil : recording
        } else if #available(macOS 14.2, *) {
            listFailed = true
        }
        let failing = listFailed
        let wasFailing = wasFailing.withLock { (state: inout Bool) -> Bool in
            defer { state = failing }
            return state
        }
        if failing && !wasFailing { logger.error("Reading object ids failed") }
        return raw
    }

    private nonisolated static func address(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private nonisolated static func objectIDs(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [AudioObjectID]? {
        var address = address(selector, scope: scope)
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size)
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        if status == noErr { status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) }
        guard status == noErr else { return nil }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private nonisolated static func hasInputStreams(_ device: AudioObjectID) -> Bool {
        objectIDs(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)?.isEmpty == false
    }

    private nonisolated static func hasOutputStreams(_ device: AudioObjectID) -> Bool {
        objectIDs(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)?.isEmpty == false
    }

    private nonisolated static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    @available(macOS 14.2, *)
    private nonisolated static func bundleId(of process: AudioObjectID, pid: pid_t) -> String? {
        var address = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let id = AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr
            ? value?.takeRetainedValue() as String? : nil
        if let id, !id.isEmpty { return id }
        // Ask LaunchServices before a recorder is written off as a tool with no bundle id, which never counts as a call.
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }
}
