import AppKit
import ImageIO

@MainActor
enum FilmTests {
    // A plain JPEG with the EXIF block a Fujifilm body would write. Values
    // default to Reggie's Portra.
    private static func fixture(_ url: URL, film: UInt32 = 0x600, sharpness: UInt32 = 2, fuji: Bool = true) throws {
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
            (0x100f, 9, 0), (0x1040, 9, 16), (0x1041, 9, 16), (0x1047, 9, 32), (0x1048, 9, 64),
            (0x104c, 3, 16), (0x104e, 9, 32), (0x1401, 3, film), (0x1402, 3, 0),
        ]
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
        let listed = call("iris_list", [:])
        let rows = listed["photos"] as! [Fields]
        precondition(rows.map { $0["look"] as? String } == ["Reggie's Portra", "≈ Reggie's Portra", "Eterna", nil])
        let revision = listed["revision"] as! String
        let filtered = call("iris_view", ["revision": revision, "view": "grid", "film": "Eterna"])
        precondition(filtered["film_filter"] as? String == "Eterna" && grid.film == "Eterna")
        let missing = call("iris_view", ["revision": revision, "view": "grid", "film": "Velvia"])
        precondition(missing["error"] != nil && grid.film == "Eterna")
        let cleared = call("iris_view", ["revision": revision, "view": "grid", "film": "all"])
        precondition(cleared["film_filter"] as? String == "all" && grid.film == nil)
        editor.setGrid(false)
        editor.select(1)
        EditorTests.wait("Film state") { editor.preview != nil }
        let film = call("iris_state", [:])["film"] as? Fields
        precondition(film?["recipe"] as? String == "Reggie's Portra")
        precondition((film?["differs"] as? [[String: String]])?.first?["photo"] == "-1")
        print("Film tests passed — camera settings, recipe matches, saved edits, card, Grid filter and agents")
    }
}
