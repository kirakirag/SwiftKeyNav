import Foundation

/// Compares two list snapshots for surgical `NSTableView` reloads.
///
/// When both snapshots have the exact same IDs in the exact same order, returns the `IndexSet`
/// of rows whose content changed (empty when identical). Any insertion, deletion, or reorder
/// returns `nil`, signaling the table to call `reloadData()`.
public enum RowDiff {
    public static func changedRows<T: Identifiable & Equatable>(old: [T], new: [T]) -> IndexSet? {
        guard old.count == new.count else { return nil }
        for i in old.indices where old[i].id != new[i].id {
            return nil
        }
        var changed = IndexSet()
        for i in old.indices where old[i] != new[i] {
            changed.insert(i)
        }
        return changed
    }
}

/// Maps left-hand home-adjacent keys (`q w e r t y`) or `⌘1…⌘9` to an ordered list of sections.
public enum SectionJump {
    public static let defaultLeftHandKeys: [Character] = Array("qwerty")

    public static func section<S>(
        forPlainKey key: String,
        in sections: [S],
        keys: [Character] = defaultLeftHandKeys
    ) -> S? {
        guard key.count == 1, let ch = key.lowercased().first,
              let idx = keys.firstIndex(of: ch),
              idx < sections.count else { return nil }
        return sections[idx]
    }

    public static func section<S>(forCommandDigit key: String, in sections: [S]) -> S? {
        guard key.utf8.count == 1, let n = Int(key), n >= 1, n <= sections.count else { return nil }
        return sections[n - 1]
    }
}
