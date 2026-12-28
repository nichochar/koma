import AppKit
import ImageIO

@main
struct EditorTests {
    static func wait(_ message: String, until finished: () -> Bool) {
        let deadline = Date().addingTimeInterval(12)
        while !finished() {
            precondition(Date() < deadline, message)
            RunLoop.current.run(until: Date().addingTimeInterval(0.015))
        }
    }

    static func fixture(_ file: URL) throws {
        let width = 7728
        let height = 5152
        let c = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for i in 0..<24 {
            c.setFillColor(red: Double(i) / 24, green: 0.65, blue: 1 - Double(i) / 24, alpha: 1)
            c.fill(CGRect(x: i * 322, y: 0, width: 322, height: height))
        }
        // Texture keeps the full-resolution JPEG from collapsing to a tiny solid-color file.
        let bytes = c.data!.assumingMemoryBound(to: UInt8.self)
        var state: UInt32 = 42
        for row in 0..<height {
            let line = bytes + row * c.bytesPerRow
            for x in 0..<width {
                state = state &* 1_664_525 &+ 1_013_904_223
                let delta = UInt8(state >> 26)
                let pixel = line + 4 * x
                pixel[0] = pixel[0] &+ delta
                pixel[1] = pixel[1] &+ delta
                pixel[2] = pixel[2] &+ delta
            }
        }
        let destination = CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(
            destination, c.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
    }

    // Fractional edges must never double-dim a row or leave a bright seam.
    static func checkCropShade() {
        for scale in [1, 2] {
            let c = CGContext(data: nil, width: 64 * scale, height: 48 * scale,
                              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.translateBy(x: 0, y: CGFloat(c.height))
            c.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            let area = CGRect(x: 0, y: 0, width: 64, height: 48)
            for dy in [0.1, 0.35, 0.5, 0.8] {
                c.setFillColor(gray: 1, alpha: 1)
                c.fill(area)
                let crop = CGRect(x: 8.2, y: 10 + dy, width: 30.3, height: 22.3)
                dimOutside(crop, in: area, using: c)
                c.flush()
                let pixels = c.data!.assumingMemoryBound(to: UInt8.self)
                let dark = pixels[0]
                precondition(dark > 0 && dark < 200)
                for y in 0..<c.height {
                    for x in 0..<c.width {
                        let value = pixels[y * c.bytesPerRow + x * 4]
                        precondition(value == dark || value == 255, "Uneven crop shade")
                        if x < 6 * scale || x > 41 * scale { precondition(value == dark) }
                        if x == 20 * scale && y == 24 * scale { precondition(value == 255) }
                    }
                }
            }
        }
    }

    // The fast crop backdrop must survive a Retina scale change and rotation
    // without moving the preview by even a single pixel.
    static func checkBackdrop(_ image: CGImage) {
        let layer = CropBackdrop()
        for scale in [1, 2] {
            let context = CGContext(
                data: nil, width: 580 * scale, height: 440 * scale, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
            context.translateBy(x: 0, y: CGFloat(440 * scale))
            context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            let area = CGRect(x: 0, y: 64, width: 520, height: 270)
            for angle in [0.0, 0.061, Double.pi / 2] {
                func frame(cache: Bool) -> Data {
                    context.setFillColor(gray: 0.1, alpha: 1)
                    context.fill(CGRect(x: 0, y: 0, width: 580, height: 440))
                    context.saveGState()
                    context.clip(to: area)
                    layer.draw(
                        image, into: context, area: area, center: area.center,
                        size: CGSize(width: 391.5, height: 261), angle: angle, cache: cache)
                    context.restoreGState()
                    return Data(bytes: context.data!, count: context.bytesPerRow * context.height)
                }
                let reference = frame(cache: false)
                for _ in 0..<3 {
                    precondition(frame(cache: true) == reference, "Cached crop shifted or recolored pixels")
                }
            }
        }
    }

    @MainActor static func checkReplacedPreview(in root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let first = root.appendingPathComponent("01.jpg")
        let neighbor = root.appendingPathComponent("02.jpg")
        let replacement = root.appendingPathComponent("replacement.tmp")
        func write(_ url: URL, gray: CGFloat) {
            let context = CGContext(
                data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.setFillColor(gray: gray, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
            let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            precondition(CGImageDestinationFinalize(destination))
        }
        write(first, gray: 0.1)
        write(neighbor, gray: 0.4)
        write(replacement, gray: 0.8)

        let editor = Editor(frame: CGRect(x: 0, y: 0, width: 1230, height: 800))
        editor.open(root)
        wait("Open cache regression fixture") { editor.preview != nil }
        let draft = editor.draft!
        let key = draft.record.sourceDigest as NSString
        draft.revision.exposure = 0.5
        try Data(contentsOf: replacement).write(to: first, options: .atomic)
        editor.previews.removeObject(forKey: key)

        editor.select(1)
        wait("Open the neighbor of the replaced JPEG") { editor.preview != nil }
        editor.select(0)
        wait("Finish loading the replaced JPEG") { editor.problem != nil || editor.preview != nil }
        precondition(editor.preview == nil && editor.problem == ArchiveError.changed(first).localizedDescription)
        precondition(editor.previews.object(forKey: key) == nil, "Replacement pixels poisoned the preview cache")
        precondition(editor.draft === draft && draft.dirty, "Source verification discarded the visited draft")
    }

    @MainActor static func checkMixedFormats(in folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = realpath(folder.path, nil)!
        defer { free(path) }
        let root = URL(fileURLWithPath: String(cString: path))
        let png = root.appendingPathComponent("01.PNG")
        let webp = root.appendingPathComponent("02.WebP")
        let companion = webp.appendingPathExtension("koma.tif")
        let independent = root.appendingPathComponent("03.koma.tif")
        // A synthetic lossless 128 × 96 WebP with green and red halves.
        let original = Data(base64Encoded: "UklGRioAAABXRUJQVlA4TB0AAAAvf8AXAA9QwPmP+Q8DmbRNpc95TOyI6H9UVQP4ewA=")!
        try original.write(to: webp)
        let image = try Imaging.load(webp, maxPixel: 128)
        for (url, type) in [(png, "public.png"), (independent, "public.tiff")] {
            let writer = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
            CGImageDestinationAddImage(writer, image, nil)
            precondition(CGImageDestinationFinalize(writer))
        }
        let pngOriginal = try Data(contentsOf: png)
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 940, height: 640))
        editor.open(png)
        wait("Open mixed shoot") { editor.preview != nil }
        precondition(editor.files == [png, webp, independent])
        for url in [png, webp] {
            let doc = try editor.drafts[url] ?? Draft(url)
            let prior = doc.revision
            doc.revision = prior.changed(22)
            doc.checkpoint(from: prior, align: true)
            editor.drafts[url] = doc
        }
        let jobs = try editor.pendingSaves()
        precondition(jobs.map { $0.doc.record.outputURL } == [png, companion])
        precondition(jobs.map { $0.doc.pendingStatus } == ["PNG", "TIFF copy"])
        var finished = false
        editor.commitSaves(jobs) { count, _, error in
            precondition(count == 2 && error == nil, "Mixed save failed \(String(describing: error))")
            finished = true
        }
        wait("Finish mixed save") { finished }
        let untouched = try Data(contentsOf: webp)
        precondition(untouched == original)
        editor.open(png)
        wait("Reopen mixed shoot") { editor.preview != nil }
        precondition(editor.files == [png, webp, independent])
        _ = editor.thumbnail(webp)
        wait("Saved companion thumbnail") { editor.pending.isEmpty }
        let thumb = editor.thumbnail(webp)!
        precondition(thumb.width == thumb.height, "Filmstrip must show the saved TIFF crop")
        editor.open(companion)
        wait("Open TIFF companion") { editor.preview != nil }
        precondition(editor.current == webp && editor.draft?.record.thumbnailURL == companion)
        precondition(editor.draft?.record.edit?.crop.width == 96)
        _ = try Archive.restore(Archive.open(png))
        _ = try Archive.restore(Archive.open(webp))
        let restored = try Data(contentsOf: png)
        let preserved = try Data(contentsOf: webp)
        precondition(restored == pngOriginal && preserved == original && !fm.fileExists(atPath: companion.path))
        print("Mixed format UI tests passed — save, thumbnail, direct companion open and restore")
    }

    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named: .darkAqua)
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        PaletteTests.run()
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
            "IrisTests-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Daylight")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        try checkMixedFormats(in: tmp.appendingPathComponent("MixedFormats"))
        try checkReplacedPreview(in: tmp.appendingPathComponent("ReplacedPreview"))
        try ReviewTests.run(in: tmp.appendingPathComponent("Review"))
        try FilmTests.run(in: tmp.appendingPathComponent("Film"))
        let source = root.appendingPathComponent("DSCF0001.JPG")
        let example = ProcessInfo.processInfo.environment["IRIS_TEST_WALLPAPERS"] != nil
        if example {
            let sample = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(
                ".local/fixtures/Daylight")
            for (i, item) in try fm.contentsOfDirectory(at: sample, includingPropertiesForKeys: nil).sorted(by: {
                $0.path < $1.path
            }).enumerated() {
                if item.pathExtension == "jpg" {
                    try fm.copyItem(
                        at: item, to: root.appendingPathComponent(String(format: "DSCF%04d.JPG", i + 1)))
                }
            }
        } else {
            try fixture(source)
            try fm.copyItem(at: source, to: root.appendingPathComponent("DSCF0002.JPG"))
        }
        let data = try Data(contentsOf: source)
        print("Fixture bytes", data.count)
        let editor = Editor(frame: CGRect(x: 0, y: 0, width: 1230, height: 800))
        let window = editor.makeWindow()
        window.makeKeyAndOrderFront(nil)
        var stamp = ProcessInfo.processInfo.systemUptime
        func elapsed(_ name: String) {
            let now = ProcessInfo.processInfo.systemUptime
            print(name, Int((now - stamp) * 1000), "ms")
            stamp = now
        }
        editor.open(root)
        func ready() { wait(editor.problem ?? "Open failed") { editor.preview != nil && !editor.painting } }
        ready()
        elapsed("Open first photo in Crop")
        CompareTests.run(editor)
        checkCropShade()
        checkBackdrop(editor.preview!)
        precondition(editor.histogram.isEmpty)
        editor.action(11)
        ready()
        precondition(editor.histogram.count == 384 && editor.chartEdit == editor.draft?.revision.edit)
        editor.action(10)
        editor.layoutItems()
        precondition(editor.current?.lastPathComponent == source.lastPathComponent)
        func center(_ id: Int32) -> CGPoint {
            editor.layoutItems()
            return editor.items.first { $0.id == id }!.rect.center
        }
        func mouse(_ kind: NSEvent.EventType, _ p: CGPoint) {
            let local = editor.convert(p, to: nil)
            let event = NSEvent.mouseEvent(
                with: kind, location: local, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            window.sendEvent(event)
        }
        func click(_ id: Int32) {
            mouse(.leftMouseDown, center(id))
            mouse(.leftMouseUp, center(id))
        }
        func drag(_ from: CGPoint, _ to: CGPoint) {
            mouse(.leftMouseDown, from)
            mouse(.leftMouseDragged, to)
            mouse(.leftMouseUp, to)
        }
        func key(_ code: UInt16, _ text: String) {
            let e = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
            window.sendEvent(e)
        }
        func snap(_ name: String) throws {
            if !example { return }
            wait("thumbnails") { editor.pending.isEmpty }
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(editor.bounds.width), pixelsHigh: Int(editor.bounds.height),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)!
            editor.cacheDisplay(in: editor.bounds, to: rep)
            let path = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(
                ".local/build/\(name).png")
            try rep.representation(using: .png, properties: [:])!.write(to: path)
        }
        // The system resolves tooltip owners on a later run-loop iteration.
        let tag = autoreleasepool {
            editor.layoutItems()
            return editor.toolTips.first { $0.value == "DSCF0001.JPG" }!.key
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        precondition(editor.view(editor, stringForToolTip: tag, point: .zero, userData: nil) == "DSCF0001.JPG")
        let doc = editor.draft!
        // Exercise the real window's hit testing. Grid must neither cover
        // the toolbar nor take the selection along when dismissed.
        let generation = doc.generation
        click(11)
        click(15)
        click(15)
        precondition(editor.workspace == .compare && editor.lastPanel == .adjust)
        key(9, "v")
        precondition(editor.workspace == .adjust)
        key(5, "g")
        precondition(editor.workspace == .grid && window.firstResponder === editor.reviewGrid)
        precondition(editor.reviewGrid?.clipsToBounds == true)
        key(124, "\u{f703}")
        precondition(editor.reviewGrid?.selectedIndex == 1)
        key(53, "\u{1b}")
        precondition(editor.workspace == .adjust && editor.index == 0)
        click(18)
        precondition(editor.workspace == .grid)
        click(10)
        precondition(editor.workspace == .crop && window.firstResponder === editor)
        precondition(editor.draft === doc && doc.generation == generation)
        ready()
        let point = center(80)
        let end = CGPoint(x: point.x + 120, y: point.y + 80)
        mouse(.leftMouseDown, CGPoint(x: point.x - 120, y: point.y - 80))
        mouse(.leftMouseDragged, point)
        precondition(doc.dirty && editor.canUse(6) && editor.canUse(13))
        let firstWidth = doc.revision.w
        mouse(.leftMouseDragged, end)
        precondition(doc.revision.w > firstWidth && editor.canUse(6))
        mouse(.leftMouseUp, end)
        precondition(doc.dirty && doc.revision.w < doc.revision.iw / 2, "draw from inside the frame")
        click(2)
        precondition(!doc.dirty)
        click(32)
        precondition(doc.revision.angle == -90 && doc.revision.w == doc.revision.ih)
        click(33)
        precondition(!doc.dirty, "quarter turn and reverse")
        click(22)
        precondition(doc.dirty && doc.revision.w == doc.revision.h, "square ratio")
        let square = doc.revision
        click(2)
        precondition(!doc.dirty, "undo button must receive clicks through titlebar")
        click(3)
        precondition(doc.revision.matches(square), "redo")
        let midpoint = center(80)
        drag(midpoint, CGPoint(x: midpoint.x + 30, y: midpoint.y))
        precondition(doc.revision.x > square.x, "move")
        let dial = center(30)
        drag(dial, CGPoint(x: dial.x - 36, y: dial.y))
        precondition(doc.revision.angle > 0, "angle drag")
        try snap("Crop")
        key(4, "h")
        drag(midpoint, CGPoint(x: midpoint.x + 110, y: midpoint.y + 24))
        precondition(doc.revision.angle < 0 && !editor.horizon, "draw horizon")
        click(11)
        let exposure = center(50)
        drag(exposure, CGPoint(x: exposure.x + 19, y: exposure.y))
        ready()
        precondition(doc.revision.exposure > 0, "adjust")
        try snap("Adjust")
        key(124, "")
        ready()
        precondition(editor.index == 1 && editor.draft?.dirty == false, "browse")
        key(123, "")
        ready()
        precondition(editor.draft === doc && doc.dirty, "restore draft")
        let unmodified = try Data(contentsOf: source)
        precondition(unmodified == data && !fm.fileExists(atPath: root.appendingPathComponent(".originals").path))
        click(10)
        click(13)
        click(11)
        click(13)
        click(10)
        click(22)
        stamp = ProcessInfo.processInfo.systemUptime
        click(6)
        wait("save") { !editor.saving }
        elapsed("Lossless square crop and archive")
        precondition(!doc.dirty && doc.record.edit != nil, "save button")
        let original = try Data(contentsOf: doc.record.source)
        precondition(original == data, "preserve original")
        if fm.isExecutableFile(atPath: "/opt/homebrew/bin/jpegtran") {
            precondition(doc.record.lossless, "lossless crop")
        }
        editor.open(source)
        ready()
        precondition(editor.draft?.revision.edit == doc.revision.edit, "reload saved crop")
        editor.change(30, 3.6)
        editor.change(50, 0.2)
        stamp = ProcessInfo.processInfo.systemUptime
        key(36, "\r")
        wait("save & advance") { !editor.saving && editor.index == 1 }
        elapsed("Straighten, adjust exposure and save")
        ready()
        let result = try Archive.open(doc.record.url)
        precondition(result.edit?.angle == 3.6 && !result.lossless)
        let restored = try Archive.restore(result)
        let restoredData = try Data(contentsOf: source)
        precondition(restored.edit == nil && restoredData == data)
        window.orderOut(nil)
        print("Editor tests passed — gestures, titlebar, draft navigation, two saves, reopen, restoration")
    }
}
