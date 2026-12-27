import AppKit

enum Palette: String, CaseIterable {
    case tide
    case blueHour = "blue_hour"
    case iris
    case pollen
    case ember

    static let preferenceKey = "editorColorPalette"
    static var defaults = UserDefaults.standard
    private static weak var picker: PaletteMenu?

    static var current = defaults.string(forKey: preferenceKey)
        .flatMap(Palette.init(rawValue:)) ?? .pollen {
        didSet {
            if current != oldValue { clearStyledSymbols() }
        }
    }

    var title: String {
        switch self {
        case .tide: return "Tide"
        case .blueHour: return "Blue Hour"
        case .iris: return "Iris"
        case .pollen: return "Pollen"
        case .ember: return "Ember"
        }
    }

    var accent: NSColor { colors.accent }
    var hover: NSColor { colors.hover }
    var active: NSColor { colors.active }
    var secondary: NSColor { colors.secondary }
    var onAccent: NSColor { colors.onAccent }

    private var colors: Colors {
        switch self {
        case .tide: return Self.tideColors
        case .blueHour: return Self.blueHourColors
        case .iris: return Self.irisColors
        case .pollen: return Self.pollenColors
        case .ember: return Self.emberColors
        }
    }

    private struct Colors {
        let accent: NSColor
        let hover: NSColor
        let active: NSColor
        let secondary: NSColor
        let onAccent: NSColor

        init(accent: Int, hover: Int, active: Int, secondary: Int, onAccent: Int) {
            self.accent = Self.srgb(accent)
            self.hover = Self.srgb(hover)
            self.active = Self.srgb(active)
            self.secondary = Self.srgb(secondary)
            self.onAccent = Self.srgb(onAccent)
        }

        private static func srgb(_ rgb: Int) -> NSColor {
            NSColor(srgbRed: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
                    blue: Double(rgb & 255) / 255, alpha: 1)
        }
    }

    private static let tideColors = Colors(
        accent: 0x84d9c4, hover: 0xa4e8d6, active: 0x233c38, secondary: 0xb2e8d9, onAccent: 0x102923)
    private static let blueHourColors = Colors(
        accent: 0x90bbf8, hover: 0xb1d0ff, active: 0x28384f, secondary: 0xc1d9fc, onAccent: 0x14253e)
    private static let irisColors = Colors(
        accent: 0xcea9f3, hover: 0xe0c4fb, active: 0x3d2d49, secondary: 0xe8ccf8, onAccent: 0x291735)
    private static let pollenColors = Colors(
        accent: 0xe7d584, hover: 0xf1e4a6, active: 0x403922, secondary: 0xf0e6b7, onAccent: 0x2a240f)
    private static let emberColors = Colors(
        accent: 0xff9474, hover: 0xffb295, active: 0x493029, secondary: 0xffc5b3, onAccent: 0x351c14)

    @MainActor
    static func install(in menu: NSMenu, editor: Editor) {
        let submenu = PaletteMenu(editor: editor)
        for palette in allCases {
            let item = submenu.addItem(
                withTitle: palette.title, action: #selector(Editor.selectPalette(_:)), keyEquivalent: "")
            item.target = editor
            item.representedObject = palette.rawValue
            item.image = palette.swatch()
            item.state = palette == current ? .on : .off
        }
        let item = menu.addItem(withTitle: submenu.title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        picker = submenu
    }

    @MainActor
    static func select(_ palette: Palette, editor: Editor) {
        current = palette
        defaults.set(palette.rawValue, forKey: preferenceKey)
        picker?.didSelect(palette)
        editor.needsDisplay = true
    }

    private func swatch() -> NSImage {
        let fill = accent
        return NSImage(size: NSSize(width: 15, height: 15), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
            fill.setFill()
            circle.fill()
            NSColor.black.withAlphaComponent(0.24).setStroke()
            circle.lineWidth = 0.75
            circle.stroke()
            return true
        }
    }
}

@MainActor
private final class PaletteMenu: NSMenu, NSMenuDelegate {
    private weak var editor: Editor?
    private var committed: Palette?

    init(editor: Editor) {
        self.editor = editor
        super.init(title: "Color Palette")
        delegate = self
    }

    required init(coder: NSCoder) { fatalError("Use init(editor:)") }

    func menuWillOpen(_ menu: NSMenu) {
        committed = Palette.current
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard let committed else { return }
        let highlighted = (item?.representedObject as? String).flatMap(Palette.init(rawValue:))
        preview(highlighted ?? committed)
    }

    func menuDidClose(_ menu: NSMenu) {
        guard let committed else { return }
        self.committed = nil
        preview(committed)
    }

    func didSelect(_ palette: Palette) {
        if committed != nil { committed = palette }
        for item in items {
            item.state = item.representedObject as? String == palette.rawValue ? .on : .off
        }
    }

    private func preview(_ palette: Palette) {
        guard Palette.current != palette else { return }
        Palette.current = palette
        editor?.needsDisplay = true
        // Flush while AppKit is tracking the menu, then return control for keyboard and mouse input.
        if editor?.window?.isVisible == true { editor?.displayIfNeeded() }
    }
}

extension Editor {
    @objc fileprivate func selectPalette(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let palette = Palette(rawValue: raw) else { return }
        Palette.select(palette, editor: self)
    }
}
