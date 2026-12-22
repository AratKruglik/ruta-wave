import AppKit
import Catalog
import Testing

struct TrackSelectionTests {
    private let order = ["a", "b", "c", "d", "e"]

    @Test func toggleAddsAndRemovesAndMovesTheAnchor() {
        var selection = TrackSelection()
        selection.toggle("b")
        selection.toggle("d")
        #expect(selection.keys == ["b", "d"] && selection.anchor == "d")
        selection.toggle("b")
        #expect(selection.keys == ["d"])
    }

    @Test func extendSelectsTheRangeInBothDirectionsAndKeepsTheAnchor() {
        var selection = TrackSelection()
        selection.toggle("c")
        selection.extend(to: "e", in: order)
        #expect(selection.keys == ["c", "d", "e"] && selection.anchor == "c")
        selection.extend(to: "a", in: order)
        #expect(selection.keys == ["a", "b", "c"] && selection.anchor == "c")
    }

    @Test func extendWithoutAnAnchorSelectsOneRow() {
        var selection = TrackSelection()
        selection.extend(to: "d", in: order)
        #expect(selection.keys == ["d"] && selection.anchor == "d")
    }

    @Test func selectAllAndClear() {
        var selection = TrackSelection()
        selection.selectAll(order)
        #expect(selection.count == 5)
        selection.clear()
        #expect(selection.isEmpty && selection.anchor == nil)
    }

    @Test func retainDropsRowsThatLeftTheList() {
        var selection = TrackSelection()
        selection.toggle("a")
        selection.toggle("c")
        selection.retain(keys: ["a", "b"])
        #expect(selection.keys == ["a"] && selection.anchor == nil)
    }

    @Test func orderedFollowsTheList() {
        var selection = TrackSelection()
        selection.toggle("d")
        selection.toggle("b")
        #expect(selection.ordered(in: order) == ["b", "d"])
    }

    @Test func songRowKeyPrefersTheSetVideoId() {
        #expect(Track(videoId: "v", title: "T").rowKey == "v")
    }

    private func selecting(_ keys: [String]) -> TrackSelection {
        var selection = TrackSelection()
        for key in keys { selection.toggle(key) }
        return selection
    }

    @Test func blockMoveShiftsASingleRowAndABlock() {
        let single = selecting(["c"])
        #expect(single.blockMove(in: order, up: true)! == (1, 2))
        #expect(single.blockMove(in: order, up: false)! == (3, 2))
        let block = selecting(["b", "c"])
        #expect(block.blockMove(in: order, up: true)! == (0, 2))
        #expect(block.blockMove(in: order, up: false)! == (3, 1))
    }

    @Test func blockMoveStopsAtTheEdges() {
        #expect(selecting(["a", "b"]).blockMove(in: order, up: true) == nil)
        #expect(selecting(["d", "e"]).blockMove(in: order, up: false) == nil)
    }

    @Test func blockMoveRefusesAGappedOrEmptySelection() {
        #expect(selecting(["a", "c"]).blockMove(in: order, up: true) == nil)
        #expect(TrackSelection().blockMove(in: order, up: false) == nil)
    }

    @Test func shiftQueueKeysMovesKeysAndAnchor() {
        var selection = selecting(["q2", "q3"])
        selection.shiftQueueKeys(by: -1)
        #expect(selection.keys == ["q1", "q2"] && selection.anchor == "q2")
    }

    @Test func moveWithoutSelectionPicksFirstOnDownAndLastOnUp() {
        var down = TrackSelection()
        #expect(down.move(up: false, extending: false, in: order) == "a" && down.keys == ["a"])
        var up = TrackSelection()
        #expect(up.move(up: true, extending: true, in: order) == "e" && up.keys == ["e"])
    }

    @Test func moveStepsAndReplacesTheSelection() {
        var selection = selecting(["c"])
        selection.move(up: false, extending: false, in: order)
        #expect(selection.keys == ["d"] && selection.anchor == "d" && selection.cursor == "d")
    }

    @Test func moveStopsAtTheEdges() {
        var top = selecting(["a"])
        #expect(top.move(up: true, extending: false, in: order) == "a")
        var bottom = selecting(["e"])
        #expect(bottom.move(up: false, extending: false, in: order) == "e")
    }

    @Test func shiftMoveExtendsAndFlipsPastTheAnchor() {
        var selection = selecting(["b"])
        selection.move(up: false, extending: true, in: order)
        selection.move(up: false, extending: true, in: order)
        #expect(selection.keys == ["b", "c", "d"])
        for _ in 0..<3 { selection.move(up: true, extending: true, in: order) }
        #expect(selection.keys == ["a", "b"] && selection.anchor == "b")
    }

    @Test func plainMoveAfterARangeCollapsesToTheNeighbour() {
        var selection = selecting(["b"])
        selection.extend(to: "d", in: order)
        selection.move(up: false, extending: false, in: order)
        #expect(selection.keys == ["e"])
    }

    @Test func selectAllPutsTheCursorOnTheLastRow() {
        var selection = TrackSelection()
        selection.selectAll(order)
        #expect(selection.cursor == "e" && selection.anchor == "a")
        selection.move(up: true, extending: true, in: order)
        #expect(selection.keys == ["a", "b", "c", "d"])
    }

    @Test func toggleAndExtendMoveTheCursor() {
        var selection = selecting(["b"])
        #expect(selection.cursor == "b")
        selection.extend(to: "d", in: order)
        #expect(selection.cursor == "d")
    }

    @Test func clearAndRetainDropTheCursor() {
        var selection = selecting(["b", "c"])
        selection.retain(keys: ["a", "b"])
        #expect(selection.cursor == nil)
        selection.toggle("a")
        selection.clear()
        #expect(selection.cursor == nil)
    }

    @Test func shiftQueueKeysShiftsTheCursor() {
        var selection = selecting(["q2"])
        selection.shiftQueueKeys(by: 1)
        #expect(selection.cursor == "q3")
    }

    @Test func activeCursorIsNilWhenTheCursorRowWasDeselected() {
        var selection = selecting(["b"])
        #expect(selection.activeCursor == "b")
        selection.toggle("b")
        #expect(selection.activeCursor == nil)
    }

    @Test func moveOnAnEmptyOrderReturnsNil() {
        var selection = TrackSelection()
        #expect(selection.move(up: false, extending: false, in: []) == nil)
    }

    @Test func distinctKeysSuffixesLaterDuplicates() {
        #expect(TrackSelection.distinctKeys(["a", "b", "a", "a"]) == ["a", "b", "a#2", "a#3"])
    }

    @Test func selectOnlyReplacesTheSelectionAndAnchorsOnTheRow() {
        var selection = TrackSelection()
        selection.toggle("a")
        selection.toggle("b")
        selection.selectOnly("c")
        selection.extend(to: "d", in: ["a", "b", "c", "d"])
        #expect(selection.keys == ["c", "d"])
    }

    @Test(arguments: [
        (NSEvent.ModifierFlags(), true, 1, RowClick.selectOnly),
        (NSEvent.ModifierFlags(), true, 2, RowClick.play),
        (NSEvent.ModifierFlags(), true, 3, RowClick.ignore),
        (NSEvent.ModifierFlags(), false, 0, RowClick.play),
        (NSEvent.ModifierFlags.command, true, 1, RowClick.toggle),
        (NSEvent.ModifierFlags.shift, true, 2, RowClick.extend),
        (NSEvent.ModifierFlags(), true, 4, RowClick.ignore),
        (NSEvent.ModifierFlags.command, true, 2, RowClick.toggle),
        (NSEvent.ModifierFlags.shift, true, 1, RowClick.extend),
        (NSEvent.ModifierFlags([.command, .shift]), true, 1, RowClick.extend),
    ])
    func rowClickDecision(flags: NSEvent.ModifierFlags, isMouse: Bool, clickCount: Int, expected: RowClick) {
        #expect(RowClick(flags: flags, isMouse: isMouse, clickCount: clickCount) == expected)
    }

    @Test func aPlainClickSetsTheRowThatReturnActsOn() {
        var selection = TrackSelection()
        selection.selectAll(["a", "b", "c"])
        selection.selectOnly("b")
        #expect(selection.keys == ["b"])
        #expect(selection.activeCursor == "b")
    }

    @Test func everyClickAsksForKeyboardFocusAgain() {
        var selection = TrackSelection()
        selection.requestFocus()
        selection.requestFocus()
        #expect(selection.focusRequests == 2)
    }
}
