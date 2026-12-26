import AppKit
import SwiftUI

/// High-speed single-column list backed by `NSTableView` with recycled SwiftUI `NSHostingView` cells.
///
/// Designed for frame-locked 120Hz keyboard navigation (`↑`/`↓`, `j`/`k`, `Home`/`End`, `g`/`G`, `Return`):
/// selection updates are native AppKit highlights (<1 ms) and data changes use `RowDiff` for surgical
/// single-row reloads instead of SwiftUI `List` re-layout passes.
public struct TableList<Item: Identifiable & Equatable, Row: View>: NSViewRepresentable where Item.ID: Hashable {
    public struct MenuEntry {
        public let title: String
        public let action: () -> Void
        public init(title: String, action: @escaping () -> Void) {
            self.title = title
            self.action = action
        }
    }

    public let items: [Item]
    @Binding public var selection: Item.ID?
    public let rowHeight: CGFloat
    /// Optional per-row custom height (e.g. compact section headers).
    public var heightOf: ((Item) -> CGFloat?)?
    /// Increment to make the underlying `NSTableView` the window's first responder.
    public var focusRequest: Int
    /// When `true`, single mouse click activates the clicked row immediately while keyboard
    /// `j`/`k`/`↑`/`↓` moves selection without activating until `Return`.
    public var activateOnSingleClick: Bool
    /// Called on `Return`/`Enter`, double-click, or (when `activateOnSingleClick` is true) single click.
    public var onActivate: ((Item) -> Void)?
    /// Called once the selection stays on an item for `dwellDuration`.
    public var onDwell: ((Item) -> Void)?
    public var dwellDuration: Duration
    /// Called for unmodified single-character keys (e.g. `d`, `c`, `l`); return `true` if handled.
    public var onKey: ((Item, Character) -> Bool)?
    /// Called when `↓`/`j` is pressed on the last row or when the last row scrolls into view.
    public var onReachEnd: (() -> Void)?
    /// Called with a row index when the cell is dequeued for display.
    public var onRowShown: ((Int) -> Void)?
    /// Rows rejected here cannot be selected and are skipped by `ListMotion`.
    public var isSelectable: ((Item) -> Bool)?
    /// Dynamic right-click context menu entries for a row.
    public var contextMenu: ((Item) -> [MenuEntry])?
    @ViewBuilder public let row: (Item) -> Row

    public init(
        items: [Item],
        selection: Binding<Item.ID?>,
        rowHeight: CGFloat = 64,
        heightOf: ((Item) -> CGFloat?)? = nil,
        focusRequest: Int = 0,
        activateOnSingleClick: Bool = false,
        onActivate: ((Item) -> Void)? = nil,
        onDwell: ((Item) -> Void)? = nil,
        dwellDuration: Duration = .milliseconds(150),
        onKey: ((Item, Character) -> Bool)? = nil,
        onReachEnd: (() -> Void)? = nil,
        onRowShown: ((Int) -> Void)? = nil,
        isSelectable: ((Item) -> Bool)? = nil,
        contextMenu: ((Item) -> [MenuEntry])? = nil,
        @ViewBuilder row: @escaping (Item) -> Row
    ) {
        self.items = items
        self._selection = selection
        self.rowHeight = rowHeight
        self.heightOf = heightOf
        self.focusRequest = focusRequest
        self.activateOnSingleClick = activateOnSingleClick
        self.onActivate = onActivate
        self.onDwell = onDwell
        self.dwellDuration = dwellDuration
        self.onKey = onKey
        self.onReachEnd = onReachEnd
        self.onRowShown = onRowShown
        self.isSelectable = isSelectable
        self.contextMenu = contextMenu
        self.row = row
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> NSScrollView {
        let table = KeyTable()
        table.headerView = nil
        table.style = .inset
        table.rowHeight = rowHeight
        table.usesAutomaticRowHeights = false
        table.allowsEmptySelection = true
        table.allowsTypeSelect = false
        table.addTableColumn(NSTableColumn(identifier: .init("row")))
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.action = #selector(Coordinator.singleClicked)
        table.doubleAction = #selector(Coordinator.doubleClicked)
        if contextMenu != nil {
            table.menu = NSMenu()
            table.menu?.delegate = context.coordinator
        }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        context.coordinator.table = table
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.applying = true
        defer { c.applying = false }
        let previous = c.parent
        c.parent = self
        let oldItems = previous?.items ?? []
        // Preserve Array's fast equality check for selection-only updates.
        if items != oldItems {
            if let changed = RowDiff.changedRows(old: oldItems, new: items) {
                c.table?.reloadData(forRowIndexes: changed, columnIndexes: [0])
            } else {
                if items.isEmpty { c.table?.scroll(.zero) }
                c.table?.reloadData()
            }
        }
        c.applySelection()
        if focusRequest != (previous?.focusRequest ?? 0), let table = c.table {
            DispatchQueue.main.async { [weak c, weak table] in
                guard let c, let table, c.table === table else { return }
                table.window?.makeFirstResponder(table)
            }
        }
    }

    public static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.dwellTask?.cancel()
        coordinator.table = nil
        coordinator.parent = nil
    }

    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        var parent: TableList?
        weak var table: KeyTable?
        private var items: [Item] { parent?.items ?? [] }
        fileprivate var applying = false
        private(set) var dwellTask: Task<Void, Never>?
        private var dwellID: Item.ID?
        private var menuEntries: [MenuEntry] = []

        public func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard let parent else { return tableView.rowHeight }
            guard items.indices.contains(row) else { return parent.rowHeight }
            return parent.heightOf?(items[row]) ?? parent.rowHeight
        }

        func canSelect(_ row: Int) -> Bool {
            guard items.indices.contains(row), let parent else { return false }
            return parent.isSelectable?(items[row]) ?? true
        }

        public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            canSelect(row)
        }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let parent, items.indices.contains(row) else { return nil }
            // The table already sizes each row. Recycle the hosting view directly.
            let identifier = NSUserInterfaceItemIdentifier("SwiftKeyNavHostCell")
            let content = parent.row(items[row])
            let cell: NSHostingView<Row>
            if let reused = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSHostingView<Row> {
                reused.rootView = content
                cell = reused
            } else {
                cell = NSHostingView(rootView: content)
                cell.identifier = identifier
                cell.sizingOptions = []
            }
            if parent.onRowShown != nil || (row == items.count - 1 && parent.onReachEnd != nil) {
                let id = items[row].id
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.items.indices.contains(row), self.items[row].id == id else { return }
                    self.parent?.onRowShown?(row)
                    if row == self.items.count - 1 { self.parent?.onReachEnd?() }
                }
            }
            return cell
        }

        @objc func singleClicked() {
            if parent?.activateOnSingleClick == true { activate(row: table?.clickedRow ?? -1) }
        }

        @objc func doubleClicked() {
            if parent?.activateOnSingleClick != true { activate(row: table?.clickedRow ?? -1) }
        }

        func activate(row r: Int) {
            if canSelect(r) { parent?.onActivate?(items[r]) }
        }

        func key(_ ch: Character, row r: Int) -> Bool {
            guard canSelect(r) else { return false }
            return parent?.onKey?(items[r], ch) ?? false
        }

        public func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            menuEntries = []
            guard let row = table?.clickedRow, canSelect(row) else { return }
            menuEntries = parent?.contextMenu?(items[row]) ?? []
            for (i, entry) in menuEntries.enumerated() {
                let item = NSMenuItem(title: entry.title, action: #selector(menuAction), keyEquivalent: "")
                item.target = self
                item.tag = i
                menu.addItem(item)
            }
        }

        @objc func menuAction(_ sender: NSMenuItem) {
            guard menuEntries.indices.contains(sender.tag) else { return }
            menuEntries[sender.tag].action()
        }

        public func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applying, let table, let parent else { return }
            let row = table.selectedRow
            let id = items.indices.contains(row) ? items[row].id : nil
            if id != parent.selection { parent.selection = id }
            if row >= 0 { table.scrollRowToVisible(row) }

            dwellTask?.cancel()
            dwellID = nil
            guard let id, canSelect(row), parent.onDwell != nil else { return }
            dwellID = id
            dwellTask = Task { [weak self, delay = parent.dwellDuration] in
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self, let row = self.table?.selectedRow, self.canSelect(row),
                      self.items[row].id == id, self.parent?.selection == id else { return }
                self.parent?.onDwell?(self.items[row])
            }
        }

        func applySelection() {
            guard let table, let parent else { return }
            let selection = parent.selection
            let want = selection.flatMap { id in items.firstIndex { $0.id == id } }
                .flatMap { canSelect($0) ? $0 : nil } ?? -1
            // An insertion can move the selected item without changing the
            // user's choice. Preserve its pending callback across the reload.
            if want < 0 || dwellID != selection || parent.onDwell == nil {
                dwellTask?.cancel()
                dwellID = nil
            }
            guard want != table.selectedRow else { return }
            if want >= 0 {
                table.selectRowIndexes([want], byExtendingSelection: false)
                table.scrollRowToVisible(want)
            } else {
                table.deselectAll(nil)
            }
        }
    }

    public final class KeyTable: NSTableView {
        public override func keyDown(with event: NSEvent) {
            let coordinator = target as? Coordinator
            let ev = KeyLayout.latin(event)
            let mods = ev.modifierFlags.intersection([.command, .option, .control, .shift])
            let chars = ev.charactersIgnoringModifiers
            lazy var visible = rows(in: visibleRect)

            let move: ListMotion.Move?
            switch (ev.keyCode, chars) {
            case _ where mods == [.shift] && chars?.lowercased() == "g":
                move = .end
            case _ where !mods.isEmpty:
                return super.keyDown(with: event)
            case (KeyCode.returnKey, _), (KeyCode.keypadEnter, _):
                if ev.isARepeat { return }
                guard let coordinator else { return super.keyDown(with: event) }
                return coordinator.activate(row: selectedRow)
            case (KeyCode.up, _), (_, "k"): move = .up
            case (KeyCode.down, _), (_, "j"): move = .down
            case (KeyCode.home, _), (_, "g"): move = .home
            case (KeyCode.end, _): move = .end
            case (KeyCode.pageUp, _): move = .pageUp(max(1, visible.length - 1))
            case (KeyCode.pageDown, _): move = .pageDown(max(1, visible.length - 1))
            default: move = nil
            }

            if let move {
                let first = max(visible.location, 0)
                if move == .down, numberOfRows > 0, selectedRow == numberOfRows - 1 {
                    coordinator?.parent?.onReachEnd?()
                }
                if let next = ListMotion.target(
                    move, selected: selectedRow, firstVisible: first, count: numberOfRows,
                    isSelectable: { coordinator?.canSelect($0) ?? true }
                ) {
                    selectRowIndexes([next], byExtendingSelection: false)
                    scrollRowToVisible(next)
                    return
                }
            }

            if mods.isEmpty, !ev.isARepeat, let chars, chars.count == 1, let ch = chars.first,
               coordinator?.key(ch, row: selectedRow) == true { return }
            super.keyDown(with: event)
        }
    }
}
