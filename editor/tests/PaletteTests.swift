import AppKit

@MainActor
enum PaletteTests {
    static func run() {
        let previous = Palette.current
        let previousDefaults = Palette.defaults
        let suite = "KomaPaletteTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        Palette.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            Palette.defaults = previousDefaults
            Palette.current = previous
        }

        Palette.current = .tide
        let frame = CGRect(x: 0, y: 0, width: 960, height: 640)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let editor = Editor(frame: frame)
        window.contentView = editor
        let menu = NSMenu(title: "View")
        Palette.install(in: menu, editor: editor)

        let choices = menu.item(withTitle: "Color Palette")!.submenu!
        precondition(choices.items.map(\.title) == Palette.allCases.map(\.title))
        precondition(choices.items.allSatisfy { $0.image != nil })
        precondition(choices.items.filter { $0.state == .on }.map(\.title) == ["Tide"])

        editor.needsDisplay = false
        let item = choices.item(withTitle: "Blue Hour")!
        precondition(NSApplication.shared.sendAction(item.action!, to: item.target, from: item))
        precondition(Palette.current == .blueHour)
        precondition(defaults.string(forKey: Palette.preferenceKey) == "blue_hour")
        precondition(choices.items.filter { $0.state == .on }.map(\.title) == ["Blue Hour"])
        withExtendedLifetime(window) {
            precondition(editor.needsDisplay)
        }

        Palette.select(.pollen, editor: editor)
        precondition(choices.items.filter { $0.state == .on }.map(\.title) == ["Pollen"])
        Palette.current = .iris
        precondition(defaults.string(forKey: Palette.preferenceKey) == "pollen")

        Palette.select(.pollen, editor: editor)
        let delegate = choices.delegate!
        delegate.menuWillOpen?(choices)
        delegate.menu?(choices, willHighlight: item)
        precondition(Palette.current == .blueHour)
        precondition(defaults.string(forKey: Palette.preferenceKey) == "pollen")
        delegate.menu?(choices, willHighlight: nil)
        precondition(Palette.current == .pollen)
        delegate.menu?(choices, willHighlight: item)
        delegate.menuDidClose?(choices)
        precondition(Palette.current == .pollen)

        delegate.menuWillOpen?(choices)
        delegate.menu?(choices, willHighlight: item)
        precondition(NSApplication.shared.sendAction(item.action!, to: item.target, from: item))
        delegate.menuDidClose?(choices)
        precondition(Palette.current == .blueHour)
        precondition(defaults.string(forKey: Palette.preferenceKey) == "blue_hour")

        delegate.menuWillOpen?(choices)
        delegate.menu?(choices, willHighlight: choices.item(withTitle: "Tide"))
        Palette.select(.ember, editor: editor)
        delegate.menu?(choices, willHighlight: item)
        delegate.menuDidClose?(choices)
        precondition(Palette.current == .ember)
        precondition(defaults.string(forKey: Palette.preferenceKey) == "ember")
        precondition(choices.items.filter { $0.state == .on }.map(\.title) == ["Ember"])
    }
}
