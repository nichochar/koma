import AppKit
import CryptoKit
import ImageIO

// Compiled with the app's optimization flags. The window stays off screen.
// No user settings, user photos, live socket or external model are involved.
@main
@MainActor
struct Benchmarks {
    static let width = 7728
    static let height = 5152
    static let count = 12
    static let clock = ContinuousClock()
    static var rows = [String: [Double]]()
    static var reference = [String: [Double]]()

    struct Report: Codable {
        let workload: String
        let fixture: String
        let system: String
        let milliseconds: [String: [Double]]
    }

    static func timed(_ body: () throws -> Void) rethrows -> Double {
        let start = clock.now
        try body()
        let delta = (clock.now - start).components
        return Double(delta.seconds) * 1000 + Double(delta.attoseconds) / 1e15
    }

    static func percentile(_ input: [Double], _ q: Double) -> Double {
        let a = input.sorted()
        let k = q * Double(a.count - 1)
        let i = Int(k)
        return a[i] + (a[min(a.count - 1, i + 1)] - a[i]) * (k - Double(i))
    }

    static func record(_ name: String, _ samples: [Double]) {
        rows[name] = samples
        let median = percentile(samples, 0.5)
        let ratio = reference[name].map { String(format: " %7.2fx", percentile($0, 0.5) / median) } ?? ""
        print(
            name.padding(toLength: 30, withPad: " ", startingAt: 0)
                + String(format: " %3d %11.5f %11.5f", samples.count, median, percentile(samples, 0.95)) + ratio)
        fflush(stdout)
    }

    static func bench(_ name: String, _ n: Int, batch: Int = 1, _ body: (Int) throws -> Void) rethrows {
        try body(0)
        var times = [Double]()
        for i in 1...n {
            let elapsed = try autoreleasepool { try timed { try body(i) } }
            times.append(elapsed / Double(batch))
        }
        record(name, times)
    }

    static func wait(_ ready: () -> Bool) {
        let deadline = clock.now + .seconds(30)
        while !ready() {
            precondition(clock.now < deadline, "Editor timed out")
            CFRunLoopRunInMode(.defaultMode, 0.002, true)
        }
    }

    // Let any speculative work finish, just as it would while a person
    // looks at a frame. This pause is excluded only in the paced tests.
    static func settle(_ e: Editor) {
        wait { e.fetch.operationCount == 0 && e.strip.operationCount == 0 && !e.painting }
        var flushed = false
        DispatchQueue.main.async { flushed = true }
        wait { flushed }
    }

    static func ready(_ e: Editor) {
        wait { e.problem != nil || (e.preview != nil && !e.painting) }
        precondition(e.problem == nil && e.draft != nil && e.preview?.width == 2560, "Invalid frame")
    }

    static func generate(_ folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let bitmap = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let data = bitmap.data!.assumingMemoryBound(to: UInt8.self)
        var seed: UInt32 = 42
        for row in 0..<height {
            let line = data + row * bitmap.bytesPerRow
            for x in 0..<width {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let noise = Int(seed >> 26)
                line[4 * x] = UInt8(x * 190 / width + noise)
                line[4 * x + 1] = UInt8(row * 190 / height + noise)
                line[4 * x + 2] = UInt8(190 - x * 190 / width + noise)
                line[4 * x + 3] = 255
            }
        }
        return (1...count).map { n in
            autoreleasepool {
                bitmap.setFillColor(red: Double(n) / Double(count), green: 0.4, blue: 0.5, alpha: 1)
                bitmap.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
                let file = folder.appendingPathComponent(String(format: "DSCF%04d.JPG", n))
                let d = CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil)!
                CGImageDestinationAddImage(
                    d, bitmap.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
                precondition(CGImageDestinationFinalize(d))
                return file
            }
        }
    }

    static func primitives(_ file: URL) throws {
        let doc = try Draft(file)
        let base = doc.revision
        let image = try Imaging.load(file, maxPixel: 2560)
        var checksum = 0.0
        let batch = 20000
        let start = base.changed(30, 8.4)
        bench("blood.corner_drag", 25, batch: batch) { step in
            var total = 0.0
            for j in 0..<batch {
                var r = start
                iris_drag(&r, 5, 0, 0, Double((j + step) % 1900 - 950), Double(j % 600 - 300))
                total += r.w + r.h
            }
            checksum += total
        }
        let rgba = (0..<256 * 192 * 4).map { i in UInt8(truncatingIfNeeded: i % 4 == 3 ? 255 : i * 31 + i / 16) }
        var bins = [Double](repeating: 0, count: 384)
        bench("blood.histogram_49k", 25, batch: 50) { _ in
            for _ in 0..<50 { iris_histogram(rgba, rgba.count, &bins, bins.count) }
            checksum += bins[128]
        }
        bench("preview.histogram", 25) { _ in checksum += makeHistogram(image, recipe: base)[128] }
        try bench("archive.inspect", 9) { _ in
            let record = try Archive.open(file)
            precondition(record.sourceDigest == doc.record.sourceDigest)
        }
        try bench("preview.decode", 9) { _ in
            let frame = try Imaging.load(file, maxPixel: 2560)
            precondition(frame.width == 2560)
        }
        precondition(checksum.isFinite && checksum > 0 && bins.max() == 1)
    }

    static func browse(_ e: Editor, _ folder: URL) {
        e.open(folder)
        ready(e)
        settle(e)
        var opens = [Double]()
        for _ in 0..<7 {
            opens.append(
                timed {
                    e.open(folder)
                    ready(e)
                })
            settle(e)
        }
        record("browse.open_shoot", opens)
        let c = CGContext(
            data: nil, width: 2460, height: 1600, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        c.translateBy(x: 0, y: 1600)
        c.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        e.paint(e.bounds)
        settle(e)
        var paced = [Double]()
        var painted = [Double]()
        var visited = Set<String>()
        for i in 1..<count {
            painted.append(
                timed {
                    paced.append(
                        timed {
                            e.select(i)
                            ready(e)
                        })
                    e.paint(e.bounds)
                    c.flush()
                })
            precondition(e.index == i && visited.insert(e.draft!.record.sourceDigest).inserted)
            settle(e)
        }
        NSGraphicsContext.restoreGraphicsState()
        record("browse.next_paced", paced)
        record("browse.next_and_draw_2x", painted)
        bench("browse.revisit", 20) { i in
            e.select(count - 2 + i % 2)
            ready(e)
        }
        settle(e)
        var bursts = [Double]()
        for _ in 0..<3 {
            e.open(folder)
            ready(e)
            bursts.append(
                timed {
                    for i in 1..<count {
                        e.select(i)
                        ready(e)
                        precondition(e.current == e.files[i])
                    }
                })
            settle(e)
        }
        record("browse.11_immediate", bursts)
    }

    static func editing(_ e: Editor) {
        e.action(11)
        ready(e)
        bench("edit.exposure_to_histogram", 25) { i in
            e.change(50, Double(i + 1) * 0.04)
            ready(e)
            precondition(e.chartEdit == e.draft!.revision.edit && e.histogram.count == 384)
        }
        e.action(13)
        ready(e)
        e.action(10)
        e.layoutItems()
        // Offscreen 2× backing store. Include all full-frame drawing, exclude presentation/vsync.
        let c = CGContext(
            data: nil, width: Int(e.bounds.width) * 2, height: Int(e.bounds.height) * 2,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        c.translateBy(x: 0, y: e.bounds.height * 2)
        c.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        e.paint(e.bounds)
        settle(e)
        let doc = e.draft!
        let base = doc.revision
        let header = CGRect(x: 0, y: 0, width: e.bounds.width, height: 52)
        c.saveGState()
        c.clip(to: header)
        bench("edit.toolbar_2x", 40) { i in
            e.hover = i % 2 == 0 ? 4 : 5
            e.paint(header)
            c.flush()
        }
        e.hover = 0
        c.restoreGState()
        bench("edit.drag_and_draw_2x", 30) { i in
            var r = base
            iris_drag(&r, 5, 0, 0, Double(-250 - i * 8), Double(-150 - i * 3))
            doc.revision = r
            e.paint(e.bounds)
            c.flush()
        }
        doc.revision = base
        precondition(c.data != nil)
    }

    static func agent(_ e: Editor) {
        let commands = AgentCommands(e)
        func call(_ name: String, _ args: Fields = [:]) -> Fields {
            var reply: Fields?
            commands.handle(["tool": "iris_" + name, "arguments": args]) { reply = $0 }
            wait { reply != nil }
            precondition(reply!["error"] == nil, "Agent command failed")
            return reply!
        }
        let rev = call("state")["revision"] as! String
        bench("agent.propose_crop", 12) { i in
            let output = call(
                "edit", ["revision": rev, "preview_only": true, "crop": [Double(i) / 100, 0.05, 0.78, 0.9]])
            precondition((output["image"] as? String)?.isEmpty == false && output["revision"] as? String == rev)
        }
        var first = [Double]()
        var repeatSheet = [Double]()
        var current = commands
        for i in 0..<4 {
            if i > 0 { current = AgentCommands(e) }
            func sheet() -> String {
                var response: Fields?
                current.handle(["tool": "koma_contact_sheet", "arguments": ["start": 1, "limit": count]]) {
                    response = $0
                }
                wait { response != nil }
                precondition((response?["photos"] as? [Fields])?.count == count)
                return response!["image"] as! String
            }
            var a = ""
            var b = ""
            first.append(timed { a = sheet() })
            repeatSheet.append(timed { b = sheet() })
            precondition(a == b && a.count > 10000)
        }
        record("agent.first_sheet_12", first)
        record("agent.repeat_sheet_12", repeatSheet)
    }

    static func save(_ file: URL, _ root: URL) throws {
        let doc = try Draft(file)
        for adjusted in [false, true] {
            var square = doc.revision.changed(22)
            iris_snap(&square, Double(doc.grid?.width ?? 1), Double(doc.grid?.height ?? 1))
            let r = adjusted ? square.changed(30, 1.7).changed(50, 0.3) : square
            var times = [Double]()
            for n in 0...4 {
                let folder = root.appendingPathComponent("save-\(adjusted)-\(n)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                let dest = folder.appendingPathComponent("frame.jpg")
                try FileManager.default.copyItem(at: file, to: dest)
                let input = try Archive.open(dest)
                var output: PhotoRecord?
                let elapsed = try timed { output = try Archive.save(input, edit: r.edit, render: Imaging.render) }
                precondition(output?.edit == r.edit && output?.sourceDigest == input.sourceDigest)
                if !adjusted && FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/jpegtran") {
                    precondition(output?.lossless == true)
                }
                if n > 0 { times.append(elapsed) }
            }
            record(adjusted ? "save.straighten_exposure" : "save.square", times)
        }
    }

    static func main() throws {
        let args = CommandLine.arguments
        let target = URL(fileURLWithPath: args[1])
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical],
            reason: "Measure interactive editor latency")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)
        app.finishLaunching()
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(
            "IrisBench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("shoot")
        let files = try generate(folder)
        let data = try Data(contentsOf: files[0])
        let fixture = SHA256.hash(data: data).description
        let workload = "iris-40mp-v3"
        if !args[2].isEmpty {
            let report = try JSONDecoder().decode(
                Report.self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
            precondition(report.workload == workload && report.fixture == fixture, "Different benchmark workload")
            reference = report.milliseconds
        }
        print("12 distinct 7728×5152 JPEGs, first file \(data.count) bytes. Times in milliseconds.")
        print("Test                             n      median         p95    ratio")
        try primitives(files[0])
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 1230, height: 800))
        // Keep the view detached. Pumping the run loop on an attached view can
        // trigger extra AppKit draws in asynchronous cases only.
        bench("control.queue_roundtrip", 30) { _ in
            var done = false
            editor.adjustments.async { DispatchQueue.main.async { done = true } }
            wait { done }
        }
        browse(editor, folder)
        editing(editor)
        agent(editor)
        try save(files[0], root)
        let report = Report(
            workload: workload, fixture: fixture, system: ProcessInfo.processInfo.operatingSystemVersionString,
            milliseconds: rows)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: target, options: .atomic)
        print("Raw timings saved to \(target.path)")
    }
}
