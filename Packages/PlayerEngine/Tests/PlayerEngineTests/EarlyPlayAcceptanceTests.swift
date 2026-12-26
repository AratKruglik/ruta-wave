import Playback
import SharedKernel
import Testing
@testable import PlayerEngine

/// #305 AC-4, "no audible start from 0:00": the pause hold has to outlast a Play given before the seek.
@MainActor
struct EarlyPlayAcceptanceTests {
    @Test(arguments: [PlayerCommand.play, .togglePlay])
    func ac4_playDuringAResumeIsRememberedAndNothingSoundsBeforeTheSeek(_ command: PlayerCommand) {
        let engine = PlayerEngine { _ in true }
        engine.target = ("abc", nil)
        engine.resumeAt = 42
        engine.holdsPause = true
        engine.send(command)
        #expect(engine.startsPlayback)
        #expect(engine.holdsPause)
    }
}
