import XCTest
@testable import SwiftKeyNavCore

final class SwiftKeyNavCoreTests: XCTestCase {
    private struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let selectable: Bool
        init(_ id: String, _ title: String = "", selectable: Bool = true) {
            self.id = id; self.title = title; self.selectable = selectable
        }
    }

    func testKeyChordPropertiesAndSpecialKeys() {
        let plain = KeyChord(key: "j")
        XCTAssertTrue(plain.isPlain)
        XCTAssertFalse(plain.isPlainCommand)

        let cmd = KeyChord(key: "k", command: true)
        XCTAssertFalse(cmd.isPlain)
        XCTAssertTrue(cmd.isPlainCommand)

        let shiftCmd = KeyChord(key: "a", command: true, shift: true)
        XCTAssertFalse(shiftCmd.isPlainCommand)

        XCTAssertEqual(SpecialKey.from(keyCode: KeyCode.escape), .escape)
        XCTAssertEqual(SpecialKey.from(keyCode: KeyCode.returnKey), .returnKey)
        XCTAssertEqual(SpecialKey.from(keyCode: KeyCode.keypadEnter), .returnKey)
        XCTAssertEqual(SpecialKey.from(keyCode: KeyCode.up), .up)
        XCTAssertEqual(SpecialKey.from(keyCode: KeyCode.down), .down)
        XCTAssertEqual(SpecialKey.from(keyCode: KeyCode.delete), .delete)
        XCTAssertNil(SpecialKey.from(keyCode: 999))
    }

    func testListMotionStartsAtFirstVisibleAndSkipsNonSelectable() {
        let rows = [
            Row("h0", "Header", selectable: false),
            Row("a", "A"),
            Row("h1", "Header 2", selectable: false),
            Row("b", "B"),
            Row("c", "C"),
        ]
        let sel: (Int) -> Bool = { rows[$0].selectable }

        // Unselected up/down starts at firstVisible (skipping header)
        XCTAssertEqual(ListMotion.target(.down, selected: -1, firstVisible: 0, count: rows.count, isSelectable: sel), 1)
        XCTAssertEqual(ListMotion.target(.up, selected: -1, firstVisible: 2, count: rows.count, isSelectable: sel), 3)

        // Stepping skips non-selectable row 2
        XCTAssertEqual(ListMotion.target(.down, selected: 1, firstVisible: 0, count: rows.count, isSelectable: sel), 3)
        XCTAssertEqual(ListMotion.target(.up, selected: 3, firstVisible: 0, count: rows.count, isSelectable: sel), 1)

        // Home/End skip non-selectable boundary rows
        XCTAssertEqual(ListMotion.target(.home, selected: 4, firstVisible: 0, count: rows.count, isSelectable: sel), 1)
        XCTAssertEqual(ListMotion.target(.end, selected: 1, firstVisible: 0, count: rows.count, isSelectable: sel), 4)

        // PageUp / PageDown clamp cleanly
        XCTAssertEqual(ListMotion.target(.pageDown(10), selected: 1, firstVisible: 0, count: rows.count, isSelectable: sel), 4)
        XCTAssertEqual(ListMotion.target(.pageUp(10), selected: 4, firstVisible: 0, count: rows.count, isSelectable: sel), 1)

        // Empty list returns nil
        XCTAssertNil(ListMotion.target(.down, selected: -1, firstVisible: 0, count: 0))
    }

    func testRowDiffDetectsSurgicalEditsVsStructuralChange() {
        let a = [Row("1", "One"), Row("2", "Two"), Row("3", "Three")]
        let same = [Row("1", "One"), Row("2", "Two"), Row("3", "Three")]
        let edited = [Row("1", "One"), Row("2", "Two!"), Row("3", "Three")]
        let reordered = [Row("2", "Two"), Row("1", "One"), Row("3", "Three")]
        let shorter = [Row("1", "One"), Row("2", "Two")]

        XCTAssertEqual(RowDiff.changedRows(old: a, new: same), IndexSet())
        XCTAssertEqual(RowDiff.changedRows(old: a, new: edited), IndexSet(integer: 1))
        XCTAssertNil(RowDiff.changedRows(old: a, new: reordered))
        XCTAssertNil(RowDiff.changedRows(old: a, new: shorter))
    }

    func testListMotionNeverProbesAStaleRowOrOverflowsPageSize() {
        let moves: [ListMotion.Move] = [.up, .down, .home, .end, .pageUp(Int.max), .pageDown(Int.max)]
        for move in moves {
            for selection in [-1, 0, 1, 2, 3, NSNotFound] {
                let result = ListMotion.target(move, selected: selection, firstVisible: NSNotFound, count: 3) {
                    XCTAssertTrue((0..<3).contains($0))
                    return $0 == 1
                }
                XCTAssertEqual(result, 1)
            }
            XCTAssertNil(ListMotion.target(move, selected: 42, firstVisible: 0, count: 2) { _ in false })
        }
        XCTAssertEqual(ListMotion.target(.pageDown(Int.max), selected: 1, firstVisible: 0, count: 5), 4)
        XCTAssertEqual(ListMotion.target(.pageDown(5), selected: -1, firstVisible: 2, count: 10), 2)
    }

    func testSectionJump() {
        let sections = ["all", "pdfs", "recent", "settings"]
        XCTAssertEqual(SectionJump.section(forPlainKey: "q", in: sections), "all")
        XCTAssertEqual(SectionJump.section(forPlainKey: "w", in: sections), "pdfs")
        XCTAssertEqual(SectionJump.section(forPlainKey: "r", in: sections), "settings")
        XCTAssertNil(SectionJump.section(forPlainKey: "t", in: sections))
        XCTAssertEqual(SectionJump.section(forCommandDigit: "1", in: sections), "all")
        XCTAssertEqual(SectionJump.section(forCommandDigit: "4", in: sections), "settings")
        XCTAssertNil(SectionJump.section(forCommandDigit: "5", in: sections))
        XCTAssertNil(SectionJump.section(forCommandDigit: "01", in: sections))
        XCTAssertNil(SectionJump.section(forCommandDigit: "+1", in: sections))
        XCTAssertNil(SectionJump.section(forCommandDigit: "10", in: Array(1...10)))
    }
}
