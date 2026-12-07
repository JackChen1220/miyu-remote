import AppKit

enum PanelStyle {
    static func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let f = NSTextField(wrappingLabelWithString: text)
        f.font = .systemFont(ofSize: size, weight: weight)
        f.textColor = secondary ? .secondaryLabelColor : .labelColor
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.required, for: .vertical)
        return f
    }
    static func vertical(_ views: [NSView], spacing: CGFloat = 14) -> NSStackView {
        let s = NSStackView(views: views); s.orientation = .vertical; s.alignment = .leading; s.spacing = spacing; s.distribution = .fill
        for v in views { v.translatesAutoresizingMaskIntoConstraints = false; v.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true }
        return s
    }
    static func row(_ views: [NSView], spacing: CGFloat = 12) -> NSStackView {
        let items = views.allSatisfy { $0 is NSButton } ? views + [NSView()] : views
        let s = NSStackView(views: items); s.orientation = .horizontal; s.alignment = .centerY; s.spacing = spacing; s.distribution = .fill
        return s
    }
    static func separator() -> NSBox { let b = NSBox(); b.boxType = .separator; return b }
    static func card(_ title: String, _ views: [NSView]) -> NSView {
        let surface = CardSurface()
        let stack = vertical([label(title, size: 15, weight: .semibold)] + views, spacing: 12)
        surface.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: surface.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -16)
        ])
        return surface
    }
    static func icon(_ symbol: String, size: CGFloat = 20, color: NSColor = .controlAccentColor) -> NSImageView {
        let v = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        v.symbolConfiguration = .init(pointSize: size, weight: .medium); v.contentTintColor = color
        v.widthAnchor.constraint(equalToConstant: size + 4).isActive = true
        v.heightAnchor.constraint(equalToConstant: size + 4).isActive = true
        return v
    }
    static func asset(_ name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }
}

final class CardSurface: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 16, yRadius: 16)
        NSColor.controlBackgroundColor.setFill(); path.fill()
        NSColor.separatorColor.withAlphaComponent(0.45).setStroke(); path.lineWidth = 1; path.stroke()
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}

final class NavigationButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        if state == .on {
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        super.draw(dirtyRect)
    }
}

/// An original schematic, rather than a photograph of a different remote model.
final class RemoteIllustration: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let width: CGFloat = 70, x = (bounds.width - width) / 2, y: CGFloat = 8
        NSColor(calibratedWhite: 0.12, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: 218), xRadius: 24, yRadius: 24).fill()
        NSColor(calibratedWhite: 0.27, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: x + 9, y: y + 52, width: 52, height: 52)).fill()
        NSColor(calibratedWhite: 0.16, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: x + 23, y: y + 66, width: 24, height: 24)).fill()
        for (symbol, rect) in [
            ("power", NSRect(x: x + 27, y: y + 18, width: 16, height: 16)),
            ("checkmark", NSRect(x: x + 29, y: y + 72, width: 12, height: 12)),
            ("arrow.uturn.backward", NSRect(x: x + 14, y: y + 120, width: 15, height: 15)),
            ("house", NSRect(x: x + 41, y: y + 120, width: 15, height: 15)),
            ("mic.fill", NSRect(x: x + 27, y: y + 153, width: 16, height: 20))
        ] {
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                let configured = image.withSymbolConfiguration(.init(paletteColors: [.white])) ?? image
                configured.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.9, respectFlipped: true, hints: nil)
            }
        }
    }
}

final class DemoEditor: NSTextView {
    var onSend: ((String) -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 && !event.modifierFlags.contains(.shift) {
            onSend?(string); string = ""; return
        }
        super.keyDown(with: event)
    }
}
