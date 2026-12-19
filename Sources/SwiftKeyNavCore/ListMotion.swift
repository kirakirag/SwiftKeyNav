import Foundation

/// Pure keyboard movement math for single-selection lists.
///
/// Unlike AppKit `NSTableView` (where pressing `↑` with no selection jumps to the last row),
/// moving from an unselected state starts at `firstVisible`. Rows rejected by `isSelectable`
/// (such as section headers or dividers) are skipped automatically.
public enum ListMotion {
    public enum Move: Sendable, Equatable {
        case up
        case down
        case home
        case end
        case pageUp(Int)
        case pageDown(Int)
    }

    public static func target(
        _ move: Move,
        selected: Int,
        firstVisible: Int,
        count: Int,
        isSelectable: (Int) -> Bool = { _ in true }
    ) -> Int? {
        guard count > 0 else { return nil }

        func scan(_ start: Int, _ step: Int) -> Int? {
            var i = start
            while i >= 0 && i < count {
                if isSelectable(i) { return i }
                i += step
            }
            return nil
        }

        // The list can shrink or turn a selected row into a header between key
        // events. Never pass a stale index (including NSNotFound) to the callback.
        switch move {
        case .home:
            return scan(0, 1)
        case .end:
            return scan(count - 1, -1)
        case _ where !(0..<count).contains(selected) || !isSelectable(selected):
            let start = firstVisible == NSNotFound ? 0 : min(max(firstVisible, 0), count - 1)
            return scan(start, 1) ?? scan(start, -1)
        case .up, .down:
            let step = move == .down ? 1 : -1
            let next = min(max(selected + step, 0), count - 1)
            return scan(next, step) ?? selected
        case .pageUp(let pageSize):
            let delta = max(1, pageSize)
            let target = max(0, selected - delta)
            return scan(target, -1) ?? scan(target, 1)
        case .pageDown(let pageSize):
            let delta = max(1, pageSize)
            let target = selected + min(count - 1 - selected, delta)
            return scan(target, 1) ?? scan(target, -1)
        }
    }
}
