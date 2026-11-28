@_exported import SwiftKeyNavCore
import AppKit
import Carbon.HIToolbox

/// Translates key presses by physical key position on non-Latin keyboard layouts
/// non-Latin keyboard layouts into the user's active ASCII-capable Latin layout,
/// so shortcuts like `j`, `k`, `q`, or `⌘,` behave identically regardless of input source.
///
/// Leave `NSText` first responders untranslated so normal typing stays in the user's script.
public enum KeyLayout {
    /// Returns a copy of `event` carrying its Latin physical-key character when `event` is non-ASCII,
    /// or `event` unchanged when already ASCII or untranslatable.
    public static func latin(_ event: NSEvent) -> NSEvent {
        guard event.type == .keyDown,
              let typed = event.charactersIgnoringModifiers, !typed.isEmpty,
              !typed.unicodeScalars.allSatisfy(\.isASCII),
              let latin = translate(event.keyCode, shift: event.modifierFlags.contains(.shift)) else {
            return event
        }
        return NSEvent.keyEvent(
            with: .keyDown,
            location: event.locationInWindow,
            modifierFlags: event.modifierFlags,
            timestamp: event.timestamp,
            windowNumber: event.windowNumber,
            context: nil,
            characters: latin,
            charactersIgnoringModifiers: latin,
            isARepeat: event.isARepeat,
            keyCode: event.keyCode
        ) ?? event
    }

    /// Translates a hardware `keyCode` on the current ASCII-capable Latin layout.
    public static func translate(_ keyCode: UInt16, shift: Bool) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let ptr = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return OSStatus(-1) }
            return UCKeyTranslate(
                ptr,
                keyCode,
                UInt16(kUCKeyActionDown),
                shift ? UInt32(shiftKey >> 8) & 0xFF : 0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeys,
                chars.count,
                &length,
                &chars
            )
        }
        guard status == noErr, length > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: length)
        return s.unicodeScalars.allSatisfy(\.isASCII) ? s : nil
    }
}
