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
            let isText = original.window?.firstResponder is NSText
            let event = isText ? original : KeyLayout.latin(original)
            if ignoreAttachedSheets, event.window?.attachedSheet != nil {
                return event
            }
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
            let handled = MainActor.assumeIsolated { handler(ctx, event) }
            return handled ? nil : event
        }
    }

    public func stop() {
        if let token {
            NSEvent.removeMonitor(token)
            self.token = nil
        }
    }
}

private struct LocalKeyMonitorModifier: ViewModifier {
    let ignoreAttachedSheets: Bool
    let handler: @MainActor (KeyEventContext, NSEvent) -> Bool
    @State private var monitor = LocalKeyMonitor()

    func body(content: Content) -> some View {
        content
            .onAppear { monitor.start(ignoreAttachedSheets: ignoreAttachedSheets, handler: handler) }
            .onDisappear { monitor.stop() }
    }
}

public extension View {
    /// Installs a zero-lag AppKit local `.keyDown` monitor scoped to this view's lifetime.
    func onLocalKeyDown(
        ignoreAttachedSheets: Bool = true,
        perform handler: @escaping @MainActor (KeyEventContext, NSEvent) -> Bool
    ) -> some View {
        modifier(LocalKeyMonitorModifier(ignoreAttachedSheets: ignoreAttachedSheets, handler: handler))
    }
}
