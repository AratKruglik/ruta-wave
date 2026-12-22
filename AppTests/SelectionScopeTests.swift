import Foundation
import Testing

@MainActor
struct SelectionScopeTests {
    private final class List {
        let id = UUID()
        var selection = TrackSelection()

        @MainActor func select(_ change: (inout TrackSelection) -> Void, in scope: SelectionScope) {
            change(&selection)
            scope.claim(id) { self.selection.clear() }
        }
    }

    @Test func selectingInAnotherListClearsThePreviousOne() {
        let scope = SelectionScope()
        let first = List(), second = List(), third = List()
        first.select({ $0.selectAll(["a", "b"]) }, in: scope)
        second.select({ $0.toggle("c") }, in: scope)
        #expect(first.selection.isEmpty)
        #expect(first.selection.anchor == nil)
        third.select({ $0.move(up: false, extending: false, in: ["d"]) }, in: scope)
        #expect(second.selection.isEmpty)
        #expect(third.selection.keys == ["d"])
    }

    @Test func aListKeepsItsOwnSelectionWhileItGrows() {
        let scope = SelectionScope()
        let list = List()
        list.select({ $0.selectOnly("a") }, in: scope)
        list.select({ $0.extend(to: "c", in: ["a", "b", "c"]) }, in: scope)
        #expect(list.selection.keys == ["a", "b", "c"])
    }

    @Test func separateScopesDoNotDisturbEachOther() {
        let page = List(), upNext = List()
        page.select({ $0.selectOnly("a") }, in: SelectionScope())
        upNext.select({ $0.selectOnly("q0") }, in: SelectionScope())
        #expect(page.selection.keys == ["a"])
        #expect(upNext.selection.keys == ["q0"])
    }
}
