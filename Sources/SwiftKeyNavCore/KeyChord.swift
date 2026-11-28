import Foundation

/// Standard macOS virtual key codes used by keyboard navigation primitives.
public enum KeyCode {
    public static let returnKey: UInt16 = 36
    public static let tab: UInt16 = 48
    public static let space: UInt16 = 49
    public static let delete: UInt16 = 51
    public static let escape: UInt16 = 53
    public static let keypadEnter: UInt16 = 76
    public static let home: UInt16 = 115
    public static let pageUp: UInt16 = 116
    public static let forwardDelete: UInt16 = 117
    public static let end: UInt16 = 119
    public static let pageDown: UInt16 = 121
    public static let left: UInt16 = 123
    public static let right: UInt16 = 124
    public static let down: UInt16 = 125
    public static let up: UInt16 = 126
}

/// Platform-independent representation of a keyboard chord (lowercased key + modifier flags).
public struct KeyChord: Sendable, Equatable, Hashable {
    public let key: String
    public let command: Bool
    public let shift: Bool
    public let option: Bool
    public let control: Bool

    public init(
        key: String,
        command: Bool = false,
        shift: Bool = false,
        option: Bool = false,
        control: Bool = false
    ) {
        self.key = key
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    /// True when no modifier keys are held.
    public var isPlain: Bool { !command && !shift && !option && !control }

    /// True when only `⌘` is held.
    public var isPlainCommand: Bool { command && !shift && !option && !control }
}

/// Non-character navigation and editing keys identified by hardware key code.
public enum SpecialKey: Sendable, Equatable, Hashable {
    case escape
    case up, down, left, right
    case returnKey
    case tab
    case space
    case home, end
    case pageUp, pageDown
    case delete, forwardDelete

    public static func from(keyCode: UInt16) -> SpecialKey? {
        switch keyCode {
        case KeyCode.escape: .escape
        case KeyCode.up: .up
        case KeyCode.down: .down
        case KeyCode.left: .left
        case KeyCode.right: .right
        case KeyCode.returnKey, KeyCode.keypadEnter: .returnKey
        case KeyCode.tab: .tab
        case KeyCode.space: .space
        case KeyCode.home: .home
        case KeyCode.end: .end
        case KeyCode.pageUp: .pageUp
        case KeyCode.pageDown: .pageDown
        case KeyCode.delete: .delete
        case KeyCode.forwardDelete: .forwardDelete
        default: nil
        }
    }
}
