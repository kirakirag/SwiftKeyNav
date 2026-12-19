import AppKit
import SwiftUI

/// Snapshot of a window-level keyDown event normalized for deterministic routing.
public struct KeyEventContext: Sendable {
    public let chord: KeyChord
    public let keyCode: UInt16
    public let special: SpecialKey?
    public let isRepeat: Bool
    public let isTextFieldFocused: Bool

    public init(
        chord: KeyChord,
        keyCode: UInt16,
        special: SpecialKey?,
        isRepeat: Bool,
        isTextFieldFocused: Bool
    ) {
        self.chord = chord
        self.keyCode = keyCode
        self.special = special
        self.isRepeat = isRepeat
        self.isTextFieldFocused = isTextFieldFocused
    }
}

/// Zero-lag window-level `NSEvent` local key monitor.
///
/// Handles shortcuts before AppKit's menu bar sees them (eliminating ~20 ms menu-title flash lag),
/// automatically translates non-Latin keyboard layouts via `KeyLayout.latin` when not typing in
/// an `NSText` field, normalizes `⌘⌫` by keyCode, and skips events while an attached sheet is open.
@MainActor
public final class LocalKeyMonitor {
    nonisolated(unsafe) private var token: Any?

    public init() {}

    deinit {
        if let token {
            NSEvent.removeMonitor(token)
        }
    }

    /// Starts monitoring `.keyDown` events. Return `true` from `handler` to consume the event.
    public func start(
        ignoreAttachedSheets: Bool = true,
        handler: @escaping @MainActor (KeyEventContext, NSEvent) -> Bool
    ) {
        stop()
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { original in
            Self.route(original, ignoreAttachedSheets: ignoreAttachedSheets, handler: handler)
        }
    }

    static func route(
        _ original: NSEvent,
        ignoreAttachedSheets: Bool,
        handler: @MainActor (KeyEventContext, NSEvent) -> Bool
    ) -> NSEvent? {
        if ignoreAttachedSheets, let window = original.window,
           window.attachedSheet != nil || window.sheetParent != nil {
            return original
        }
        let isText = original.window?.firstResponder is NSText
        let event = isText ? original : KeyLayout.latin(original)
        let flags = event.modifierFlags
        let rawChars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let keyCode = event.keyCode
        // Normalize Delete/Backspace across modifier combinations (⌘⌫ reports inconsistently).
        let normalizedKey = keyCode == KeyCode.delete ? "\u{7f}" : rawChars
        let chord = KeyChord(
            key: normalizedKey,
            command: flags.contains(.command),
            shift: flags.contains(.shift),
            option: flags.contains(.option),
            control: flags.contains(.control)
        )
        let ctx = KeyEventContext(
            chord: chord,
            keyCode: keyCode,
            special: SpecialKey.from(keyCode: keyCode),
            isRepeat: event.isARepeat,
            isTextFieldFocused: isText
        )
        let handled = handler(ctx, event)
        // Translation is for shortcut matching only. AppKit and other
        // responders must receive the original input if nobody handled it.
        return handled ? nil : original
    }

    public func stop() {
        if let token {
            NSEvent.removeMonitor(token)
            self.token = nil
        }
    }
}

struct KeyMonitorAnchor: NSViewRepresentable {
    let ignoreAttachedSheets: Bool
    let handler: @MainActor (KeyEventContext, NSEvent) -> Bool

    final class Host: NSView {
        let monitor = LocalKeyMonitor()
        var handler: (@MainActor (KeyEventContext, NSEvent) -> Bool)?
        var ignoreAttachedSheets = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            monitor.stop()
            guard window != nil else { return }
            monitor.start(ignoreAttachedSheets: false) { [weak self] ctx, event in
                guard let self, let window = self.window, event.window === window,
                      !self.isHiddenOrHasHiddenAncestor else { return false }
                if self.ignoreAttachedSheets, window.attachedSheet != nil || window.sheetParent != nil {
                    return false
                }
                return self.handler?(ctx, event) ?? false
            }
        }
    }

    func makeNSView(context: Context) -> Host { Host(frame: .zero) }

    func updateNSView(_ view: Host, context: Context) {
        view.ignoreAttachedSheets = ignoreAttachedSheets
        view.handler = handler
    }

    static func dismantleNSView(_ view: Host, coordinator: ()) {
        view.monitor.stop()
        view.handler = nil
    }
}

public extension View {
    /// Installs a zero-lag AppKit local `.keyDown` monitor scoped to this view's lifetime.
    func onLocalKeyDown(
        ignoreAttachedSheets: Bool = true,
        perform handler: @escaping @MainActor (KeyEventContext, NSEvent) -> Bool
    ) -> some View {
        background {
            KeyMonitorAnchor(ignoreAttachedSheets: ignoreAttachedSheets, handler: handler)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
    }
}
