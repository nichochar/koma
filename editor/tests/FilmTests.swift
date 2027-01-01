import AppKit
import ImageIO

@MainActor
enum FilmTests {
    // A plain JPEG with the EXIF block a Fujifilm body would write. Values
    // default to Reggie's Portra.
    private static func fixture(_ url: URL, film: UInt32 = 0x600, sharpness: UInt32 = 2, grain: [(UInt32, UInt32, UInt32)] = [(0x1047, 9, 32), (0x104c, 3, 16)],
                                range: UInt32 = 0, fuji: Bool = true) throws {
        let context = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.8, green: 0.5, blue: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        let encoded = NSMutableData()
        let writer = CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(writer, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(writer))
        guard fuji else {
            try (encoded as Data).write(to: url)
            return
        }

        func word(_ n: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) } }
        func half(_ n: UInt32) -> [UInt8] { Array(word(n).prefix(2)) }
        func entry(_ tag: UInt32, _ kind: UInt32, _ count: UInt32, _ value: UInt32) -> [UInt8] {
            half(tag) + half(kind) + word(count) + word(value)
        }
        let settings: [(UInt32, UInt32, UInt32)] = [
            (0x1001, 3, sharpness), (0x1002, 3, 0), (0x1003, 3, 0x100), (0x100a, 9, 0), (0x100e, 3, 0x2e0),
            (0x100f, 9, 0), (0x1040, 9, 16), (0x1041, 9, 16), (0x1048, 9, 64), (0x104e, 9, 32),
            (0x1401, 3, film), (0x1402, 3, range),
        ] + grain
        let shift = UInt32(12 + 2 + settings.count * 12 + 4)
        var note = Array("FUJIFILM".utf8) + word(12) + half(UInt32(settings.count))
        for (tag, kind, value) in settings {
            note += tag == 0x100a ? entry(tag, kind, 2, shift) : entry(tag, kind, 1, value)
        }
        note += word(0) + word(40) + word(UInt32(bitPattern: -80))
        var tiff = Array("II".utf8) + half(42) + word(8)
        tiff += half(1) + entry(0x8769, 4, 1, 26) + word(0)
        tiff += half(1) + entry(0x927c, 7, UInt32(note.count), 44) + word(0) + note
        let size = 8 + tiff.count
        let head: [UInt8] = [0xff, 0xd8, 0xff, 0xe1, UInt8(size >> 8), UInt8(size & 255)] + Array("Exif".utf8) + [0, 0]
        try (Data(head + tiff) + (encoded as Data).dropFirst(2)).write(to: url)
    }

    // An agent can pass a listed look straight back while the scan waits.
    private static func checkLooksBeforeScan(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try fixture(folder.appendingPathComponent("1.jpg"), film: 0xc00)
        try fixture(folder.appendingPathComponent("2.jpg"))
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 940, height: 640))
        editor.lookScan.isSuspended = true
        editor.open(folder)
        EditorTests.wait("First preview") { editor.preview != nil }
        let window = editor.makeWindow()
        defer { window.orderOut(nil) }
        let commands = AgentCommands(editor)
        var listed = Fields()
        commands.handle(["tool": "koma_list", "arguments": Fields()]) { listed = $0 }
        let look = (listed["photos"] as! [Fields])[0]["look"] as! String
        precondition(look == "Forte Chrome" && listed["loading_looks"] as? Bool == true && editor.looks.isEmpty)
        var viewed = Fields()
        commands.handle(["tool": "koma_view", "arguments": ["revision": listed["revision"]!, "view": "grid", "film": look] as Fields]) {
            viewed = $0
        }
        let grid = editor.reviewGrid!
        precondition(viewed["error"] == nil && viewed["film_filter"] as? String == look && grid.film == look)
        precondition(grid.tiles.tileRect(for: 0) != nil && grid.tiles.tileRect(for: 1) == nil)
        editor.lookScan.isSuspended = false
        EditorTests.wait("Resumed scan") { !editor.loadingLooks }
        precondition(grid.film == look && grid.looks.count == 2 && grid.tiles.tileRect(for: 1) == nil)
        let doc = editor.draft!
        precondition(doc.film?.recipe == nil && doc.film?.settings.map(\.value).contains("R +2, B -4") == true)
        editor.setGrid(false)
    }

    // Later scan batches must leave the photos on screen where they are.
    private static func checkScrollPosition(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = folder.appendingPathComponent("001.jpg")
        try fixture(first)
        for i in 2...120 {
            try FileManager.default.copyItem(at: first, to: folder.appendingPathComponent(String(format: "%03d.jpg", i)))
        }
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 940, height: 640))
        editor.lookScan.isSuspended = true
        editor.open(folder)
        EditorTests.wait("Long shoot") { editor.preview != nil }
        let window = editor.makeWindow()
        defer { window.orderOut(nil) }
        editor.setGrid(true)
        let grid = editor.reviewGrid!
        let tiles = grid.tiles
        let look = FilmLook(first)!
        func deliver(_ range: Range<Int>) { editor.acceptLooks(editor.files[range].map { ($0, look) }) }
        deliver(20..<100)
        precondition(grid.setFilm(look.title) && grid.selectedIndex == 0)
        tiles.scroll(CGPoint(x: 0, y: tiles.tileRect(for: 60)!.minY + 10))
        let top = tiles.visibleRect.minY
        precondition(top > 500 && grid.selectedIndex == 0)
        deliver(20..<100)
        precondition(tiles.visibleRect.minY == top, "An unchanged batch moved the grid")
        // The first tile in the top row is the one the grid pins.
        let row = tiles.tileRect(for: 60)!.minY
        let pinned = editor.files.indices.first { tiles.tileRect(for: $0)?.minY == row }!
        deliver(100..<120)
        precondition(tiles.visibleRect.minY == top, "Photos added below moved the grid")
        deliver(1..<20)
        let shifted = tiles.tileRect(for: pinned)!.minY - tiles.visibleRect.minY
        precondition(abs(shifted - (row - top)) < 1 && tiles.visibleRect.minY > top, "Photos added above moved the grid")
        precondition(grid.selectedIndex == 0)
        // Keyboard navigation still brings the cursor back into view.
        grid.move(1)
        precondition(tiles.visibleRect.intersects(tiles.tileRect(for: grid.selectedIndex!)!))
        editor.setGrid(false)
    }

    static func run(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Draft refuses symlinks, and macOS temporary folders sit behind /var.
        let path = realpath(folder.path, nil)!
        defer { free(path) }
        let root = URL(fileURLWithPath: String(cString: path))
        let urls = (1...4).map { root.appendingPathComponent("DSCF000\($0).JPG") }
        try fixture(urls[0])
        try fixture(urls[1], sharpness: 0x82)
        try fixture(urls[2], film: 0x700)
        try fixture(urls[3], fuji: false)

        let exact = FilmLook(urls[0])!
        precondition(exact.title == "Reggie's Portra" && exact.simulation == "Classic Chrome" && exact.changes.isEmpty)
        precondition(exact.settings.map(\.value) == ["Auto", "Weak, Small", "Strong", "Weak", "Auto", "R +2, B -4",
                                                     "-1", "-1", "+2", "-2", "-4", "0"])
        let near = FilmLook(urls[1])!
        precondition(near.title == "≈ Reggie's Portra" && near.changes.map(\.name) == ["Sharpness"])
        precondition(near.changes[0].value == "-1" && near.changes[0].recipe == "-2")
        precondition(FilmLook(urls[2])?.title == "Eterna" && FilmLook(urls[3]) == nil)

        // Older bodies pack the grain size and spell out the dynamic range.
        let other = root.appendingPathComponent("other.jpg")
        try fixture(other, grain: [(0x1047, 9, 16)])
        precondition(FilmLook(other)?.title == "Reggie's Portra")
        try fixture(other, grain: [(0x1047, 9, 48)], range: 0x100)
        precondition(FilmLook(other)!.settings.prefix(2).map(\.value) == ["DR100", "Strong, Small"])
        try FileManager.default.removeItem(at: other)

        // A re-encoded save must keep the look, because the scan reads the
        // visible file.
        let doc = try Draft(urls[1])
        precondition(doc.film?.title == near.title)
        var edit = doc.revision.edit
        edit.crop = CGRect(x: 33, y: 21, width: 301, height: 203)
        edit.tone.exposure = 0.2
        let saved = try Archive.save(doc.record, edit: edit, render: Imaging.render)
        precondition(!saved.lossless && FilmLook(urls[1])?.title == near.title)

        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 940, height: 640))
        editor.open(root)
        EditorTests.wait("Film shoot") { editor.preview != nil && !editor.loadingLooks }
        precondition(editor.looks.count == 3 && editor.canUse(35))
        let window = editor.makeWindow()
        defer { window.orderOut(nil) }
        window.makeKeyAndOrderFront(nil)
        for view in [Workspace.crop, .adjust, .compare] {
            editor.navigate(view)
            editor.toggleFilmCard()
            precondition(editor.filmCard?.isShown == true, "No film card in \(view)")
            let card = editor.filmCard!.contentViewController!.view
            card.display()
            editor.toggleFilmCard()
            EditorTests.wait("Close the film card") { editor.filmCard?.isShown == false }
            editor.filmCardClosed = 0
        }
        editor.select(3)
        EditorTests.wait("Photo without film data") { editor.preview != nil }
        precondition(!editor.canUse(35))

        editor.setGrid(true)
        let grid = editor.reviewGrid!
        precondition(grid.looks.map(\.title) == ["Eterna", "Reggie's Portra", "≈ Reggie's Portra"])
        precondition(grid.setFilm("Eterna") && grid.selectedIndex == 2 && !grid.setPicksOnly(true))
        precondition(!grid.setFilm("Velvia") && grid.film == "Eterna")
        grid.reveal(0)
        precondition(grid.film == nil && grid.selectedIndex == 0)

        // Agents read and filter the same looks.
        let commands = AgentCommands(editor)
        func call(_ tool: String, _ arguments: Fields) -> Fields {
            var result: Fields?
            commands.handle(["tool": tool, "arguments": arguments]) { result = $0 }
            EditorTests.wait(tool) { result != nil }
            return result!
        }
        let listed = call("koma_list", [:])
        let rows = listed["photos"] as! [Fields]
        precondition(rows.map { $0["look"] as? String } == ["Reggie's Portra", "≈ Reggie's Portra", "Eterna", nil])
        let revision = listed["revision"] as! String
        let filtered = call("koma_view", ["revision": revision, "view": "grid", "film": "Eterna"])
        precondition(filtered["film_filter"] as? String == "Eterna" && grid.film == "Eterna")
        let missing = call("koma_view", ["revision": revision, "view": "grid", "film": "Velvia"])
        precondition(missing["error"] != nil && grid.film == "Eterna")
        let cleared = call("koma_view", ["revision": revision, "view": "grid", "film": "all"])
        precondition(cleared["film_filter"] as? String == "all" && grid.film == nil)
        editor.setGrid(false)
        editor.select(1)
        EditorTests.wait("Film state") { editor.preview != nil }
        let film = call("koma_state", [:])["film"] as? Fields
        precondition(film?["recipe"] as? String == "Reggie's Portra")
        precondition((film?["differs"] as? [[String: String]])?.first?["photo"] == "-1")
        try checkLooksBeforeScan(root.appendingPathComponent("Unscanned"))
        try checkScrollPosition(root.appendingPathComponent("Long"))
        print("Film tests passed — camera settings, recipe matches, saved edits, card, Grid filter and agents")
    }
}
