import AppKit

extension Editor {
    func isPick(_ url: URL) -> Bool {
        if let doc = drafts[url] { return doc.review?.pick == true }
        return savedPicks.contains(url)
    }

    func acceptSave(_ record: PhotoRecord, for doc: Draft) {
        let url = record.url
        doc.accept(record)
        do { try doc.keepVersions() }
        catch { show(error) }
        if batchProgress == nil { reviewGrid?.refresh() }
        thumbs.removeObject(forKey: url as NSURL)
        failed.remove(url)
        if record.edit != nil { recordsWithEdits.insert(url) } else { recordsWithEdits.remove(url) }
        if record.review?.pick == true { savedPicks.insert(url) } else { savedPicks.remove(url) }
        needsDisplay = true
    }

    struct SaveItem {
        let doc: Draft
        let generation: UInt64
    }

    private func pendingSaves(_ counts: inout iris_SaveCounts) throws -> [SaveItem] {
        try files.compactMap { url in
            guard let doc = drafts[url] else { return nil }
            var recipe = doc.revision
            switch iris_save_candidate(&counts, &recipe, doc.dirty, doc.format.isCompanion) {
            case 1: return nil
            case 2: return SaveItem(doc: doc, generation: doc.generation)
            default: throw ArchiveError.unrecognized(url)
            }
        }
    }

    func pendingSaves() throws -> [SaveItem] {
        var counts = iris_SaveCounts()
        return try pendingSaves(&counts)
    }

    func saveAllDrafts() {
        guard !saving, drag == nil, window?.attachedSheet == nil else { return }
        var counts = iris_SaveCounts()
        let items: [SaveItem]
        do { items = try pendingSaves(&counts) } catch { show(error); return }
        let skipped = Int(counts.restores)
        guard !items.isEmpty else {
            flash(skipped == 0 ? "No unsaved edits" : "Confirm restores one photo at a time")
            return
        }
        let count = Int(counts.edits)
        let noun = count == 1 ? "edit" : "edits"
        let alert = NSAlert()
        alert.messageText = "Save \(count) \(noun) in \(folder?.lastPathComponent ?? "this folder")?"
        let companions = Int(counts.companions)
        let inPlace = count - companions
        var details = ["Includes all pending edits, even your own and unstarred photos."]
        if inPlace > 0 {
            let noun = inPlace == 1 ? "photo" : "photos"
            details.append("Replace \(inPlace) \(noun) in place. The originals stay in .originals.")
        }
        if companions > 0 {
            let noun = companions == 1 ? "TIFF" : "TIFFs"
            details.append("Write or update \(companions) \(noun) beside the untouched originals with the suffix .koma.tif.")
        }
        let groups = Dictionary(grouping: items) { $0.doc.pendingStatus }
        details.append(groups.keys.sorted().map { "\(groups[$0]!.count) × \($0)" }.joined(separator: "  ·  "))
        alert.informativeText = details.joined(separator: "\n\n")
        if skipped > 0 {
            alert.informativeText += "\n\n\(skipped) pending restores will be skipped. Confirm them individually."
        }
        alert.addButton(withTitle: "Save \(count) \(noun)")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        commitSaves(items) { [weak self] done, lossless, error in
            guard let self else { return }
            if let error {
                let message = NSAlert(error: error)
                message.informativeText = "Saved \(done) of \(count). Stopped at \(items[done].doc.record.url.lastPathComponent). The remaining drafts are still open.\n\n" + error.localizedDescription
                message.runModal()
            } else {
                var parts = ["Saved \(done)"]
                if lossless > 0 { parts.append("\(lossless) lossless crops") }
                if companions > 0 { parts.append("\(companions) TIFF copies") }
                self.flash((parts + ["Originals kept"]).joined(separator: "  ·  "))
            }
        }
    }

    // Blood owns the serial cursor. The main thread resolves a checked
    // document for each request, then acknowledges its result exactly once.
    func commitSaves(_ items: [SaveItem], completion: @escaping (Int, Int, Error?) -> Void) {
        var queue = iris_save_begin(UInt64(items.count), saving || drag != nil)
        guard queue.phase == 1 else {
            completion(0, 0, CocoaError(.userCancelled))
            return
        }
        saving = true
        func finish(_ error: Error?) {
            saving = false
            batchProgress = nil
            updateTone()
            completion(Int(queue.done), Int(queue.lossless), error)
        }
        func step() {
            if queue.phase == 3 { finish(nil); return }
            let index = queue.done
            guard index < items.count else { finish(CocoaError(.userCancelled)); return }
            let item = items[Int(index)]
            let doc = item.doc
            let record = doc.record
            var recipe = doc.revision
            guard iris_save_claim(&queue, index, drafts[record.url] === doc, item.generation,
                                  doc.generation, doc.dirty, &recipe) else {
                finish(ArchiveError.changed(record.url))
                return
            }
            let edit = recipe.edit
            let note = doc.review
            batchProgress = "Saving \(index + 1) of \(items.count)  ·  \(record.url.lastPathComponent)"
            needsDisplay = true
            let acknowledge: (Result<PhotoRecord, Error>) -> Void = { result in
                switch result {
                case .success(let updated):
                    guard iris_save_ack(&queue, index, true, updated.lossless) else {
                        finish(ArchiveError.changed(record.url))
                        return
                    }
                    self.acceptSave(updated, for: doc)
                    step()
                case .failure(let error):
                    _ = iris_save_ack(&queue, index, false, false)
                    finish(error)
                }
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result {
                    try autoreleasepool {
                        try Archive.save(record, edit: edit, review: note, render: Imaging.render)
                    }
                }
                DispatchQueue.main.async { acknowledge(result) }
            }
        }
        step()
    }
}
