import AppKit
import ApplicationServices
import MiVoiceCore

/// Operates only after the user's second physical confirm press, in the same
/// foreground Codex window. It invokes the queue row's existing Steer action;
/// there is no coordinate click, private network request, or repeated Return.
final class CodexQueueAction {
    private let queue = DispatchQueue(label: "local.mivoice.codex-queue")
    private var generation = 0
    private var pending = false
    static let bundleID = "com.openai.codex"
    static func focusedWindow(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 0.08)
        return element(app, kAXFocusedWindowAttribute)
    }
    static func element(_ node: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = value(node, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }
    static func value(_ node: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, attribute as CFString, &value) == .success else { return nil }
        return value
    }
    private static func text(_ node: AXUIElement) -> String {
        for attribute in [kAXDescriptionAttribute, kAXTitleAttribute, "AXLabel"] {
            if let string = value(node, attribute) as? String, !string.isEmpty { return string }
        }
        return ""
    }
    private static func children(_ node: AXUIElement) -> [AXUIElement] {
        if let visible = value(node, "AXVisibleChildren") as? [AXUIElement], !visible.isEmpty { return Array(visible.prefix(250)) }
        return Array(((value(node, kAXChildrenAttribute) as? [AXUIElement]) ?? []).prefix(250))
    }
    private static func position(_ text: String) -> Int? {
        let pattern = "^(?:预览排队中的第\\s*(\\d+)\\s*条消息|Preview queued message\\s*(\\d+))[:：]"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        for group in 1...2 {
            if let range = Range(match.range(at: group), in: text), let position = Int(text[range]) { return position }
        }
        return nil
    }
    func cancel() { generation += 1; pending = false }
    func perform(pid: pid_t, window: AXUIElement?, completion: @escaping (Bool) -> Void) {
        guard !pending, let window, Self.isCurrent(pid, window: window) else { completion(false); return }
        pending = true; generation += 1; let token = generation
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        attempt(pid: pid, window: window, token: token, deadline: deadline, completion: completion)
    }
    private static func isCurrent(_ pid: pid_t, window: AXUIElement) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundleID,
              app.processIdentifier == pid, let current = focusedWindow(pid: pid) else { return false }
        return CFEqual(window, current)
    }
    private func attempt(pid: pid_t, window: AXUIElement, token: Int, deadline: TimeInterval, completion: @escaping (Bool) -> Void) {
        queue.async {
            let scanDeadline = min(deadline, ProcessInfo.processInfo.systemUptime + 0.7)
            let app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 0.06)
            var root = Self.element(app, kAXFocusedUIElementAttribute)
            var result: AXUIElement?
            // Begin near the composer so a long transcript cannot consume the
            // scan budget before we reach the queue beside the input field.
            for _ in 0..<10 {
                guard let node = root, ProcessInfo.processInfo.systemUptime < scanDeadline else { break }
                if let button = Self.findButton(in: node, deadline: scanDeadline) { result = button; break }
                if CFEqual(node, window) { break }
                root = Self.element(node, kAXParentAttribute)
            }
            if result == nil, ProcessInfo.processInfo.systemUptime < scanDeadline { result = Self.findButton(in: window, deadline: scanDeadline) }
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                guard Self.isCurrent(pid, window: window) else { self.pending = false; completion(false); return }
                if let result {
                    // Read the enabled state once more after the asynchronous scan.
                    let enabled = Self.value(result, kAXEnabledAttribute) as? Bool ?? false
                    let success = enabled && AXUIElementPerformAction(result, kAXPressAction as CFString) == .success
                    self.pending = false; completion(success); return
                }
                if ProcessInfo.processInfo.systemUptime < deadline {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.attempt(pid: pid, window: window, token: token, deadline: deadline, completion: completion) }
                } else { self.pending = false; completion(false) }
            }
        }
    }
    private static func findButton(in window: AXUIElement, deadline: TimeInterval) -> AXUIElement? {
        var nodes: [(AXUIElement, Int)] = [(window, 0)], cursor = 0
        var rows: [(CodexQueueCandidate, AXUIElement)] = []
        while cursor < nodes.count && cursor < 1800 && ProcessInfo.processInfo.systemUptime < deadline {
            let (node, depth) = nodes[cursor]; cursor += 1; AXUIElementSetMessagingTimeout(node, 0.04)
            if let ordinal = position(text(node)), let button = rowButton(for: node, deadline: deadline) {
                rows.append((CodexQueueCandidate(position: ordinal, enabled: value(button, kAXEnabledAttribute) as? Bool ?? false), button))
            }
            if depth < 18 { nodes += children(node).map { ($0, depth + 1) } }
        }
        // A partial scan cannot establish which queued message is newest.
        guard cursor >= nodes.count, let index = CodexQueueSelection.newest(rows.map(\.0)) else { return nil }
        return rows[index].1
    }
    private static func rowButton(for preview: AXUIElement, deadline: TimeInterval) -> AXUIElement? {
        var parent = preview
        for _ in 0..<6 {
            guard let next = element(parent, kAXParentAttribute), ProcessInfo.processInfo.systemUptime < deadline else { break }
            parent = next
            var nodes: [(AXUIElement, Int)] = [(parent, 0)], cursor = 0, previewCount = 0
            var buttons: [AXUIElement] = []
            while cursor < nodes.count && cursor < 70 && ProcessInfo.processInfo.systemUptime < deadline {
                let (node, depth) = nodes[cursor]; cursor += 1
                let label = text(node)
                if position(label) != nil { previewCount += 1 }
                if value(node, kAXRoleAttribute) as? String == kAXButtonRole,
                   ["引导", "Steer"].contains(label.trimmingCharacters(in: .whitespacesAndNewlines)) { buttons.append(node) }
                if depth < 5 { nodes += children(node).map { ($0, depth + 1) } }
            }
            guard cursor >= nodes.count else { return nil }
            if previewCount > 1 { return nil }
            if previewCount == 1, buttons.count == 1 { return buttons[0] }
        }
        return nil
    }
}
