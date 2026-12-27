import AppKit

extension Editor {
    func makeWindow() -> NSWindow {
        let editor = self
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Koma"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 940, height: 640)
        window.acceptsMouseMovedEvents = true

        window.contentView = editor
        window.delegate = editor
        window.makeFirstResponder(editor)
        // A full-height native titlebar aligns the window controls with the tools.
        let toolbar = NSToolbar(identifier: "Koma")

        toolbar.displayMode = .iconOnly
        window.toolbarStyle = .unified
        window.toolbar = toolbar
        return window
    }
}
