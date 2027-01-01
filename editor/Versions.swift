import AppKit
import CryptoKit

// The active slot lives in Draft so the renderer, history, thumbnails and
// Save All always see exactly the same recipe. Inactive slots hold no pixels.
struct PhotoVersion {
    let step: Draft.Step
    let title: String
    var undo = [Draft.Step]()
    var redo = [Draft.Step]()
}

extension Draft {
    var versionCount: Int { max(1, versions.count) }
    var versionTitle: String { versions.isEmpty ? "First edit" : versions[activeVersion].title }
    var currentVersion: PhotoVersion {
        PhotoVersion(step: Step(recipe: revision, review: review), title: versionTitle, undo: undo, redo: redo)
    }

    func fork(_ next: iris_Recipe, note: ReviewNote?, title: String) {
        versionsPending = true
        let old = currentVersion
        if versions.isEmpty { versions.append(old) }
        else { versions[activeVersion] = old }
        activeVersion = versions.count
        versions.append(PhotoVersion(step: Step(recipe: next, review: note), title: title))
        revision = next
        review = note
        undo.removeAll()
        redo.removeAll()
    }

    @discardableResult func chooseVersion(_ slot: Int) -> Bool {
        guard versions.indices.contains(slot), slot != activeVersion else { return false }
        versions[activeVersion] = currentVersion
        activeVersion = slot
        let branch = versions[slot]
        revision = branch.step.recipe
        review = branch.step.review
        undo = branch.undo
        redo = branch.redo
        return true
    }

    // Persist only on explicit save. Never create sibling images or write
    // rejected drafts into the synced archive. On open, disk wins.
    private struct Stored: Codable {
        let title: String
        let edit: Edit
        let review: ReviewNote?
        let lock: Int32
        let flip: Int32
    }
    private struct Book: Codable {
        let selected: Int
        let variants: [Stored]
    }
    private var bookURL: URL {
        let key = SHA256.hash(data: Data((record.url.path + "\0" + record.sourceDigest).utf8))
        let name = key.map { String(format: "%02x", $0) }.joined()
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Koma/Versions").appendingPathComponent(name + ".json")
    }

    func keepVersions(at destination: URL? = nil) throws {
        guard !versions.isEmpty else { return }
        versions[activeVersion] = currentVersion
        let book = Book(selected: activeVersion, variants: versions.map {
            Stored(title: $0.title, edit: $0.step.recipe.edit, review: $0.step.review,
                   lock: $0.step.recipe.lock, flip: $0.step.recipe.flip)
        })
        let dest = destination ?? bookURL
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(book).write(to: dest, options: .atomic)
        versionsPending = false
    }

    func loadVersions(at source: URL? = nil) {
        guard let data = try? Data(contentsOf: source ?? bookURL), data.count <= 2_000_000,
              let book = try? JSONDecoder().decode(Book.self, from: data),
              book.variants.indices.contains(book.selected),
              book.variants[book.selected].edit == revision.edit else { return }
        var options = [PhotoVersion]()
        for v in book.variants {
            var r = iris_Recipe(info, v.edit)
            guard (0...5).contains(v.lock), (0...1).contains(v.flip), iris_valid(&r) else { return }
            r.lock = v.lock
            r.flip = v.flip
            options.append(PhotoVersion(step: Step(recipe: r, review: v.review), title: v.title))
        }
        versions = options
        activeVersion = book.selected
        revision = versions[activeVersion].step.recipe
    }
}

extension Editor {
    func changedVersion() {
        lastChange = nil
        matchCrop = false
        cancelGesture()
        reviewGrid?.refresh()
        needsDisplay = true
    }

    @discardableResult func cycleVersion(_ delta: Int) -> Bool {
        guard let doc = draft, !saving, drag == nil, doc.versionCount > 1,
              doc.chooseVersion((doc.activeVersion + delta + doc.versionCount) % doc.versionCount) else { return false }
        cancelQuestion()
        changedVersion()
        return true
    }

    func showVersions() {
        guard let doc = draft, let rect = items.first(where: { $0.id == 38 })?.rect else { return }
        let menu = NSMenu()
        func add(_ title: String, _ tag: Int) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: #selector(versionCommand(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            return item
        }
        for i in 0..<doc.versionCount {
            let version = i == doc.activeVersion ? doc.currentVersion : doc.versions[i]
            let r = version.step.recipe
            let dimensions = "\(Int(r.w.rounded())) × \(Int(r.h.rounded()))"
            let item = add("V\(i+1)   \(version.title)   ·   \(dimensions)", i)
            item.state = i == doc.activeVersion ? .on : .off
            item.toolTip = version.step.review?.reason
        }
        menu.addItem(.separator())
        _ = add("Duplicate for manual edits", -1)
        _ = add("Ask AI for another version…", -2)
        if doc.versionsPending && !doc.dirty {
            _ = add("Keep alternate versions on this Mac", -3)
        }
        menu.popUp(positioning: nil, at: CGPoint(x: rect.minX, y: rect.maxY + 4), in: self)
    }

    @objc private func versionCommand(_ item: NSMenuItem) {
        guard let doc = draft, !saving, drag == nil else { return }
        if item.tag == -3 {
            guard !doc.dirty else { return }
            do {
                try doc.keepVersions()
                flash("Versions kept on this Mac")
            } catch { show(error) }
            return
        }
        if item.tag == -2 { askForVersion(); return }
        cancelQuestion()
        if item.tag == -1 { doc.fork(doc.revision, note: doc.review, title: "Manual edit") }
        else if !doc.chooseVersion(item.tag) { return }
        changedVersion()
    }
}
