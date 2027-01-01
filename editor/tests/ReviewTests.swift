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
        try CompareTests.checkVersionsAndTrash(fixtureURLs[0], in: folder.appendingPathComponent("Cases"))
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
        let selected = editor.drafts[files[1]]!
        editor.select(1)
        EditorTests.wait("Offscreen edit survives prefetch") { editor.preview != nil }
        precondition(editor.draft === selected && editor.draft?.review == note)
        let window = editor.makeWindow()
        defer { window.orderOut(nil) }
        editor.setGrid(true)
        func send(_ code: UInt16, _ character: String) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil,
                                         characters: character, charactersIgnoringModifiers: character,
                                         isARepeat: false, keyCode: code)!
            editor.reviewGrid!.keyDown(with: event)
        }
        editor.setShortcuts(false, remember: false)
        let grid = editor.reviewGrid!
        precondition(grid.superview === editor && window.attachedSheet == nil)
        precondition(grid.frame.minY == iris_header_height() && grid.frame.maxY == editor.bounds.maxY)
        let buttons = grid.subviews.compactMap { $0 as? NSButton }
        let help = buttons.first { $0.action == #selector(Editor.shortcuts) }!
        let filters = buttons.filter { $0 !== help }
        editor.setShortcuts(true, remember: false)
        grid.layoutSubtreeIfNeeded()
        precondition(help.isHidden && grid.frame.maxY + iris_shortcut_height() == editor.bounds.maxY)
        editor.setShortcuts(false, remember: false)
        grid.layoutSubtreeIfNeeded()
        precondition(!help.isHidden && grid.frame.maxY == editor.bounds.maxY)
        let picks = filters.first { $0.title.hasPrefix("Picks") }!
        let all = filters.first { $0.title.hasPrefix("All") }!
        precondition(filters.count == 2 && all.state == .on && picks.isEnabled)
        picks.performClick(nil)
        precondition(!grid.loadingPicks && grid.picksOnly && all.state == .off && picks.state == .on)
        precondition(grid.selectedIndex == 1)
        grid.move(1)
        precondition(grid.selectedIndex == 2)
        let narrow = grid.tiles.columns
        grid.setFrameSize(CGSize(width: 1440, height: 760))
        grid.layoutSubtreeIfNeeded()
        precondition(grid.tiles.columns > narrow && grid.selectedIndex == 2)

        // An agent can change the draft list while this view is visible.
        // Clearing the last star should never strand the user in an empty view.
        for url in files {
            let frame = editor.drafts[url]!
            frame.checkpoint(from: frame.revision, align: false, review: nil)
            grid.refresh()
        }
        precondition(!grid.picksOnly && !grid.setPicksOnly(true))
        precondition(!picks.isEnabled && all.state == .on && grid.selectedIndex != nil)
        selected.travel(forward: false)
        grid.refresh()
        precondition(grid.setPicksOnly(true) && grid.selectedIndex == 1)
        grid.reveal(2)
        precondition(!grid.picksOnly && grid.selectedIndex == 2 && editor.index == 1)
        for url in files where url != files[1] { editor.drafts[url]!.travel(forward: false) }
        grid.refresh()
        precondition(grid.setPicksOnly(true) && picks.isEnabled)
        send(123, "")
        precondition(grid.selectedIndex == 1)
        send(126, "")
        precondition(grid.selectedIndex == 1)
        send(36, "\r")
        precondition(editor.reviewGrid == nil && editor.comparing && editor.index == 1)
        editor.setGrid(true)
        send(124, "")
        precondition(editor.reviewGrid?.selectedIndex == 2 && editor.index == 1)
        send(53, "\u{1b}")
        precondition(editor.reviewGrid == nil && editor.comparing && editor.index == 1)
        editor.setCompare(false)
        let jobs = try editor.pendingSaves()
        precondition(jobs.count == 3)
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
        // An unvisited file may have an archived pick. Resolve it off the
        // drawing path and wait for the grid's public loading state.
        let fresh = Editor(frame: editor.frame)
        fresh.open(folder)
        EditorTests.wait("Reopen saved picks") { fresh.preview != nil }
        fresh.setGrid(true)
        let reopenedGrid = fresh.reviewGrid!
        EditorTests.wait("Archived picks scan") { !reopenedGrid.loadingPicks }
        precondition(reopenedGrid.setPicksOnly(true) && reopenedGrid.tiles.picks == [0, 1, 2])
        fresh.setGrid(false)

        doc.travel(forward: false)
        let restores = try editor.pendingSaves()
        precondition(doc.dirty && restores.isEmpty, "Save All must skip pending restores")
        print("Review tests passed — notes, draft thumbnails, grid, prefetch, save all, partial failure and retry")
    }
}
