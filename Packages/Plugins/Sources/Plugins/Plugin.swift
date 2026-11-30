import Foundation
import Playback

/// A feature the user can switch on and off. `start` must return promptly: long-lived work belongs in a task the plugin owns.
/// `stop` also runs after a `start` that threw, to release whatever it set up before failing.
@MainActor
public protocol Plugin: AnyObject {
    static var id: String { get }
    static var title: LocalizedStringResource { get }
    static var isEnabledByDefault: Bool { get }
    func start(context: PluginContext) async throws
    func stop() async
}

public struct PluginContext {
    public let player: any PlayerPort
    public let events: AsyncStream<PlaybackEvent>
    public let settings: PluginSettings

    public init(player: any PlayerPort, events: AsyncStream<PlaybackEvent>, settings: PluginSettings) {
        self.player = player
        self.events = events
        self.settings = settings
    }
}
