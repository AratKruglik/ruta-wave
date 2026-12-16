import Foundation
import SharedKernel
import Testing

@MainActor
struct ToastCenterTests {
    private final class Sleeps {
        var durations: [Duration] = []
    }

    private let owner = Owner()

    private final class Owner {}

    private final class Log {
        var runs: [String] = []
    }

    private final class Runs {
        var count = 0
    }

    private func step(_ name: String, _ log: Log, then redo: UndoStep? = nil) -> UndoStep {
        UndoStep {
            log.runs.append(name)
            return redo
        }
    }

    private func makeManager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    private func makeCenter(_ sleeps: Sleeps) -> ToastCenter {
        ToastCenter { sleeps.durations.append($0) }
    }

    @Test func actionToastLastsAtLeastSixSeconds() async {
        let sleeps = Sleeps()
        let center = makeCenter(sleeps)
        center.show("Done", undoName: "Action", owner: owner, undo: UndoStep { nil })
        await center.dismissal?.value
        center.show("Plain")
        await center.dismissal?.value
        #expect(sleeps.durations == [Motion.toastActionDuration, Motion.toastDuration])
        #expect(Motion.toastActionDuration >= .seconds(6))
    }

    @Test func heldToastSurvivesUntilReleased() async {
        let center = makeCenter(Sleeps())
        center.show("Done", undoName: "Action", owner: owner, undo: UndoStep { nil })
        center.setHeld(true)
        await center.dismissal?.value
        #expect(center.toast != nil)
        center.setHeld(false)
        await center.dismissal?.value
        #expect(center.toast == nil)
    }

    @Test func toastShownWhileHeldStartsNoTimer() async {
        let sleeps = Sleeps()
        let center = makeCenter(sleeps)
        center.setHeld(true)
        center.show("Done", undoName: "Action", owner: owner, undo: UndoStep { nil })
        await center.dismissal?.value
        #expect(center.toast != nil)
        #expect(sleeps.durations.isEmpty)
    }

    @Test func replacementCancelsOlderTimer() async {
        let center = ToastCenter { duration in
            if duration == Motion.toastActionDuration { try? await Task.sleep(for: .seconds(60)) }
        }
        center.show("First")
        let first = center.dismissal
        center.show("Second", undoName: "Action", owner: owner, undo: UndoStep { nil })
        await first?.value
        #expect(center.toast != nil)
        center.reset()
    }

    @Test func undoWithoutAManagerRunsOnceAndDismisses() {
        let center = ToastCenter()
        let log = Log()
        center.show("Done", undoName: "Action", owner: owner, undo: step("a", log))
        center.undo()
        center.undo()
        #expect(log.runs == ["a"])
        #expect(center.toast == nil)
    }

    @Test func replacementKeepsTheOlderEntryOnTheStack() {
        let manager = makeManager()
        let center = ToastCenter()
        center.attach(manager)
        let log = Log()
        center.show("First", undoName: "First action", owner: owner, undo: step("first", log))
        center.show("Second")
        center.undo()
        #expect(log.runs.isEmpty)
        #expect(center.message != nil)
        #expect(manager.undoMenuItemTitle.hasSuffix("First action"))
        manager.undo()
        #expect(log.runs == ["first"])
    }

    @Test func registrationNamesTheAction() {
        let manager = makeManager()
        let center = ToastCenter()
        center.attach(manager)
        center.show("Done", undoName: "Move in Queue", owner: owner, undo: UndoStep { nil })
        #expect(manager.canUndo)
        #expect(manager.undoActionName == "Move in Queue")
    }

    @Test func managerUndoRunsTheStepHidesTheToastAndOffersRedo() {
        let manager = makeManager()
        let center = ToastCenter()
        center.attach(manager)
        let log = Log()
        center.show("Done", undoName: "Move in Queue", owner: owner, undo: step("undo", log, then: step("redo", log, then: step("undo again", log))))
        manager.undo()
        #expect(log.runs == ["undo"])
        #expect(center.toast == nil)
        #expect(manager.canRedo && !manager.canUndo)
        #expect(manager.redoActionName == "Move in Queue")
        manager.redo()
        #expect(log.runs == ["undo", "redo"])
        #expect(manager.canUndo && !manager.canRedo)
        manager.undo()
        #expect(log.runs == ["undo", "redo", "undo again"])
    }

    @Test func toastButtonUndoesThroughTheManagerOnce() {
        let manager = makeManager()
        let center = ToastCenter()
        center.attach(manager)
        let log = Log()
        center.show("Done", undoName: "Action", owner: owner, undo: step("undo", log, then: step("redo", log)))
        center.undo()
        center.undo()
        #expect(log.runs == ["undo"])
        #expect(!manager.canUndo && manager.canRedo)
        #expect(center.toast == nil)
    }

    private func pending(_ center: ToastCenter, _ runs: Runs, _ message: LocalizedStringResource = "Done") {
        center.show(message, undoName: "Remove", owner: owner, undo: UndoStep { nil }, commit: { runs.count += 1 })
    }

    @Test func commitRunsOnceWhenTheToastTimesOut() async {
        let center = ToastCenter { _ in }
        let runs = Runs()
        pending(center, runs)
        await center.dismissal?.value
        await Task.yield()
        #expect(runs.count == 1)
        #expect(center.toast == nil)
    }

    @Test func commitRunsWhenAnotherToastReplacesIt() async {
        let center = ToastCenter { _ in try? await Task.sleep(for: .seconds(60)) }
        let runs = Runs()
        pending(center, runs)
        center.show("Other")
        await Task.yield()
        #expect(runs.count == 1)
        center.reset()
    }

    @Test func commitIsDroppedByUndoAndReset() async {
        let manager = makeManager()
        let center = ToastCenter { _ in try? await Task.sleep(for: .seconds(60)) }
        center.attach(manager)
        let runs = Runs()
        pending(center, runs, "One")
        center.undo()
        pending(center, runs, "Two")
        manager.undo()
        pending(center, runs, "Three")
        center.reset()
        center.show("Four")
        await Task.yield()
        #expect(runs.count == 0)
        center.reset()
    }

    @Test func aCommittedChangeLeavesTheUndoStackButOthersStay() async {
        let manager = makeManager()
        let center = ToastCenter { _ in try? await Task.sleep(for: .seconds(60)) }
        center.attach(manager)
        let other = Owner()
        center.show("Other", undoName: "Keep", owner: other, undo: UndoStep { nil })
        pending(center, Runs())
        #expect(manager.undoActionName == "Remove")
        await center.commitNow()
        #expect(manager.undoActionName == "Keep")
    }

    @Test func commitNowAwaitsTheCommitAndClearsTheToast() async {
        let center = ToastCenter { _ in try? await Task.sleep(for: .seconds(60)) }
        let runs = Runs()
        pending(center, runs)
        #expect(center.hasPendingCommit)
        await center.commitNow()
        #expect(runs.count == 1)
        #expect(center.toast == nil)
        #expect(!center.hasPendingCommit)
    }

    @Test func aStepThatDidNothingLeavesNoRedo() {
        let manager = makeManager()
        let center = ToastCenter()
        center.attach(manager)
        center.show("Done", undoName: "Action", owner: owner, undo: UndoStep { nil })
        manager.undo()
        #expect(!manager.canRedo && !manager.canUndo)
    }

    @Test func dropUndoRemovesOnlyThatOwnerAndStripsItsToast() {
        let manager = makeManager()
        let center = ToastCenter()
        center.attach(manager)
        let other = Owner()
        let log = Log()
        center.show("Other", undoName: "Keep", owner: other, undo: step("keep", log))
        center.show("Mine", undoName: "Drop", owner: owner, undo: step("drop", log))
        center.dropUndo(owner: owner)
        #expect(center.toast?.undo == nil)
        center.undo()
        #expect(log.runs.isEmpty)
        #expect(manager.undoActionName == "Keep")
    }

    @Test func resetClearsTheStackAndTheToast() {
        let manager = makeManager()
        let center = ToastCenter()
        center.attach(manager)
        let log = Log()
        center.show("Done", undoName: "Action", owner: owner, undo: step("a", log))
        center.reset()
        center.undo()
        #expect(log.runs.isEmpty)
        #expect(!manager.canUndo)
        #expect(center.toast == nil)
    }

    @Test func severalEntriesUndoNewestFirstAndANewActionClearsRedo() {
        let manager = makeManager()
        let center = ToastCenter()
        center.attach(manager)
        let log = Log()
        center.show("One", undoName: "One", owner: owner, undo: step("one", log, then: step("redo one", log)))
        center.show("Two", undoName: "Two", owner: owner, undo: step("two", log, then: step("redo two", log)))
        manager.undo()
        manager.undo()
        #expect(log.runs == ["two", "one"])
        #expect(manager.canRedo)
        center.show("Three", undoName: "Three", owner: owner, undo: step("three", log))
        #expect(!manager.canRedo)
        #expect(manager.undoActionName == "Three")
    }

    @Test func undoneEntryStaysOffTheStackAfterItsToastButtonWasStripped() {
        let manager = makeManager()
        let center = ToastCenter()
        center.attach(manager)
        let log = Log()
        center.show("One", undoName: "One", owner: owner, undo: step("one", log))
        center.show("Two", undoName: "Two", owner: owner, undo: step("two", log))
        center.undo()
        #expect(log.runs == ["two"])
        #expect(manager.undoActionName == "One")
    }
}
