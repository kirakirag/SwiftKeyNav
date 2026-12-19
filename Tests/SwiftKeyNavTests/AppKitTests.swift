import AppKit
import SwiftUI
import XCTest
@testable import SwiftKeyNav

final class AppKitTests: XCTestCase {
    private struct Row: Identifiable, Equatable {
        let id: Int
        let title: String
    }

    @MainActor
    func testMonitorIsWindowScopedAndDoesNotRewriteUnhandledKeys() async throws {
        let app = NSApplication.shared
        let rect = NSRect(x: 0, y: 0, width: 100, height: 100)
        let first = NSWindow(contentRect: rect, styleMask: [], backing: .buffered, defer: false)
        let second = NSWindow(contentRect: rect, styleMask: [], backing: .buffered, defer: false)
        let anchor = KeyMonitorAnchor.Host(frame: rect)
        var calls = 0
        anchor.handler = { _, _ in calls += 1; return false }
        first.contentView = anchor
        defer { anchor.removeFromSuperview() }
        func key(in window: NSWindow) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                           characters: "ф", charactersIgnoringModifiers: "ф", isARepeat: false, keyCode: 0))
        }
        app.sendEvent(try key(in: second))
        XCTAssertEqual(calls, 0)
        app.sendEvent(try key(in: first))
        XCTAssertEqual(calls, 1)
        anchor.handler = { _, _ in calls += 10; return true }
        app.sendEvent(try key(in: first))
        XCTAssertEqual(calls, 11)
        anchor.removeFromSuperview()
        app.sendEvent(try key(in: first))
        XCTAssertEqual(calls, 11)

        // A hidden test window has no key responder. Check the exact event
        // returned to AppKit separately from the monitor dispatch above.
        let original = try key(in: first)
        let unhandled = LocalKeyMonitor.route(original, ignoreAttachedSheets: true) { _, _ in false }
        XCTAssertTrue(unhandled === original)
        XCTAssertEqual(unhandled?.characters, "ф")
        XCTAssertNil(LocalKeyMonitor.route(original, ignoreAttachedSheets: true) { _, _ in true })
    }

    @MainActor
    func testNonselectableRowsCannotBeActivatedOrReceiveCommands() async {
        let rows = [Row(id: 1, title: "Header"), Row(id: 2, title: "Item")]
        var activated: [Int] = []
        let view = TableList(items: rows, selection: .constant(nil),
                             onActivate: { activated.append($0.id) }, onKey: { _, _ in true },
                             isSelectable: { $0.id != 1 }) { Text($0.title) }
        let c = view.makeCoordinator()
        c.parent = view
        c.items = rows
        for i in [-1, 0, 1, 2] {
            c.activate(row: i)
            XCTAssertEqual(c.key("d", row: i), i == 1)
        }
        XCTAssertEqual(activated, [2])
    }

    @MainActor
    func testDwellSurvivesInsertionButCancelsOnRealSelectionChange() async {
        _ = NSApplication.shared
        let rows = [Row(id: 1, title: "First"), Row(id: 2, title: "Second")]
        var selection: Int?
        var titles: [String] = []
        let view = TableList(items: rows, selection: Binding(get: { selection }, set: { selection = $0 }),
                             onDwell: { titles.append($0.title) }, dwellDuration: .zero) { Text($0.title) }
        let c = view.makeCoordinator()
        c.parent = view
        c.items = rows
        let table = TableList<Row, Text>.KeyTable()
        table.dataSource = c
        c.table = table
        table.reloadData()
        table.selectRowIndexes([0], byExtendingSelection: false)
        let change = Notification(name: NSTableView.selectionDidChangeNotification, object: table)
        c.tableViewSelectionDidChange(change)
        XCTAssertEqual(selection, 1)

        c.items = [Row(id: 3, title: "New"), Row(id: 1, title: "Updated"), rows[1]]
        table.reloadData()
        c.applySelection()
        XCTAssertEqual(table.selectedRow, 1)
        await c.dwellTask?.value
        XCTAssertEqual(titles, ["Updated"])

        c.tableViewSelectionDidChange(change)
        selection = 2
        c.applySelection()
        selection = 1
        c.applySelection()
        await c.dwellTask?.value
        XCTAssertEqual(titles, ["Updated"])
    }

    @MainActor
    func testDwellFollowsTheSelectedIDAndUsesFreshContent() async {
        _ = NSApplication.shared
        let rows = [Row(id: 1, title: "Old"), Row(id: 2, title: "Second")]
        var titles: [String] = []
        let view = TableList(items: rows, selection: .constant(1),
                             onDwell: { titles.append($0.title) }, dwellDuration: .zero) { Text($0.title) }
        let c = view.makeCoordinator()
        c.parent = view
        c.items = rows
        let table = TableList<Row, Text>.KeyTable()
        table.dataSource = c
        c.table = table
        table.reloadData()
        table.selectRowIndexes([0], byExtendingSelection: false)
        let change = Notification(name: NSTableView.selectionDidChangeNotification, object: table)
        c.tableViewSelectionDidChange(change)
        c.items[0] = Row(id: 1, title: "Updated")
        await c.dwellTask?.value
        XCTAssertEqual(titles, ["Updated"])
        c.tableViewSelectionDidChange(change)
        c.items = [rows[1]]
        await c.dwellTask?.value
        XCTAssertEqual(titles, ["Updated"])
    }
}
