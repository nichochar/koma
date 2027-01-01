import AppKit
import ImageIO

struct CompareTests {
    @MainActor static func run(_ editor: Editor) {
        checkProjection()
        do { try checkAdjustments() } catch { preconditionFailure(error.localizedDescription) }
        checkControls()
        checkPrompt()
        let doc = editor.draft!
        let original = doc.revision
        let originalOutline = editor.compareOutline

        editor.layoutItems()
        let entry = editor.items.first { $0.id == 15 }!.rect.center
        precondition(editor.item(at: entry)?.id == 15, "Compare must be reachable from the editor toolbar")

        editor.action(15)
        precondition(editor.comparing && !editor.focus)
        editor.layoutItems()
        for id: Int32 in [5, 7, 8, 10, 11, 15, 17, 18, 36, 37, 38, 100] {
            let point = editor.items.first { $0.id == id }!.rect.center
            precondition(editor.item(at: point)?.id == id, "Compare control has an overlapping hit target")
        }
        precondition(!editor.items.contains { $0.id == 80 })
        editor.action(22)
        editor.action(32)
        editor.change(50, 0.25)
        precondition(doc.revision.matches(original), "Review shortcuts must not edit the crop or tone")

        editor.action(15)
        precondition(editor.comparing, "Clicking the active tab must keep the current view")
        editor.action(16)
        precondition(editor.compareOutline == originalOutline && !editor.canUse(16))
        precondition(!editor.items.contains { $0.id == 16 || $0.id == 34 })
        editor.action(5)
        editor.layoutItems()
        precondition(editor.comparing && editor.focus && !editor.items.contains { $0.id >= 100 })
        editor.action(5)
        editor.action(10)
        precondition(!editor.comparing && !editor.focus && editor.mode == 0 && doc.revision.matches(original))
        editor.compareOutline = originalOutline
    }

    // Exercise the real wrapped input without a Codex connection or a photo.
    @MainActor private static func checkPrompt() {
        let card = AskCard()
        let window = NSWindow(contentViewController: card)
        let scroll = card.view.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSScrollView }.first!
        let field = scroll.documentView as! NSTextView
        precondition(field.isVerticallyResizable && !field.isHorizontallyResizable)
        precondition(scroll.contentSize.height >= 2 * (field.font?.pointSize ?? 13))
        var sent = [String]()
        var closed = false
        card.submit = { sent.append($0) }
        card.dismiss = { closed = true }
        func key(_ code: UInt16, shift: Bool = false) {
            let text = code == 53 ? "\u{1b}" : "\r"
            field.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: shift ? [.shift] : [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
        }
        field.string = "Try a portrait."
        field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
        key(36, shift: true)
        precondition(sent.isEmpty && field.string.hasSuffix("\n"))
        field.insertText("Keep the sky.", replacementRange: field.selectedRange())
        key(36)
        precondition(sent == ["Try a portrait.\nKeep the sky."])
        key(53)
        precondition(closed && sent.count == 1)
    }

    // Check the same display lists the renderer and mouse handling use.
    private static func checkControls() {
        for width in [940, 941, 980, 1024, 1080, 1119, 1120, 1121, 1152, 1256, 1280, 1297, 1298, 1320, 1512, 2560] {
            for height in [640, 739, 740, 832, 982] {
                var reference: [Int32: CGRect]?
                for view in Workspace.allCases {
                    let variants: [Int32] = view == .compare ? [0, 1, 2, 3] : [0]
                    for outline in variants {
                        for variant: Int32 in 0..<4 {
                            let focus = variant & 1
                            let hints = variant >> 1
                            var screen = iris_Screen(width: Double(width), height: Double(height), mode: view.rawValue,
                                outline: outline, count: 200, index: 0, first: 0, focus: focus, shortcuts: hints)
                            var items = [iris_Item](repeating: iris_Item(), count: 256)
                            let count = iris_layout(&screen, &items, 256)
                            let controls = items.prefix(Int(count)).filter { $0.id > 0 }
                            let top = controls.filter { $0.y < iris_header_height() }
                            let header = Dictionary(uniqueKeysWithValues: top.map { ($0.id, $0.rect) })
                            precondition(Set(header.keys) == [1, 2, 3, 4, 5, 6, 10, 11, 15, 17, 18])
                            if let reference { precondition(header == reference, "Header shifted in \(view)") }
                            else { reference = header }
                            for item in controls {
                                let box = item.rect
                                precondition(box.minX >= 0 && box.minY >= 0 &&
                                    box.maxX <= screen.width && box.maxY <= screen.height)
                                precondition(!controls.contains { $0.id != item.id && $0.rect.intersects(box) },
                                             "Overlapping control \(item.id) at \(width) in \(view)")
                                precondition(iris_hit(items, Int(count), box.midX, box.midY) == item.id)
                                if item.kind == 6 || item.kind == 8 { precondition(box.height == 32) }
                                if height == 640 { checkPadding(item) }
                            }
                            let hasToggle = view != .grid || hints == 1
                            precondition(controls.contains { $0.id == 90 } == hasToggle)
                            precondition(items.prefix(Int(count)).contains { $0.kind == 18 } == (hints == 1))
                            if view == .grid { precondition(controls.count == header.count + Int(hints)) }
                            if view == .compare && focus == 0 {
                                for before in [true, false] {
                                    let pane = controls.first { $0.id == (before ? 19 : 29) }!.rect
                                    let buttons = controls.filter { (before ? [16, 34] : [37, 38]).contains($0.id) }
                                    let label = items.prefix(Int(count)).first { $0.kind == 16 && $0.value == (before ? 1 : 0) }!.rect
                                    let row = buttons.reduce(label) { $0.union($1.rect) }
                                    precondition(abs(row.midX - pane.midX) < 0.01)
                                    precondition(row.minX >= pane.minX && row.maxX <= pane.maxX)
                                    for b in buttons {
                                        precondition(b.w == 116 && b.h == 28 && b.rect.midY == label.midY)
                                        precondition(b.rect.minY - pane.maxY == 10)
                                    }
                                }
                                precondition(controls.contains { $0.id == 16 } == (outline & 1 != 0))
                                precondition(controls.contains { $0.id == 34 } == (outline & 2 != 0))
                            }
                        }
                    }
                }
            }
        }
        precondition(uiFont(.control).familyName?.hasPrefix("Inter") == true, "Inter must ship with the app")
        let attrs: [NSAttributedString.Key: Any] = [.font: uiFont(.caption, digits: true)]
        let widths = ["11", "88", "90"].map { ($0 as NSString).size(withAttributes: attrs).width }
        precondition(widths.max()! - widths.min()! < 0.01, "Use tabular digits on numeric controls")
    }

    private static func checkPadding(_ item: iris_Item) {
        func check(_ title: String, icon: Bool = false, key: String = "", compact: Bool = false) {
            let width = chromeWidth(title, compact ? .caption : .control)
            let suffix = key.isEmpty ? 0 : chromeWidth(key, .caption)
            let pack = iris_content(item.w, width, icon, suffix)
            let left = icon ? pack.icon - 9 : pack.text
            let right = item.w - (suffix > 0 ? pack.suffix + suffix : pack.text + pack.width)
            precondition(pack.width == width && min(left, right) >= 12 && abs(left - right) <= 1,
                         "Control \(title) in \(item.w) pt needs width \(width) and balanced padding. Got \(pack)")
        }
        switch item.id {
        case 6:
            check("Save edit", key: item.value == 1 ? "⌘S" : "")
            check("Saving…")
            check("Saved", key: item.value == 1 ? "✓" : "")
        case 10: check("Crop", icon: item.value == 1)
        case 11: check("Adjust", icon: item.value == 1)
        case 13:
            check("Reset color", icon: true)
            check("Reset crop", icon: true)
        case 14: check("Restore original")
        case 15: check("Compare", icon: item.value == 1)
        case 16: check("Outline", icon: true, compact: true)
        case 17: check("Save all…")
        case 18: check("Grid", icon: item.value == 1)
        case 20...25: check("Original")
        case 31:
            check("Draw horizon", icon: true)
            check("Cancel line", icon: true)
        case 34: check("Match crop", icon: true, compact: true)
        case 37: check("Ask AI", icon: true, compact: true)
        case 38:
            check("Versions", icon: true, compact: true)
            check("V12 of 12", icon: true, compact: true)
        default: break
        }
    }

    private static func checkProjection() {
        var r = iris_Recipe()
        r.iw = 400
        r.ih = 300
        r.x = 100
        r.y = 30
        r.w = 100
        r.h = 150
        r.angle = 90

        let originalBounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let original = ComparePhoto(recipe: r, in: originalBounds, original: true)
        precondition(original.frame == originalBounds && original.angle == 0)
        let expected = [CGPoint(x: 80, y: 250), CGPoint(x: 80, y: 150),
                        CGPoint(x: 230, y: 150), CGPoint(x: 230, y: 250)]
        for (point, reference) in zip(original.outline(for: r), expected) {
            precondition(abs(point.x - reference.x) < 0.0001 && abs(point.y - reference.y) < 0.0001,
                         "Original outline must undo the crop's rotation")
        }

        let cropBounds = CGRect(x: 50, y: 70, width: 300, height: 450)
        let after = ComparePhoto(recipe: r, in: cropBounds, original: false)
        precondition(after.frame == cropBounds && after.angle == .pi / 2)
        precondition(after.imageCenter == CGPoint(x: 350, y: 430) && after.imageSize == CGSize(width: 1200, height: 900))
    }

    // Exercise actual Compare pixels with a tiny generated image. The test
    // editor stays detached and only touches its own temporary directory.
    @MainActor private static func checkAdjustments() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let url = folder.appendingPathComponent("colors.png")
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let canvas = CGContext(data: nil, width: 180, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                               space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.setFillColor(red: 0.94, green: 0.1, blue: 0.2, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 90, height: 120))
        canvas.setFillColor(red: 0.1, green: 0.7, blue: 0.9, alpha: 1)
        canvas.fill(CGRect(x: 90, y: 0, width: 90, height: 120))
        let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(file, canvas.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(file))

        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 940, height: 640))
        func ready() {
            EditorTests.wait("Compare color preview") { editor.preview != nil && !editor.painting }
        }
        func pane(original: Bool) -> Data {
            canvas.clear(CGRect(x: 0, y: 0, width: 180, height: 120))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: true)
            let item = iris_Item(id: original ? 19 : 29, kind: 15, x: 0, y: 0, w: 180, h: 120, value: original ? 1 : 0)
            editor.paintCompareItem(item, hot: false)
            canvas.flush()
            return Data(bytes: canvas.data!, count: canvas.bytesPerRow * canvas.height)
        }
        editor.open(url)
        ready()
        editor.action(15)
        editor.compareOutline = true
        let source = pane(original: true)
        precondition(source == pane(original: false), "An unedited image must compare identically")
        let doc = editor.draft!
        let note = ReviewNote(reason: "Remove the competing color.")
        let commands = AgentCommands(editor)
        commands.draftsOnly = true
        func call(_ tool: String, _ arguments: Fields = [:]) -> Fields {
            var result: Fields?
            commands.handle(["tool": tool, "arguments": arguments]) { result = $0 }
            EditorTests.wait(tool) { result != nil }
            precondition(result!["error"] == nil, String(describing: result!["error"]))
            return result!
        }
        let revision = call("koma_state")["revision"]!
        precondition(call("iris_state")["revision"] as? String == revision as? String)
        _ = call("koma_edit", ["revision": revision, "saturation": -100, "reason": note.reason])
        ready()
        let mono = pane(original: false)
        precondition(!editor.hasCompareOutline && !editor.canMatchCrop)
        precondition(pane(original: true) == source && mono != source)
        let sample = 60 * canvas.bytesPerRow + 44 * 4
        precondition(abs(Int(mono[sample]) - Int(mono[sample + 1])) < 4 && mono[sample + 3] == 255,
                     "After must show the desaturated pixels")
        precondition(doc.revision.compareChanges == ["Saturation -100"] && doc.review == note)
        let tone = editor.displayedTone
        editor.displayedTone = Tone(saturation: -50)
        let stale = pane(original: false)
        precondition(stale != mono && stale != source, "Never show an obsolete tone under new settings")
        editor.displayedTone = tone
        editor.before = true
        precondition(pane(original: false) == source, "Space temporarily shows the original")
        editor.before = false

        let saved = try Archive.save(doc.record, edit: doc.revision.edit, review: note, render: Imaging.render)
        editor.acceptSave(saved, for: doc)
        editor.open(url)
        ready()
        precondition(pane(original: true) == source && pane(original: false) == mono,
                     "Reopening must use the original and apply the archived adjustment exactly once")
        let reopened = editor.draft!
        precondition(reopened.review == note && !reopened.dirty)
        reopened.revision = reopened.revision.changed(22)
        editor.updateTone()
        ready()
        precondition(editor.hasCompareOutline && editor.canMatchCrop)
        let mixed = pane(original: false)
        let matchedState = call("koma_view", ["revision": call("koma_state")["revision"]!,
                                               "view": "compare", "match_crop": true])
        precondition(matchedState["match_crop"] as? Bool == true)
        let matched = pane(original: true)
        precondition(matched != source && mixed != matched && mixed == pane(original: false))
        editor.before = true
        precondition(pane(original: false) == matched, "Space keeps matched geometry")
        editor.before = false
        reopened.revision = reopened.revision.changed(13, 1)
        editor.updateTone()
        ready()
        precondition(pane(original: false) == matched && !editor.canMatchCrop,
                     "Match crop must have exactly the edited geometry and the source tones")
    }
}

extension CompareTests {
    @MainActor static func checkVersionsAndTrash(_ fixture: URL, in folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = realpath(folder.path, nil)!
        defer { free(path) }
        let root = URL(fileURLWithPath: String(cString: path))
        let raw = root.appendingPathComponent("RAW")
        try fm.createDirectory(at: raw, withIntermediateDirectories: true)
        let jpg = root.appendingPathComponent("Photo.JPG")
        let raf = raw.appendingPathComponent("PHOTO.raf")
        let second = root.appendingPathComponent("Second.JPG")
        try fm.copyItem(at: fixture, to: jpg)
        try fm.copyItem(at: fixture, to: second)
        let doc = try Draft(jpg)
        let initial = doc.revision
        doc.revision = try validatedEdit(["crop": [0.0, 0.1, 0.8, 0.6]], for: doc)
        doc.checkpoint(from: initial, align: false)
        let wide = doc.revision
        func tryPortrait(_ crop: [Double]) throws -> iris_Recipe {
            try PhotoSuggestion(title: "Portrait", reason: "Keep the whole shape.", crop: crop, exposure: 0.3,
                contrast: nil, highlights: nil, shadows: nil, saturation: nil, warmth: -5).recipe(for: doc)
        }
        precondition((try? tryPortrait([0.8, 0, 0.7, 1])) == nil)
        let version = try tryPortrait([0.5, 0.05, 0.4, 0.9])
        precondition(version.h == 360 && version.w == 240 && version.x == 300)
        let note = ReviewNote(reason: "Keep the whole shape.", pick: true)
        doc.fork(version, note: note, title: "Portrait")
        precondition(doc.versionCount == 2 && doc.versionsPending && doc.undo.isEmpty)
        precondition(doc.chooseVersion(0) && doc.revision.matches(wide) && doc.review == nil)
        doc.travel(forward: false)
        precondition(!doc.dirty && doc.versionsPending)
        precondition(doc.chooseVersion(1) && doc.revision.matches(version) && doc.review == note)
        precondition(doc.chooseVersion(0) && !doc.redo.isEmpty)
        let book = root.appendingPathComponent("alternates.json")
        try doc.keepVersions(at: book)
        let restored = try Draft(jpg)
        restored.loadVersions(at: book)
        precondition(!restored.dirty && restored.versionCount == 2 && !doc.versionsPending)
        precondition(restored.chooseVersion(1) && restored.revision.matches(version) && restored.review == note)

        let solo = try PhotoTrash(doc.record)
        precondition(solo.entries.count == 1)
        try fm.createSymbolicLink(at: raf, withDestinationURL: second)
        precondition((try? PhotoTrash(doc.record)) == nil)
        try fm.removeItem(at: raf)
        try Data([1, 2, 3]).write(to: raf)
        let extra = root.appendingPathComponent("Photo.RAF")
        try fm.copyItem(at: raf, to: extra)
        precondition((try? PhotoTrash(doc.record)) == nil)
        try fm.removeItem(at: extra)
        let stale = try PhotoTrash(doc.record)
        try Data([4, 5]).write(to: raf, options: .atomic)
        do {
            try stale.move { _ in preconditionFailure("Replaced RAW") }
            preconditionFailure("Expected stale plan")
        } catch {}
        do {
            try PhotoTrash(doc.record).move { _ in throw CancellationError() }
            preconditionFailure("Expected rollback")
        } catch is CancellationError {}
        precondition(fm.fileExists(atPath: jpg.path) && fm.fileExists(atPath: raf.path))

        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 1100, height: 710))
        editor.open(root)
        EditorTests.wait("Trash test") { editor.preview != nil }
        precondition(editor.files == [jpg, second])
        // AppKit may clear the Return binding when it builds a destructive alert.
        let window = editor.makeWindow()
        window.orderFront(nil)
        editor.navigate(.compare)
        editor.action(36)
        let sheet = window.attachedSheet!
        precondition(sheet.defaultButtonCell?.title == "Move to Trash")
        precondition(sheet.defaultButtonCell?.keyEquivalent == "\r")
        window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
        EditorTests.wait("Cancel Trash") { window.attachedSheet == nil }
        window.orderOut(nil)
        precondition(editor.files == [jpg, second] && fm.fileExists(atPath: raf.path))
        let other = try Draft(second)
        editor.drafts[second] = other
        let destination = root.appendingPathComponent("MockTrash")
        let plan = try PhotoTrash(doc.record)
        precondition(plan.entries.map(\.relative) == ["Photo.JPG", "RAW/PHOTO.raf"])
        try plan.move { try fm.moveItem(at: $0, to: destination) }
        for entry in plan.entries {
            precondition(fm.fileExists(atPath: destination.appendingPathComponent(entry.relative).path))
            precondition(!fm.fileExists(atPath: entry.url.path))
        }
        editor.didTrash(Set(plan.entries.map(\.url)))
        precondition(editor.current == second && editor.draft === other && editor.files.count == 1)
        editor.didTrash([second])
        precondition(editor.files.isEmpty && editor.preview == nil && editor.draft == nil)

        // Render the selected portrait. Reload with a fresh archive record and
        // verify that revisiting the wide version doesn't replace that render.
        other.revision = wide
        other.fork(version, note: note, title: "Portrait")
        let updated = try Archive.save(other.record, edit: version.edit, review: note, render: Imaging.render)
        other.accept(updated)
        let savedBook = root.appendingPathComponent("saved.json")
        try other.keepVersions(at: savedBook)
        let reopened = try Draft(second)
        reopened.loadVersions(at: savedBook)
        precondition(!reopened.dirty && reopened.activeVersion == 1 && reopened.versionCount == 2)
        precondition(reopened.revision.matches(version) && reopened.review == note)
        let bytes = try Data(contentsOf: second)
        precondition(reopened.chooseVersion(0) && reopened.dirty && reopened.revision.matches(wide))
        precondition((try? Data(contentsOf: second)) == bytes)
        precondition(reopened.chooseVersion(1) && !reopened.dirty)
        print("Compare tests passed — paired Trash, rollback, alternate edits and reopening a saved version")
    }
}
