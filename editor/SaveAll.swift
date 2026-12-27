import AppKit

extension Editor {
    func isPick(_ url: URL) -> Bool {
        if let doc = drafts[url] { return doc.review?.pick == true }
        return savedPicks.contains(url)
    }

    func acceptSave(_ record: PhotoRecord, for doc: Draft) {
        let url = record.url
        doc.accept(record)
        thumbs.removeObject(forKey: url as NSURL)
        failed.remove(url)
        if record.edit != nil { recordsWithEdits.insert(url) } else { recordsWithEdits.remove(url) }
        if record.review?.pick == true { savedPicks.insert(url) } else { savedPicks.remove(url) }
        needsDisplay = true
    }

    struct SaveItem {
        let doc: Draft
        let generation: UInt64
        let losslessEligible: Bool
    }

    // A reset is a restore operation. Batch review must never implicitly
    // approve one, even if another pending edit is in the same shoot.
    func pendingSaves() throws -> [SaveItem] {
        try files.compactMap { url in
            guard let doc = drafts[url], doc.dirty else { return nil }
            var r = doc.revision
            guard iris_valid(&r) else { throw ArchiveError.unrecognized(url) }
            guard r.edit != iris_Recipe(doc.info, nil).edit else { return nil }
            let plan = iris_save_plan(&r, Double(doc.grid?.width ?? 0), Double(doc.grid?.height ?? 0))
            return SaveItem(doc: doc, generation: doc.generation, losslessEligible: plan == 1)
        }
    }

    func saveAllDrafts() {
        guard !saving, drag == nil, window?.attachedSheet == nil else { return }
        let items: [SaveItem]
        do { items = try pendingSaves() } catch { show(error); return }
        let skipped = drafts.values.filter(\.dirty).count - items.count
        guard !items.isEmpty else {
            flash(skipped == 0 ? "No unsaved edits" : "Confirm restores one photo at a time")
            return
        }
        let eligible = items.filter(\.losslessEligible).count
        let count = items.count
        let noun = count == 1 ? "edit" : "edits"
        let alert = NSAlert()
        alert.messageText = "Save \(count) \(noun) in \(folder?.lastPathComponent ?? "this folder")?"
        alert.informativeText = """
            This includes all unsaved crops and adjustments, including your own. Koma will replace each JPEG under its current name and keep the camera original in .originals.

            \(eligible) eligible for lossless cropping  ·  \(count - eligible) at JPEG quality 98.
            """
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
                self.flash("Saved \(done)  ·  \(lossless) lossless  ·  Originals kept")
            }
        }
    }

    // Serial full-resolution renders keep memory bounded. Each JPEG commits
    // independently, so an interruption only leaves the remaining jobs dirty.
    func commitSaves(_ items: [SaveItem], completion: @escaping (Int, Int, Error?) -> Void) {
        guard !saving, drag == nil, !items.isEmpty else {
            completion(0, 0, CocoaError(.userCancelled))
            return
        }
        saving = true
        func finish(_ done: Int, _ lossless: Int, _ error: Error?) {
            saving = false
            batchProgress = nil
            updateTone()
            completion(done, lossless, error)
        }
        func step(_ i: Int, _ lossless: Int) {
            guard i < items.count else { finish(i, lossless, nil); return }
            let item = items[i]
            let doc = item.doc
            let record = doc.record
            guard drafts[record.url] === doc, doc.generation == item.generation,
                doc.dirty, doc.revision.edit != iris_Recipe(doc.info, nil).edit else {
                finish(i, lossless, ArchiveError.changed(record.url))
                return
            }
            let edit = doc.revision.edit
            let note = doc.review
            batchProgress = "Saving \(i + 1) of \(items.count)  ·  \(record.url.lastPathComponent)"
            needsDisplay = true
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result {
                    try autoreleasepool {
                        try Archive.save(record, edit: edit, review: note, render: Imaging.render)
                    }
                }
                DispatchQueue.main.async {
                    switch result {
                    case .success(let updated):
                        self.acceptSave(updated, for: doc)
                        step(i + 1, lossless + (updated.lossless ? 1 : 0))
                    case .failure(let error):
                        finish(i, lossless, error)
                    }
                }
            }
        }
        step(0, 0)
    }
}
