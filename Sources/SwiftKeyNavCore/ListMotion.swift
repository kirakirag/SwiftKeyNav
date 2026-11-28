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

        switch move {
        case .home:
            return scan(0, 1)
        case .end:
            return scan(count - 1, -1)
        case .up, .down:
            guard selected >= 0 else {
                let start = min(max(firstVisible, 0), count - 1)
                return scan(start, 1) ?? scan(start, -1)
            }
            let step = move == .down ? 1 : -1
            let next = min(max(selected + step, 0), count - 1)
            return scan(next, step) ?? (isSelectable(selected) ? selected : nil)
        case .pageUp(let pageSize):
            let delta = max(1, pageSize)
            let base = selected >= 0 ? selected : min(max(firstVisible, 0), count - 1)
            let target = max(0, base - delta)
            return scan(target, -1) ?? scan(target, 1)
        case .pageDown(let pageSize):
            let delta = max(1, pageSize)
            let base = selected >= 0 ? selected : min(max(firstVisible, 0), count - 1)
            let target = min(count - 1, base + delta)
            return scan(target, 1) ?? scan(target, -1)
        }
    }
}
