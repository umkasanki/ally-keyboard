//
//  KeySender.swift
//  AllyKeyboard
//

import Cocoa
import Carbon   // IsSecureEventInputEnabled
import AllyKeyboardCore

/// Sends synthetic keyboard events to the frontmost application.
/// Requires Accessibility permission — call `requestAccessibilityIfNeeded()` at launch.
enum KeySender {

    // MARK: - Public API

    /// Send a key event. `keyID` matches `Key.id` defined in ViewController.
    static func send(_ keyID: String, shifted: Bool = false, modifiers: CGEventFlags = []) {
        // Navigation first, and before the chord branch on purpose. Shift arrives
        // as `shifted`, not inside `modifiers`, and the branch below only runs when
        // `modifiers` is non-empty — so Shift was dropped for every arrow, for Home
        // and for End. Selecting text from this keyboard was simply impossible.
        if let nav = navigation(keyID, modifiers: modifiers) {
            var flags = modifiers.union(nav.extra)
            if shifted { flags.insert(.maskShift) }
            sendKeyCode(nav.code, flags: flags)
            return
        }

        // Chord (Ctrl/Alt/Cmd held): send via virtual keycode + flags so the target
        // app recognises the shortcut — unicode injection ignores modifier flags.
        if !modifiers.isEmpty {
            // Some of the top row's characters have no key of their own. `+` is
            // Shift and `=`, and a lookup by the character alone finds nothing,
            // so Command-plus used to fall through to unicode injection, which
            // carries no modifiers at all: the shortcut simply never arrived.
            if let s = shiftedKeyCodes[keyID] {
                sendKeyCode(s, flags: modifiers.union(.maskShift))
                return
            }
            if let code = keyCode(for: keyID) {
                var flags = modifiers
                if shifted { flags.insert(.maskShift) }
                sendKeyCode(code, flags: flags)
                return
            }
        }
        switch keyID {
        case "Space":     sendKeyCode(49)
        case "Backspace": sendKeyCode(51)
        case "Delete":    sendKeyCode(117)
        case "Return":    sendKeyCode(36)
        case "Tab":       sendKeyCode(48)
        case "Escape":    sendKeyCode(53)
        // The system's capture panel — Shift-Cmd-5. Not Shift-Cmd-3, which fires
        // immediately and gives no choice, and not Shift-Cmd-4, which asks for
        // a rectangle to be dragged. The panel's options are all clicks.
        case "Screenshot": sendKeyCode(23,  flags: [.maskCommand, .maskShift])
        case "Cmd+C":      sendKeyCode(8,   flags: .maskCommand)
        case "Cmd+V":      sendKeyCode(9,   flags: .maskCommand)
        case "Cmd+Z":      sendKeyCode(6,   flags: .maskCommand)
        case "Cmd+A":      sendKeyCode(0,   flags: .maskCommand)
        case "Cmd+X":      sendKeyCode(7,   flags: .maskCommand)
        case "Mute":       sendMediaKey(7)
        case "VolumeDown": sendMediaKey(1)
        case "VolumeUp":   sendMediaKey(0)
        // The same system events a Mac keyboard's top row sends (NX_KEYTYPE_*).
        case "BrightnessUp":   sendMediaKey(2)
        case "BrightnessDown": sendMediaKey(3)
        case "PlayPause":      sendMediaKey(16)
        case "Next":           sendMediaKey(17)
        case "Previous":       sendMediaKey(18)
        case "Eject":          sendMediaKey(14)
        case "fn", "Fn", "Ctrl", "Alt", "Cmd", "CapsLock":
            break // modifier-only keys — no action yet
        case "Hi":
            break // greetings placeholder — not wired yet
        case "LangSwitch", "HideKeyboard":
            break // handled in ViewController before reaching KeySender
        default:
            // Prefer virtual keycode so the active system layout (language) applies;
            // fall back to unicode for anything without a known keycode.
            if let code = keyCode(for: keyID) {
                var flags: CGEventFlags = []
                if shifted { flags.insert(.maskShift) }
                sendKeyCode(code, flags: flags)
            } else {
                let char = shifted ? keyID.uppercased() : keyID.lowercased()
                sendUnicode(char)
            }
        }
    }

    /// Shows the system Accessibility permission prompt if not yet granted.
    static func requestAccessibilityIfNeeded() {
        guard !AXIsProcessTrusted() else { return }
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
    }

    // MARK: - Private helpers

    /// US-ANSI virtual keycodes for keys that can take part in a chord.
    private static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8,
        "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "0": 29,
        "-": 27, "=": 24, "[": 33, "]": 30, "\\": 42, ";": 41, "'": 39,
        ",": 43, ".": 47, "/": 44, "`": 50,
        "Space": 49, "Return": 36, "Tab": 48, "Escape": 53,
        // Without these two a chord on them lost its modifier: the lookup failed
        // and the key fell through to the plain branch below, flagless. ⌘⌫ in
        // Finder — Move to Trash — arrived as a bare ⌫ and only beeped.
        "Backspace": 51, "Delete": 117,
        "ArrowUp": 126, "ArrowDown": 125, "ArrowLeft": 123, "ArrowRight": 124,
        "Home": 115, "End": 119, "PageUp": 116, "PageDown": 121,
    ]

    /// The navigation keys, with Shift honoured — and with the two whose label
    /// means something else on macOS translated to the chord that means it.
    ///
    /// `Home` and `End` are *view* commands here. `StandardKeyBinding.dict` binds
    /// them to `scrollToBeginningOfDocument:` and `scrollToEndOfDocument:` — note
    /// `scroll`, not `move`: they shift the window over the document and leave the
    /// insertion point where it was. What moves the caret to the ends of a line is
    /// `⌘←` and `⌘→` (`moveToLeftEndOfLine:`).
    ///
    /// The user drives with a head tracker and asked for the Windows meaning,
    /// having no use for a key that only scrolls. So these two send the chord that
    /// matches their label, and Shift composes on top of it for free: `⇧⌘←` is
    /// already `moveToLeftEndOfLineAndModifySelection:`, which is exactly
    /// "select to the start of the line".
    ///
    /// PageUp and PageDown keep their own codes: nobody asked for those, and
    /// scrolling by a page is what their label says on either system.
    private static func navigation(_ keyID: String,
                                   modifiers: CGEventFlags) -> (code: CGKeyCode, extra: CGEventFlags)? {
        // Command holds the Windows meaning of Ctrl here: it widens the jump from
        // the line to the whole document. Without this the modifier was swallowed,
        // because Command is already part of what Home and End send — Cmd-Shift-Home
        // did exactly what Shift-Home did.
        let wholeDocument = modifiers.contains(.maskCommand)
        switch keyID {
        case "ArrowUp":    return (126, [])
        case "ArrowDown":  return (125, [])
        case "ArrowLeft":  return (123, [])
        case "ArrowRight": return (124, [])
        case "PageUp":     return (116, [])
        case "PageDown":   return (121, [])
        case "Home":       return wholeDocument ? (126, .maskCommand) : (123, .maskCommand)
        case "End":        return wholeDocument ? (125, .maskCommand) : (124, .maskCommand)
        default:           return nil
        }
    }

    /// Characters that are a key *plus Shift*, not a key. Without these a chord
    /// built on one of them is lost: the top row types `+`, `!`, `?` and `@` as
    /// literals, which is right on its own and useless the moment Command is
    /// held. US-ANSI positions, which is what the virtual keycodes above are.
    private static let shiftedKeyCodes: [String: CGKeyCode] = [
        "+": 24,   // Shift-=
        "_": 27,   // Shift--
        "!": 18, "@": 19, "#": 20, "$": 21, "%": 23, "^": 22, "&": 26, "*": 28,
        "(": 25, ")": 29,
        "?": 44,   // Shift-/
        ":": 41, "\"": 39, "<": 43, ">": 47, "{": 33, "}": 30, "|": 42, "~": 50,
    ]

    static func keyCode(for keyID: String) -> CGKeyCode? {
        keyCodes[keyID] ?? keyCodes[keyID.lowercased()]
    }

    private static let eventSource = CGEventSource(stateID: .hidSystemState)

    /// Where a finished event goes: to whatever application is active, which is
    /// right because this one never is — the keyboard is a non-activating panel
    /// on purpose, so that a key press does not take focus from the document
    /// being typed into.
    private static func deliver(_ event: CGEvent?) {
        event?.post(tap: .cghidEventTap)
    }

    /// The modifiers a chord can carry, with their own virtual keycodes, so that a
    /// chord is pressed and released the way fingers do it on a hardware keyboard.
    private static let modifierKeys: [(flag: CGEventFlags, code: CGKeyCode)] = [
        (.maskCommand, 55), (.maskControl, 59), (.maskAlternate, 58), (.maskShift, 56),
    ]

    /// A chord from a layout file: its key code with its modifiers, plus any
    /// one-shot modifiers the user armed on the keyboard.
    static func sendShortcut(_ chord: Shortcut, adding extra: CGEventFlags) {
        if chord.isModifierTap, let code = CGKeyCode(exactly: chord.keyCode) {
            tapModifier(code)
            return
        }
        var flags = extra
        for m in chord.modifiers {
            switch m {
            case .command:  flags.insert(.maskCommand)
            case .control:  flags.insert(.maskControl)
            case .option:   flags.insert(.maskAlternate)
            case .shift:    flags.insert(.maskShift)
            case .fn:       flags.insert(.maskSecondaryFn)
            // Not held like the others — no key goes down and up for it — so
            // it is left out rather than sent as a flag nothing releases.
            case .capsLock: break
            }
        }
        // A code from a file: one that is no key is ignored, not trapped on.
        guard let code = CGKeyCode(exactly: chord.keyCode) else { return }
        sendKeyCode(code, flags: flags)
    }

    private static func sendKeyCode(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
        let held = modifierKeys.filter { flags.contains($0.flag) }
        // Modifiers down first, one by one, as fingers would press them...
        var pressed: CGEventFlags = []
        for modifier in held {
            pressed.insert(modifier.flag)
            deliver(modifierEvent(modifier.code, down: true, flags: pressed))
            settle()
        }
        let down = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: true)
        down?.flags = flags
        let up = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: false)
        up?.flags = flags
        deliver(down)
        settle()
        deliver(up)
        settle()
        // ...and up again afterwards. Without this the session took its modifier
        // state from the last event, the key-up still flagged ⌘⌃, and kept them
        // held after a chord: the next click from AllyClicker became a ⌘⌃-click.
        // The release must be a real key-up: the event source keeps its own table
        // of which keys are down, and a release built as a key-down left ⌘ "down"
        // in it now and then, so ⌘ still came back held.
        for modifier in held.reversed() {
            pressed.remove(modifier.flag)
            deliver(modifierEvent(modifier.code, down: false, flags: pressed))
            settle()
        }
        // Last guard: if the session still believes a chord modifier is down,
        // release it once more.
        let still = CGEventSource.flagsState(.combinedSessionState)
        for modifier in held where still.contains(modifier.flag) {
            deliver(modifierEvent(modifier.code, down: false, flags: []))
        }
    }

    // MARK: - Focus

    /// Whether what is typed now is a secret: some application has secure
    /// input on — Cocoa password fields do, and so does a terminal at a
    /// password prompt (sudo, ssh) when it detects one or has Secure Keyboard
    /// Entry on — or the focused element is a password field as Accessibility
    /// reports it, for the fields that do not turn secure input on.
    static func isSecretInput() -> Bool {
        isSecureInputOn() || isFocusOnPasswordField()
    }

    /// Cheap enough for every keystroke.
    static func isSecureInputOn() -> Bool {
        IsSecureEventInputEnabled()
    }

    private static func isFocusOnPasswordField() -> Bool {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
        let app = AXUIElementCreateApplication(pid)
        // On the main thread: a busy application must not hold the keyboard up
        // for the default six seconds. Set on this application's element only,
        // as AppSwitcherPanel does — on the system-wide element it would cut
        // the timeout of every Accessibility call this process makes.
        AXUIElementSetMessagingTimeout(app, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString,
                                            &focused) == .success,
              let element = focused else { return false }
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSubroleAttribute as CFString, &subrole)
        return (subrole as? String) == (kAXSecureTextFieldSubrole as String)
    }

    // MARK: - Shift held for a click

    private static let leftShift: CGKeyCode = 56
    /// Modifiers this keyboard is holding down on purpose; the guard leaves them be.
    private static var heldByKeyboard: Set<CGKeyCode> = []

    static var isHoldingShift: Bool { heldByKeyboard.contains(leftShift) }

    /// Holds ⇧ down in the system itself, not only for this keyboard's next key,
    /// so that a click from the head mouse arrives as a ⇧-click and extends the
    /// selection to where it lands — the macOS way to select between two points.
    static func holdShift(_ on: Bool) {
        guard on != isHoldingShift else { return }
        if on { heldByKeyboard.insert(leftShift) } else { heldByKeyboard.remove(leftShift) }
        deliver(modifierEvent(leftShift, down: on, flags: heldFlags))
    }

    // MARK: - ⌘ ⌥ ⌃ held for clicks

    /// The armed modifiers that also mean something to a click: ⌘-click adds a
    /// file to the selection, ⌥-click and ⌃-click have their own meanings.
    private static let clickModifiers: [(flag: CGEventFlags, code: CGKeyCode)] = [
        (.maskCommand, 55), (.maskAlternate, 58), (.maskControl, 59),
    ]

    /// Every flag this keyboard is holding down, for the events that change them.
    private static var heldFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if heldByKeyboard.contains(leftShift) { flags.insert(.maskShift) }
        for (flag, code) in clickModifiers where heldByKeyboard.contains(code) { flags.insert(flag) }
        return flags
    }

    /// Holds exactly these of ⌘ ⌥ ⌃ down in the system, so that clicks from the
    /// head mouse arrive with them: arm ⌘ and click files 1, 3 and 7 to select
    /// all three, then tap ⌘ again to let it go. Asked for on 2026-12-03,
    /// in this form: unlike ⇧, a click does not spend them, only a key or a
    /// second tap does; the lit key shows they are still down.
    static func holdModifiers(_ wanted: CGEventFlags) {
        for (flag, code) in clickModifiers {
            let want = wanted.contains(flag)
            guard want != heldByKeyboard.contains(code) else { continue }
            if want { heldByKeyboard.insert(code) } else { heldByKeyboard.remove(code) }
            deliver(modifierEvent(code, down: want, flags: heldFlags))
        }
    }

    // MARK: - Stuck-modifier guard

    /// Every modifier key, left and right, by keycode.
    private static let allModifierCodes: [CGKeyCode] = [55, 54, 59, 62, 58, 61, 56, 60]
    /// How long a modifier may sit "held" with no finger on it before it is let go.
    private static let stuckAfter: TimeInterval = 2
    private static var heldSince: [CGKeyCode: Date] = [:]
    private static var stuckGuard: Timer?

    /// Releases a modifier the session still counts as held after everyone has
    /// let go of it. Seen on 2026-11-02, again: ⌘ stuck down in the session while
    /// the hardware had it up, so every click became a ⌘-click — whichever of
    /// this keyboard, AllyClicker or SmartNav left it there. A release posted from
    /// this keyboard's own source clears it (⌘ then Esc did, by hand), so the
    /// guard sends just that.
    ///
    /// A finger on a real keyboard shows in the hardware state and is left
    /// alone; a chord of ours runs on the main thread and is over before the
    /// timer can fire. What it cannot tell apart is another program holding a
    /// modifier on purpose for longer than `stuckAfter`.
    static func startStuckModifierGuard() {
        guard stuckGuard == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { _ in releaseStuckModifiers() }
        RunLoop.main.add(timer, forMode: .common)
        stuckGuard = timer
    }

    private static func releaseStuckModifiers() {
        let now = Date()
        for code in allModifierCodes {
            let held = CGEventSource.keyState(.combinedSessionState, key: code)
            let pressed = CGEventSource.keyState(.hidSystemState, key: code)
            guard held, !pressed, !heldByKeyboard.contains(code) else { heldSince[code] = nil; continue }
            guard let since = heldSince[code] else { heldSince[code] = now; continue }
            guard now.timeIntervalSince(since) >= stuckAfter else { continue }
            NSLog("AllyKeyboard: modifier keycode %d held with no key down for %.0fs, releasing",
                  Int(code), now.timeIntervalSince(since))
            deliver(modifierEvent(code, down: false, flags: []))
            heldSince[code] = nil
        }
    }

    /// A short pause between the steps of a chord, so they are taken in order,
    /// the way the hardware spaces them, instead of arriving in one burst.
    private static func settle() {
        usleep(8_000)
    }

    /// A modifier key changing state: a flags-changed event, as the hardware sends.
    /// A modifier pressed and let go on its own — what "press ⌘ twice" and
    /// the like listen for.
    private static func tapModifier(_ code: CGKeyCode) {
        let flag: CGEventFlags
        switch code {
        case 55, 54: flag = .maskCommand
        case 59, 62: flag = .maskControl
        case 58, 61: flag = .maskAlternate
        case 56, 60: flag = .maskShift
        default:     flag = .maskSecondaryFn
        }
        deliver(modifierEvent(code, down: true, flags: flag))
        settle()
        deliver(modifierEvent(code, down: false, flags: []))
        settle()
    }

    private static func modifierEvent(_ code: CGKeyCode, down isDown: Bool, flags: CGEventFlags) -> CGEvent? {
        let event = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: isDown)
        event?.type = .flagsChanged
        event?.flags = flags
        return event
    }

    private static func sendMediaKey(_ keyCode: Int32) {
        let data1down = Int((keyCode << 16) | (0xa << 8))
        let data1up   = Int((keyCode << 16) | (0xb << 8))
        let down = NSEvent.otherEvent(with: .systemDefined, location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: 0xa00),
            timestamp: 0, windowNumber: 0, context: nil,
            subtype: 8, data1: data1down, data2: -1)
        let up = NSEvent.otherEvent(with: .systemDefined, location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: 0xb00),
            timestamp: 0, windowNumber: 0, context: nil,
            subtype: 8, data1: data1up, data2: -1)
        deliver(down?.cgEvent)
        deliver(up?.cgEvent)
    }

    /// Type a literal string (used to insert a chosen suggestion).
    static func sendText(_ string: String) {
        sendUnicode(string)
    }

    private static func sendUnicode(_ string: String) {
        var chars = Array(string.utf16)
        let down = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: true)
        down?.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
        let up = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: false)
        up?.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
        deliver(down)
        deliver(up)
    }
}
