import AppKit
import ImageIO

struct CompareTests {
    @MainActor static func run(_ editor: Editor) {
        checkProjection()
        do { try checkAdjustments() } catch { preconditionFailure(error.localizedDescription) }
        checkControls()
        let doc = editor.draft!
        let original = doc.revision
        let originalOutline = editor.compareOutline

        editor.layoutItems()
        let entry = editor.items.first { $0.id == 15 }!.rect.center
        precondition(editor.item(at: entry)?.id == 15, "Compare must be reachable from the editor toolbar")

        editor.action(15)
        precondition(editor.comparing && !editor.focus)
        editor.layoutItems()
        for id: Int32 in [5, 7, 8, 10, 11, 15, 17, 18, 100] {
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

    // Check the same display lists the renderer and mouse handling use.
    private static func checkControls() {
        for width in [940, 941, 980, 1024, 1080, 1119, 1120, 1121, 1152, 1256, 1280, 1297, 1298, 1320, 1512, 2560] {
            for height in [640, 739, 740, 832, 982] {
                var reference: [Int32: CGRect]?
                for view in Workspace.allCases {
                    let variants: [Int32] = view == .compare ? [0, 1, 2, 3] : [0]
                    for outline in variants {
                        for focus: Int32 in [0, 1] {
                            var screen = iris_Screen(width: Double(width), height: Double(height), mode: view.rawValue,
                                outline: outline, count: 200, index: 0, first: 0, focus: focus)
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
                            if view == .grid { precondition(controls.count == header.count) }
                            if view == .compare && focus == 0 {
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
        let revision = call("iris_state")["revision"]!
        _ = call("iris_edit", ["revision": revision, "saturation": -100, "reason": note.reason])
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
        let matchedState = call("iris_view", ["revision": call("iris_state")["revision"]!,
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
