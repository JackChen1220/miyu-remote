import AppKit
import ApplicationServices
import Carbon

struct FocusTarget {
    let pid: pid_t
    let element: AXUIElement
    let initial: String?
    static func capture() -> Self? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.15)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeBitCast(value, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, 0.15)
        var role: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &role)
        guard role as? String != kAXSecureTextFieldSubrole else { return nil }
        return Self(pid: app.processIdentifier, element: element, initial: text(element))
    }
    static func text(_ element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let s = value as? String, s.utf16.count < 200_000 else { return nil }
        return s
    }
    func stillFocused() -> Bool {
        // IME composition can replace the AX wrapper while staying in the same
        // target app. The remote confirmation is still explicit user input.
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }
    func voiceContext() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        return front.processIdentifier == pid || (front.bundleIdentifier?.hasPrefix("com.tencent.inputmethod.wetype") == true)
    }
    func exactElementFocused() -> Bool {
        guard stillFocused() else { return false }
        let app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 0.15)
        var focused: CFTypeRef?
        return AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success && focused.map { CFEqual(element, $0) } == true
    }
    var isTextInput: Bool {
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success, let role = role as? String else { return false }
        return [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role)
    }
}

enum InputControl {
    static let marker: Int64 = 0x4d49564f494345
    static let keys: [String: CGKeyCode] = [
        "return":36, "enter":36, "escape":53, "space":49, "tab":48,
        "up":126, "down":125, "left":123, "right":124,
        "delete":51, "forwarddelete":117, "home":115, "end":119,
        "pageup":116, "pagedown":121, "a":0, "s":1, "d":2, "f":3,
        "h":4, "g":5, "z":6, "x":7, "c":8, "v":9, "b":11,
        "q":12, "w":13, "e":14, "r":15, "y":16, "t":17,
        "1":18, "2":19, "3":20, "4":21, "6":22, "5":23,
        "9":25, "7":26, "8":28, "0":29, "o":31, "u":32,
        "i":34, "p":35, "l":37, "j":38, "k":40, "n":45, "m":46,
        "f1":122, "f2":120, "f3":99, "f4":118, "f5":96
    ]
    static func parse(_ shortcut: String) -> (CGKeyCode, CGEventFlags)? {
        let parts = shortcut.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.last, let key = keys[last] else { return nil }
        var flags: CGEventFlags = []
        for modifier in parts.dropLast() {
            switch modifier {
            case "cmd", "command": flags.insert(.maskCommand)
            case "ctrl", "control": flags.insert(.maskControl)
            case "shift": flags.insert(.maskShift)
            case "alt", "option": flags.insert(.maskAlternate)
            default: return nil
            }
        }
        return (key, flags)
    }
    @discardableResult static func tap(_ shortcut: String) -> Bool {
        guard AXIsProcessTrusted(), let (key, flags) = parse(shortcut) else { return false }
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { return false }
            event.flags = flags; event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.post(tap: .cghidEventTap)
        }
        return true
    }
    @discardableResult static func clearField(_ target: FocusTarget) -> Bool {
        guard AXIsProcessTrusted(), target.isTextInput, target.exactElementFocused() else { return false }
        if let text = FocusTarget.text(target.element) {
            var range = CFRange(location: 0, length: text.utf16.count)
            if let value = AXValueCreate(.cfRange, &range),
               AXUIElementSetAttributeValue(target.element, kAXSelectedTextRangeAttribute as CFString, value) == .success {
                guard target.exactElementFocused() else { return false }
                return tap("delete")
            }
        }
        guard tap("cmd+a"), target.exactElementFocused() else { return false }
        return tap("delete")
    }
    static func voiceKey(down: Bool, rightCommand: Bool) {
        guard AXIsProcessTrusted() else { return }
        let source = CGEventSource(stateID: .privateState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: rightCommand ? 54 : 63, keyDown: down) else { return }
        event.type = .flagsChanged
        var flags = CGEventSource.flagsState(.combinedSessionState)
        if rightCommand { if down { flags.insert(.maskCommand) } else { flags.remove(.maskCommand) } }
        else { if down { flags.insert(.maskSecondaryFn) } else { flags.remove(.maskSecondaryFn) } }
        event.flags = flags; event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.post(tap: .cghidEventTap)
    }
    static func selectWeType() -> Bool {
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        if let p = TISGetInputSourceProperty(current, kTISPropertyInputSourceID),
           Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String == "com.tencent.inputmethod.wetype.pinyin" { return true }
        let filter = [kTISPropertyInputSourceID as String: "com.tencent.inputmethod.wetype.pinyin"] as CFDictionary
        let sources = TISCreateInputSourceList(filter, false).takeRetainedValue() as! [TISInputSource]
        return sources.first.map { TISSelectInputSource($0) == noErr } ?? false
    }
}
