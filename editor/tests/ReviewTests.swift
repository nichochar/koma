import AppKit
import ImageIO

@MainActor
enum ReviewTests {
    static func run(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 940, height: 640))
        let fixtureURLs = (1...3).map { folder.appendingPathComponent("frame-\($0).jpg") }
        for (i, url) in fixtureURLs.enumerated() {
            let context = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.setFillColor(gray: 0.1 * CGFloat(i + 1), alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
            let file = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
            CGImageDestinationAddImage(file, context.makeImage()!, nil)
            precondition(CGImageDestinationFinalize(file))
        }
        let originals = try fixtureURLs.map { try Data(contentsOf: $0) }
        editor.open(folder)
        EditorTests.wait("Review shoot") { editor.preview != nil }
        let files = editor.files
        precondition(files.map(\.lastPathComponent) == fixtureURLs.map(\.lastPathComponent), "\(files) vs \(fixtureURLs)")
        let note = ReviewNote(reason: "Hold the two figures inside a square.", pick: true)
        func square(_ doc: Draft) {
            let old = doc.revision
            doc.revision = old.changed(22)
            doc.checkpoint(from: old, align: true, review: note)
        }
        let doc = editor.draft!
        square(doc)
        precondition(doc.dirty && doc.review == note && editor.isPick(files[0]))
        editor.change(50, 0.1)
        precondition(doc.review == nil)
        doc.travel(forward: false)
        precondition(doc.review == note)
        doc.travel(forward: false)
        precondition(!doc.dirty && doc.review == nil)
        doc.travel(forward: true)
        precondition(doc.dirty && doc.review == note)
        let generation = doc.generation
        doc.checkpoint(from: doc.revision, align: false, review: nil)
        precondition(doc.review == nil && doc.generation != generation)
        doc.travel(forward: false)
        precondition(doc.review == note)
        for url in files.dropFirst() {
            let other = try Draft(url)
            square(other)
            editor.drafts[url] = other
        }
        let jobs = try editor.pendingSaves()
        precondition(jobs.count == 3)
        editor.select(1)
        EditorTests.wait("Offscreen edit survives prefetch") { editor.preview != nil }
        precondition(editor.draft === jobs[1].doc && editor.draft?.review == note)
        let grid = ReviewGrid(editor: editor, size: CGSize(width: 900, height: 520))
        let filters = grid.subviews.compactMap { $0 as? NSButton }
        let picks = filters.first { $0.title.hasPrefix("Picks") }!
        let all = filters.first { $0.title.hasPrefix("All") }!
        precondition(all.state == .on && picks.isEnabled)
        picks.performClick(nil)
        precondition(all.state == .off && picks.state == .on)
        precondition(grid.selectedIndex == 1)
        grid.tiles.move(1)
        precondition(grid.selectedIndex == 2)
        grid.stop()
        _ = editor.thumbnail(files[2])
        EditorTests.wait("Draft thumbnail") { editor.pending.isEmpty }
        let image = editor.thumbnail(files[2])!
        precondition(image.width == image.height, "Filmstrip must show the cropped draft")

        // A file changed externally after the user approved the shoot.
        try originals[0].write(to: files[1], options: .atomic)
        var completed = false
        editor.commitSaves(jobs) { done, _, error in
            precondition(done == 1 && error != nil)
            completed = true
        }
        EditorTests.wait("Stop a save on conflict") { completed }
        let changed = try Data(contentsOf: files[1])
        let untouched = try Data(contentsOf: files[2])
        precondition(changed == originals[0] && untouched == originals[2] && !editor.saving)
        precondition(!doc.dirty && jobs[1].doc.dirty && jobs[2].doc.dirty)
        let reopened = try Draft(files[0])
        precondition(reopened.review == note && reopened.record.edit == doc.revision.edit)
        let backup = try Data(contentsOf: reopened.record.source)
        precondition(backup == originals[0])

        // Reopening the failed file and reapplying a draft permits a clean retry.
        editor.drafts[files[1]] = try Draft(files[1])
        square(editor.drafts[files[1]]!)
        completed = false
        let retry = try editor.pendingSaves()
        precondition(retry.count == 2)
        editor.commitSaves(retry) { done, _, error in
            precondition(done == 2 && error == nil)
            completed = true
        }
        EditorTests.wait("Save all edits") { completed }
        precondition(!editor.saving && editor.batchProgress == nil && editor.index == 1)
        precondition(editor.drafts.values.allSatisfy { !$0.dirty && $0.record.review == note })
        doc.travel(forward: false)
        let restores = try editor.pendingSaves()
        precondition(doc.dirty && restores.isEmpty, "Save All must skip pending restores")
        print("Review tests passed — notes, draft thumbnails, grid, prefetch, save all, partial failure and retry")
    }
}
