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
        table.activate = { [weak coordinator = context.coordinator, weak table] in
            coordinator?.activate(row: table?.selectedRow ?? -1)
        }
        table.onKey = { [weak coordinator = context.coordinator, weak table] ch in
            coordinator?.key(ch, row: table?.selectedRow ?? -1) ?? false
        }
        table.isSelectable = { [weak coordinator = context.coordinator] i in
            coordinator?.canSelect(i) ?? false
        }
        table.onDownAtEnd = { [weak coordinator = context.coordinator] in
            coordinator?.parent?.onReachEnd?()
        }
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
        c.parent = self
        if items != c.items {
            let changed = RowDiff.changedRows(old: c.items, new: items)
            c.items = items
            if items.isEmpty { c.table?.scroll(.zero) }
            if changed == nil {
                c.table?.reloadData()
            } else if let changed, !changed.isEmpty {
                c.table?.reloadData(forRowIndexes: changed, columnIndexes: [0])
            }
        } else {
            c.items = items
        }
        c.applySelection()
        if focusRequest != c.focusRequest, let table = c.table {
            c.focusRequest = focusRequest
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
        var items: [Item] = []
        var focusRequest = 0
        fileprivate var applying = false
        private(set) var dwellTask: Task<Void, Never>?
        private var dwellID: Item.ID?
        private var menuActions: [() -> Void] = []

        public func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard let parent else { return tableView.rowHeight }
            guard row >= 0, row < items.count, let h = parent.heightOf?(items[row]) else { return parent.rowHeight }
            return h
        }

        func canSelect(_ row: Int) -> Bool {
            guard items.indices.contains(row), let parent else { return false }
            return parent.isSelectable?(items[row]) ?? true
        }

        public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            canSelect(row)
        }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let parent, row >= 0, row < items.count else { return nil }
            let cell = tableView.makeView(withIdentifier: HostCell.id, owner: nil) as? HostCell ?? HostCell()
            cell.show(AnyView(parent.row(items[row])))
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
            guard let parent, parent.activateOnSingleClick,
                  let r = table?.clickedRow, r >= 0, r < items.count else { return }
            activate(row: r)
        }

        @objc func doubleClicked() {
            guard parent?.activateOnSingleClick != true else { return }
            activate(row: table?.clickedRow ?? -1)
        }

        func activate(row r: Int) {
            guard canSelect(r), let onActivate = parent?.onActivate else { return }
            onActivate(items[r])
        }

        func key(_ ch: Character, row r: Int) -> Bool {
            guard canSelect(r), let onKey = parent?.onKey else { return false }
            return onKey(items[r], ch)
        }

        public func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            menuActions = []
            guard let parent, let r = table?.clickedRow, r >= 0, r < items.count,
                  parent.isSelectable?(items[r]) ?? true,
                  let entries = parent.contextMenu?(items[r]) else { return }
            for (i, entry) in entries.enumerated() {
                let item = NSMenuItem(title: entry.title, action: #selector(menuAction), keyEquivalent: "")
                item.target = self
                item.tag = i
                menu.addItem(item)
                menuActions.append(entry.action)
            }
        }

        @objc func menuAction(_ sender: NSMenuItem) {
            guard sender.tag >= 0, sender.tag < menuActions.count else { return }
            menuActions[sender.tag]()
        }

        public func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applying, let table, let parent else { return }
            let r = table.selectedRow
            let id = r >= 0 && r < items.count ? items[r].id : nil
            if id != parent.selection { parent.selection = id }
            if r >= 0 { table.scrollRowToVisible(r) }
            dwellTask?.cancel()
            dwellID = nil
            if canSelect(r), parent.onDwell != nil {
                let id = items[r].id
                dwellID = id
                let delay = parent.dwellDuration
                dwellTask = Task { [weak self] in
                    do { try await Task.sleep(for: delay) } catch { return }
                    guard let self, let row = self.table?.selectedRow, self.canSelect(row),
                          self.items[row].id == id, self.parent?.selection == id else { return }
                    self.parent?.onDwell?(self.items[row])
                }
            }
        }

        func applySelection() {
            guard let table, let parent else { return }
            let want = parent.selection.flatMap { id in items.firstIndex { $0.id == id } }
                .flatMap { canSelect($0) ? $0 : nil } ?? -1
            // An insertion can move the selected item without changing the
            // user's choice. Preserve its pending callback across the reload.
            if want < 0 || dwellID != parent.selection || parent.onDwell == nil {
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

    final class HostCell: NSTableCellView {
        static var id: NSUserInterfaceItemIdentifier { .init("SwiftKeyNavHostCell") }
        private let host = NSHostingView(rootView: AnyView(EmptyView()))

        init() {
            super.init(frame: .zero)
            identifier = Self.id
            host.translatesAutoresizingMaskIntoConstraints = false
            host.sizingOptions = []
            addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: leadingAnchor),
                host.trailingAnchor.constraint(equalTo: trailingAnchor),
                host.topAnchor.constraint(equalTo: topAnchor),
                host.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        func show(_ view: AnyView) { host.rootView = view }
    }

    public final class KeyTable: NSTableView {
        var activate: (() -> Void)?
        var onKey: ((Character) -> Bool)?
        var onDownAtEnd: (() -> Void)?
        var isSelectable: ((Int) -> Bool)?

        public override func keyDown(with event: NSEvent) {
            let ev = KeyLayout.latin(event)
            let mods = ev.modifierFlags.intersection([.command, .option, .control, .shift])
            let chStr = ev.charactersIgnoringModifiers

            if mods.isEmpty, ev.keyCode == KeyCode.returnKey || ev.keyCode == KeyCode.keypadEnter {
                if ev.isARepeat { return }
                if let activate { activate(); return }
                return super.keyDown(with: event)
            }

            // Shift+G jumps to end (vim-style)
            let move: ListMotion.Move?
            if mods == [.shift], chStr?.lowercased() == "g" {
                move = .end
            } else if mods.isEmpty {
                switch (ev.keyCode, chStr) {
                case (KeyCode.up, _), (_, "k"): move = .up
                case (KeyCode.down, _), (_, "j"): move = .down
                case (KeyCode.home, _), (_, "g"): move = .home
                case (KeyCode.end, _): move = .end
                case (KeyCode.pageUp, _): move = .pageUp(max(1, rows(in: visibleRect).length - 1))
                case (KeyCode.pageDown, _): move = .pageDown(max(1, rows(in: visibleRect).length - 1))
                default: move = nil
                }
            } else {
                move = nil
            }

            if let move {
                let firstVisible = max(rows(in: visibleRect).location, 0)
                if move == .down, numberOfRows > 0, selectedRow == numberOfRows - 1 {
                    onDownAtEnd?()
                }
                if let next = ListMotion.target(
                    move,
                    selected: selectedRow,
                    firstVisible: firstVisible,
                    count: numberOfRows,
                    isSelectable: isSelectable ?? { _ in true }
                ) {
                    selectRowIndexes([next], byExtendingSelection: false)
                    scrollRowToVisible(next)
                    return
                }
            }

            if mods.isEmpty, !ev.isARepeat, let chStr, chStr.count == 1, let ch = chStr.first,
               onKey?(ch) == true {
                return
            }
            super.keyDown(with: event)
        }
    }
}
