import Foundation

/// HarmonyOS multimodal key codes used with `uitest uiInput keyEvent <id>`.
///
/// Values follow `@ohos.multimodalInput.keyCode`. The named hardware buttons
/// (Back/Home/Power) are injected via `NamedKey` instead.
public enum HarmonyKeyCode: Int, Sendable {
    case delete = 2055      // KEYCODE_DEL (backspace)
    case forwardDelete = 2071
    case enter = 2054       // KEYCODE_ENTER
    case tab = 2049
    case space = 2050
    case escape = 2070
    case dpadUp = 2012
    case dpadDown = 2013
    case dpadLeft = 2014
    case dpadRight = 2015
    case moveHome = 2080    // KEYCODE_MOVE_HOME
    case moveEnd = 2081
}

/// Result of interpreting a macOS key event for the device.
public enum KeyAction: Equatable, Sendable {
    case text(String)            // printable characters typed into the focused field
    case keyCode(Int)            // a HarmonyOS keyEvent code
    case named(NamedKey)         // hardware button
    case none
}

/// Pure translation of a key press into a device action. `characters` are the
/// event's printable characters (may be empty for function keys); `keyCode` is
/// the macOS virtual keycode.
public enum KeyTranslator {
    // macOS virtual keycodes (subset).
    private static let kVK_Return = 36
    private static let kVK_Tab = 48
    private static let kVK_Delete = 51        // backspace
    private static let kVK_ForwardDelete = 117
    private static let kVK_Escape = 53
    private static let kVK_LeftArrow = 123
    private static let kVK_RightArrow = 124
    private static let kVK_DownArrow = 125
    private static let kVK_UpArrow = 126
    private static let kVK_Enter = 76         // numpad enter

    /// Map an NSTextInputClient editing-command selector name (sent through
    /// `doCommandBySelector` when no input method consumes the key) to a
    /// device action. Pure for testing.
    public static func action(forSelector selector: String) -> KeyAction {
        switch selector {
        case "deleteBackward:": return .keyCode(HarmonyKeyCode.delete.rawValue)
        case "deleteForward:": return .keyCode(HarmonyKeyCode.forwardDelete.rawValue)
        case "insertNewline:", "insertLineBreak:": return .keyCode(HarmonyKeyCode.enter.rawValue)
        case "insertTab:": return .keyCode(HarmonyKeyCode.tab.rawValue)
        case "cancelOperation:": return .named(.back)  // Esc
        case "moveLeft:": return .keyCode(HarmonyKeyCode.dpadLeft.rawValue)
        case "moveRight:": return .keyCode(HarmonyKeyCode.dpadRight.rawValue)
        case "moveUp:": return .keyCode(HarmonyKeyCode.dpadUp.rawValue)
        case "moveDown:": return .keyCode(HarmonyKeyCode.dpadDown.rawValue)
        case "moveToBeginningOfLine:": return .keyCode(HarmonyKeyCode.moveHome.rawValue)
        case "moveToEndOfLine:": return .keyCode(HarmonyKeyCode.moveEnd.rawValue)
        default: return .none
        }
    }

    public static func translate(keyCode: Int, characters: String) -> KeyAction {
        switch keyCode {
        case kVK_Delete: return .keyCode(HarmonyKeyCode.delete.rawValue)
        case kVK_ForwardDelete: return .keyCode(HarmonyKeyCode.forwardDelete.rawValue)
        case kVK_Return, kVK_Enter: return .keyCode(HarmonyKeyCode.enter.rawValue)
        case kVK_Tab: return .keyCode(HarmonyKeyCode.tab.rawValue)
        case kVK_Escape: return .named(.back)
        case kVK_LeftArrow: return .keyCode(HarmonyKeyCode.dpadLeft.rawValue)
        case kVK_RightArrow: return .keyCode(HarmonyKeyCode.dpadRight.rawValue)
        case kVK_UpArrow: return .keyCode(HarmonyKeyCode.dpadUp.rawValue)
        case kVK_DownArrow: return .keyCode(HarmonyKeyCode.dpadDown.rawValue)
        default:
            // Printable text (filter control characters).
            let printable = characters.filter { !$0.isASCII || $0.asciiValue.map { $0 >= 0x20 } ?? true }
            if !printable.isEmpty, printable.unicodeScalars.allSatisfy({ $0.value >= 0x20 }) {
                return .text(printable)
            }
            return .none
        }
    }
}
