import CoreGraphics

enum WindowLayout {
    static func isNarrow(width: CGFloat) -> Bool { width < Metrics.sidebarAutoCollapseWidth }

    static func isSidebarVisible(width: CGFloat, override: Bool?, collapsedPreference: Bool) -> Bool {
        override ?? (!isNarrow(width: width) && !collapsedPreference)
    }

    static func crossesCollapseThreshold(from: CGFloat, to: CGFloat) -> Bool {
        isNarrow(width: from) != isNarrow(width: to)
    }

    /// nil when `frame` already meets `minSize`; otherwise grown to it, keeping the top-left corner and staying inside `visible`.
    /// shortcut: a `visible` area smaller than `minSize` is not a real Mac screen, so nothing is corrected there.
    static func correctedFrame(_ frame: CGRect, minSize: CGSize, visible: CGRect?) -> CGRect? {
        guard frame.width < minSize.width || frame.height < minSize.height else { return nil }
        if let visible, visible.width < minSize.width || visible.height < minSize.height { return nil }
        var corrected = CGRect(
            x: frame.minX, y: frame.maxY - max(frame.height, minSize.height),
            width: max(frame.width, minSize.width), height: max(frame.height, minSize.height))
        if let visible {
            corrected.origin.x = min(max(corrected.minX, visible.minX), visible.maxX - corrected.width)
            corrected.origin.y = min(max(corrected.minY, visible.minY), visible.maxY - corrected.height)
        }
        return corrected
    }

    /// Pages only compare their width with these, and telling them every point rebuilt each row on every frame of a resize.
    nonisolated static func pageWidthStep(_ width: CGFloat) -> CGFloat {
        [Metrics.widePageWidth, Metrics.headerRowWidth].first { width >= $0 } ?? 0
    }

    /// nil for the sidebar growth about to be undone: it must not count as crossing the collapse threshold.
    static func widthForThreshold(_ width: CGFloat, heldFrom before: CGFloat?) -> CGFloat? {
        guard let before else { return width }
        let grown = CGRect(x: 0, y: 0, width: width, height: 0)
        return frameUndoingSidebarGrowth(grown, from: CGRect(x: 0, y: 0, width: before, height: 0)) == nil ? width : nil
    }

    /// The split view widens a narrow window by the sidebar, plus a point of divider on some displays; the origin stays current so a move is never undone.
    static func frameUndoingSidebarGrowth(_ frame: CGRect, from before: CGRect) -> CGRect? {
        guard before.width < Metrics.minWindowWidth + Metrics.sidebarWidth,
              (Metrics.sidebarWidth...Metrics.sidebarWidth + 1).contains(frame.width - before.width), frame.height == before.height else { return nil }
        return CGRect(x: frame.minX, y: frame.minY, width: before.width, height: frame.height)
    }
}
