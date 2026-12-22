import AppKit
import Carbon.HIToolbox

/// What a key press on the board means.
public enum BoardCommand: Equatable {
    case move(CursorMove)
    case open
    /// Whichever of the diff and GitHub a plain open doesn't do.
    case openOther
    case copy
    case hide
    case undoHide
    case switchTab
    case showTab(BoardTab)
    case showFilters
    case nextOwner
    case nextTag
    case clearFilters
    case refresh
    case openSettings
    case showShortcuts

    public init?(event: NSEvent) {
        self.init(
            keyCode: Int(event.keyCode),
            modifiers: event.modifierFlags,
            characters: event.charactersIgnoringModifiers
        )
    }

    /// Nil for anything held with ⌘, ⌥ or ⌃, so ⌘W and ⌘Q still reach the
    /// menu. Letters go by character, not key code, so they follow the
    /// keyboard layout.
    init?(keyCode: Int, modifiers: NSEvent.ModifierFlags, characters: String?) {
        let isReturn = [kVK_Return, kVK_ANSI_KeypadEnter].contains(keyCode)
        if isReturn, modifiers.intersection([.command, .option, .control]) == .command {
            self = .openOther
            return
        }
        guard modifiers.isDisjoint(with: [.command, .option, .control]) else { return nil }
        switch keyCode {
        case kVK_UpArrow: self = .move(.up)
        case kVK_DownArrow: self = .move(.down)
        case kVK_LeftArrow: self = .move(.left)
        case kVK_RightArrow: self = .move(.right)
        case kVK_Return, kVK_ANSI_KeypadEnter: self = .open
        case kVK_Tab: self = .switchTab
        case kVK_Delete, kVK_ForwardDelete: self = .clearFilters
        default:
            switch characters {
            case "?", "/": self = .showShortcuts
            case ",": self = .openSettings
            default:
                switch characters?.lowercased() {
                case "k": self = .move(.up)
                case "j": self = .move(.down)
                case "h": self = .move(.left)
                case "l": self = .move(.right)
                case "c": self = .copy
                case "x": self = .hide
                case "u": self = .undoHide
                case "f": self = .showFilters
                case "o": self = .nextOwner
                case "t": self = .nextTag
                case "r": self = .refresh
                case "1": self = .showTab(.mine)
                case "2": self = .showTab(.reviews)
                default: return nil
                }
            }
        }
    }

    /// Acts on the selected card, so does nothing until one is picked.
    public var needsCard: Bool {
        switch self {
        case .open, .openOther, .copy, .hide: true
        default: false
        }
    }
}

/// Keys that mean something else while the filter menu is open. The rest
/// keep their board meaning.
public enum FilterKey: Equatable {
    case close, up, down, toggle

    public init?(event: NSEvent) {
        self.init(
            keyCode: Int(event.keyCode), modifiers: event.modifierFlags, characters: event.charactersIgnoringModifiers
        )
    }

    init?(keyCode: Int, modifiers: NSEvent.ModifierFlags, characters: String?) {
        if modifiers.isDisjoint(with: [.command, .option, .control]) {
            switch keyCode {
            case kVK_Escape: self = .close; return
            case kVK_Space: self = .toggle; return
            default: break
            }
        }
        switch BoardCommand(keyCode: keyCode, modifiers: modifiers, characters: characters) {
        case .move(.up): self = .up
        case .move(.down): self = .down
        case .open: self = .toggle
        default: return nil
        }
    }
}
