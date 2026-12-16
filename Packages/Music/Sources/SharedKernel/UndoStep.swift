/// Reverses a change and returns the step that reverses it again; nil when nothing changed.
public struct UndoStep {
    public let run: @MainActor () -> UndoStep?

    public init(_ run: @escaping @MainActor () -> UndoStep?) {
        self.run = run
    }
}
