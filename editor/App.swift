import AppKit
#if KOMA_RELEASE
import Sparkle
#endif

@main
@MainActor
final class Koma: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    #if KOMA_RELEASE
    private let updates = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    #endif
    var window: NSWindow!
    var editor: Editor!
    var requested: URL?
    var commands: AgentCommands!
    var bridge: AgentSocket?
    var accessItems: [NSMenuItem] = []
    var accessStatus: NSMenuItem!
    static let socketPath = "/private/tmp/koma-\(getuid())/editor.sock"

    static func main() {
        let app = NSApplication.shared
        let controller = Koma()
        app.delegate = controller
        app.setActivationPolicy(.regular)
        app.appearance = NSAppearance(named: .darkAqua)
        withExtendedLifetime(controller) { app.run() }
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if let editor {
            editor.open(url)
            window.makeKeyAndOrderFront(nil)
        } else {
            requested = url
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(x: 0, y: 0, width: min(1500, visible.width - 60), height: min(980, visible.height - 44))
        editor = Editor(frame: frame)
        window = editor.makeWindow()
        window.setFrameAutosaveName("KomaWindow")
        commands = AgentCommands(editor)
        buildMenus()
        #if KOMA_RELEASE
        updates.startUpdater()
        #endif
        connect(UserDefaults.standard.string(forKey: "agentAccess") ?? "drafts")
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let args = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
        if let url = requested ?? args.map({ URL(fileURLWithPath: $0) }) { editor.open(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let editor, !editor.closing else { return .terminateNow }
        return editor.canLeave() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        editor?.cancelQuestion()
        bridge?.stop()
    }

    private func connect(_ mode: String) {
        commands.enabled = mode != "off"
        commands.draftsOnly = mode == "drafts"
        if !commands.enabled {
            bridge?.stop()
            bridge = nil
        } else if bridge == nil {
            do {
                bridge = try AgentSocket(path: Self.socketPath) { [weak self] request, reply in
                    guard let self else {
                        reply(["error": "Koma is closing."])
                        return
                    }
                    self.commands.handle(request, reply: reply)
                }
            } catch {
                commands.enabled = false
                editor.flash("Agent connection unavailable")
            }
        }
        for item in accessItems { item.state = item.representedObject as? String == mode ? .on : .off }
        accessStatus.title =
            commands.enabled ? "Connected locally" : mode == "off" ? "Access paused" : "Connection unavailable"
    }

    @objc private func agentAccess(_ item: NSMenuItem) {
        if let mode = item.representedObject as? String {
            UserDefaults.standard.set(mode, forKey: "agentAccess")
            connect(mode)
        }
    }

    @objc private func agentHelp() {
        let alert = NSAlert()
        alert.messageText = "Edit together in Koma"
        alert.informativeText = """
            Ask your connected agent to preview the selected shot, try an edit or compare a few frames. Drafts share your undo history.

            Local clients running as your Mac user can request filenames and JPEG previews from the open shoot. Previews may be sent to the agent’s model. Pause access here at any time.

            Drafts Only blocks disk changes. Edit and Save also allows save and restore requests. These can replace the visible file or write a TIFF beside the original.
            """
        alert.addButton(withTitle: "Done")
        alert.addButton(withTitle: "Copy MCP command")
        if alert.runModal() == .alertSecondButtonReturn {
            let path = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/koma-mcp").path
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(
                "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "' mcp",
                forType: .string)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        #if KOMA_RELEASE
        if item.action == #selector(toggleUpdateChecks(_:)) {
            item.state = updates.updater.automaticallyChecksForUpdates ? .on : .off
            return true
        }
        #endif
        guard item.action == #selector(performCommand(_:)), let editor else { return true }
        let id = Int32(item.tag)
        if id == 90 {
            item.title = editor.showsShortcuts ? "Hide Keyboard Shortcuts" : "Show Keyboard Shortcuts"
            return !editor.saving && editor.drag == nil && !editor.files.isEmpty
        }
        if id == 91 { return editor.current != nil }
        if Workspace.allCases.contains(where: { $0.command == id }) {
            item.state = editor.workspace.command == id ? .on : .off
        }
        if id == 34 { item.state = editor.canMatchCrop && editor.matchCrop ? .on : .off }
        return !editor.saving && editor.drag == nil && editor.canUse(id)
    }

    @objc private func performCommand(_ item: NSMenuItem) {
        guard window.attachedSheet == nil else { return }
        if item.tag == 90 {
            editor.shortcuts()
        } else if item.tag == 91 {
            let tile = editor.reviewGrid?.selectedIndex.map { editor.files[$0] }
            if let url = tile ?? editor.draft?.record.thumbnailURL ?? editor.current {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } else {
            editor.action(Int32(item.tag))
        }
    }

    #if KOMA_RELEASE
    @objc private func toggleUpdateChecks(_ sender: NSMenuItem) {
        updates.updater.automaticallyChecksForUpdates.toggle()
    }
    #endif

    func buildMenus() {
        let bar = NSMenu()
        func menu(_ name: String) -> NSMenu {
            let root = NSMenuItem()
            let menu = NSMenu(title: name)
            bar.addItem(root)
            root.submenu = menu
            return menu
        }
        func command(_ group: NSMenu, _ name: String, _ key: String, _ tag: Int) {
            let item = group.addItem(withTitle: name, action: #selector(performCommand(_:)), keyEquivalent: key)
            item.tag = tag
            item.target = self
        }
        let app = menu("Koma")
        app.addItem(
            withTitle: "About Koma", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "")
        #if KOMA_RELEASE
        app.addItem(withTitle: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                    keyEquivalent: "").target = updates
        app.addItem(withTitle: "Automatically Check for Updates", action: #selector(toggleUpdateChecks(_:)),
                    keyEquivalent: "").target = self
        #endif
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Koma", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Koma", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = menu("File")
        command(file, "Open Folder or Photo…", "o", 1)
        command(file, "Show in Finder", "j", 91)
        file.addItem(.separator())
        command(file, "Save Edit", "s", 6)
        command(file, "Save All Edits…", "S", 17)
        command(file, "Restore Original…", "", 14)
        command(file, "Move Photo to Trash…", "\u{8}", 36)
        file.addItem(.separator())
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("Edit")
        command(edit, "Undo", "z", 2)
        command(edit, "Redo", "Z", 3)
        edit.addItem(.separator())
        command(edit, "Rotate Left", "[", 32)
        command(edit, "Rotate Right", "]", 33)
        command(edit, "Draw Horizon", "", 31)
        command(edit, "Reset Current Panel", "", 13)
        let view = menu("View")
        for destination in Workspace.allCases {
            command(view, destination.name.capitalized, "", Int(destination.command))
        }
        view.addItem(.separator())
        command(view, "Previous Photo", "", 7)
        command(view, "Next Photo", "", 8)
        command(view, "Toggle Crop Outline", "", 16)
        command(view, "Match Crop in Compare", "", 34)
        command(view, "Toggle Clean Preview", "", 5)
        command(view, "Film Settings", "", 35)
        view.addItem(
            withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"
        ).keyEquivalentModifierMask = [.control, .command]
        view.addItem(.separator())
        Palette.install(in: view, editor: editor)
        let agents = menu("Agents")
        command(agents, "Ask AI for a Version…", "k", 37)
        command(agents, "Versions…", "J", 38)
        agents.addItem(.separator())
        accessStatus = agents.addItem(withTitle: "Local access", action: nil, keyEquivalent: "")
        agents.addItem(.separator())
        for (title, mode) in [("Pause Access", "off"), ("Drafts Only", "drafts"), ("Edit and Save", "full")] {
            let item = agents.addItem(withTitle: title, action: #selector(agentAccess(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode
            accessItems.append(item)
        }
        agents.addItem(.separator())
        agents.addItem(withTitle: "Connect an Agent…", action: #selector(agentHelp), keyEquivalent: "").target =
            self
        let help = menu("Help")
        command(help, "Show Keyboard Shortcuts", "?", 90)
        NSApp.mainMenu = bar
    }
}
