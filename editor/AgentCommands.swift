import AppKit

typealias Fields = [String: Any]

struct CommandError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// Check in the app as well as publishing a schema. A direct local client
// gets exactly the same capabilities as an MCP client.
private struct Params {
    var input: Fields

    mutating func text(_ key: String, _ choices: [String] = []) throws -> String? {
        guard let item = input.removeValue(forKey: key) else { return nil }
        guard let value = item as? String, !value.isEmpty, choices.isEmpty || choices.contains(value) else {
            throw CommandError("Invalid \(key).")
        }
        return value
    }

    mutating func bool(_ key: String) throws -> Bool? {
        guard let value = input.removeValue(forKey: key) else { return nil }
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
            throw CommandError("\(key) must be true or false.")
        }
        return n.boolValue
    }

    private func number(_ value: Any, _ key: String, _ range: ClosedRange<Double>) throws -> Double {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
            range.contains(n.doubleValue)
        else {
            throw CommandError("\(key) must be a number in \(range).")
        }
        return n.doubleValue
    }

    mutating func scalar(_ key: String, _ range: ClosedRange<Double>) throws -> Double? {
        guard let value = input.removeValue(forKey: key) else { return nil }
        return try number(value, key, range)
    }

    mutating func integer(_ key: String, _ range: ClosedRange<Int>) throws -> Int? {
        guard let value = try scalar(key, Double(range.lowerBound)...Double(range.upperBound)) else { return nil }
        guard let n = Int(exactly: value) else { throw CommandError("\(key) must be an integer.") }
        return n
    }

    mutating func coordinates(_ key: String, count: Int = 4) throws -> [Double]? {
        guard let item = input.removeValue(forKey: key) else { return nil }
        guard let values = item as? [Any], values.count == count else {
            throw CommandError("\(key) requires \(count) normalized values.")
        }
        return try values.map { try number($0, key, 0...1) }
    }

    mutating func object(_ key: String) throws -> Fields? {
        guard let value = input.removeValue(forKey: key) else { return nil }
        guard let fields = value as? Fields else { throw CommandError("\(key) must be an object.") }
        return fields
    }

    mutating func batchItems() throws -> [Fields] {
        guard let items = input.removeValue(forKey: "items") as? [Fields], (1...6).contains(items.count) else {
            throw CommandError("Supply 1 to 6 frame objects in items.")
        }
        return items
    }

    mutating func review() throws -> ReviewInput {
        var reason: String?
        if let value = input.removeValue(forKey: "reason") {
            guard let string = value as? String, string.count <= 240, string.utf8.count <= 960,
                !string.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else {
                throw CommandError("reason must be a single line of up to 240 characters.")
            }
            reason = string.trimmingCharacters(in: .whitespaces)
        }
        return ReviewInput(reason: reason, pick: try bool("pick"))
    }

    func finish() throws {
        if let field = input.keys.sorted().first { throw CommandError("Unexpected argument: \(field)") }
    }

    private static let tones = ["exposure", "contrast", "highlights", "shadows", "warmth", "saturation"]

    // Preserve missing, invalid and explicitly zero values across the ABI.
    // Blood resolves conflicting fields and rejects invalid numbers in edit order.
    private mutating func choice(_ key: String, _ names: [String]) -> Int32 {
        guard let field = input.removeValue(forKey: key) else { return 0 }
        guard let name = field as? String, !name.isEmpty else { return -1 }
        guard let index = names.firstIndex(of: name) else { return -2 }
        return Int32(index + 1)
    }

    private static func decodedNumber(_ value: Any) -> Double {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return .nan }
        return number.doubleValue
    }

    private mutating func decodeQuad(_ key: String) -> (Int32, Double, Double, Double, Double) {
        guard let field = input.removeValue(forKey: key) else { return (0, 0, 0, 0, 0) }
        guard let values = field as? [Any], values.count == 4 else { return (-1, 0, 0, 0, 0) }
        return (4, Self.decodedNumber(values[0]), Self.decodedNumber(values[1]),
                Self.decodedNumber(values[2]), Self.decodedNumber(values[3]))
    }

    private mutating func decodeScalar(_ key: String, bit: Int32, mask: inout Int32) -> Double {
        guard let field = input.removeValue(forKey: key) else { return 0 }
        mask |= 1 << bit
        return Self.decodedNumber(field)
    }

    mutating func proposed(for doc: Draft) throws -> iris_Recipe {
        var p = iris_Proposal()
        p.reset = choice("reset", ["crop", "adjustments", "all"])
        p.turn = choice("turn", ["left", "right"])
        p.aspect = choice("aspect", ["free", "original", "1:1", "3:2", "4:5", "16:9", "2:3", "5:4", "9:16", "swap"])
        (p.horizon, p.ax, p.ay, p.bx, p.by) = decodeQuad("horizon")
        (p.crop, p.left, p.top, p.width, p.height) = decodeQuad("crop")
        p.angle = decodeScalar("angle", bit: 6, mask: &p.mask)
        p.exposure = decodeScalar(Self.tones[0], bit: 0, mask: &p.mask)
        p.contrast = decodeScalar(Self.tones[1], bit: 1, mask: &p.mask)
        p.highlights = decodeScalar(Self.tones[2], bit: 2, mask: &p.mask)
        p.shadows = decodeScalar(Self.tones[3], bit: 3, mask: &p.mask)
        p.warmth = decodeScalar(Self.tones[4], bit: 4, mask: &p.mask)
        p.saturation = decodeScalar(Self.tones[5], bit: 5, mask: &p.mask)
        p.grid_x = Double(doc.grid?.width ?? 1)
        p.grid_y = Double(doc.grid?.height ?? 1)
        var recipe = doc.revision
        let status = iris_propose(&recipe, &p)
        switch status {
        case 0:
            try finish()
            return recipe
        case 1: throw CommandError("Invalid reset.")
        case 2: throw CommandError("Invalid turn.")
        case 3: throw CommandError("angle must be a number in -44.9...44.9.")
        case 4: throw CommandError("horizon requires 4 normalized values.")
        case 5: throw CommandError("horizon must be a number in 0.0...1.0.")
        case 6: throw CommandError("Trace a longer line on the edited preview. Apply other geometry changes separately.")
        case 7: throw CommandError("crop requires 4 normalized values.")
        case 8: throw CommandError("crop must be a number in 0.0...1.0.")
        case 9: throw CommandError("Crop must fit the current frame. Use normalized [left, top, width, height].")
        case 10: throw CommandError("Invalid aspect.")
        case 11: throw CommandError("Unknown aspect ratio.")
        case 12...17:
            let name = Self.tones[Int(status - 12)]
            let range = status == 12 ? "-2.0...2.0" : "-100.0...100.0"
            throw CommandError("\(name) must be a number in \(range).")
        default:
            try finish()
            throw CommandError("The resulting crop leaves the rotated image.")
        }
    }
}

// In-app suggestions are validated by the same typed proposal path as MCP.
func validatedEdit(_ fields: Fields, for doc: Draft) throws -> iris_Recipe {
    var input = Params(input: fields)
    return try input.proposed(for: doc)
}

private struct ReviewInput {
    let reason: String?
    let pick: Bool?
    var specified: Bool { reason != nil || pick != nil }

    func note(previous: ReviewNote?, recipeChanged: Bool) -> ReviewNote? {
        let previous = recipeChanged ? nil : previous
        let reason = reason ?? previous?.reason ?? ""
        let pick = pick ?? previous?.pick ?? false
        return reason.isEmpty && !pick ? nil : ReviewNote(reason: reason, pick: pick)
    }
}

private struct BatchDiskVersion {
    let visible: URL
    let visibleStamp: PreviewStamp
    let source: URL
    let sourceStamp: PreviewStamp

    var current: Bool {
        PreviewStamp(visible) == visibleStamp && (visible == source || PreviewStamp(source) == sourceStamp)
    }
}

private final class BatchFrame {
    let revision = UUID().uuidString
    let doc: Draft
    let generation: UInt64
    let recipe: iris_Recipe
    let disk: BatchDiskVersion
    let digest: String
    let wasLive: Bool

    init(
        doc: Draft, generation: UInt64, recipe: iris_Recipe, disk: BatchDiskVersion, digest: String,
        wasLive: Bool
    ) {
        self.doc = doc
        self.generation = generation
        self.recipe = recipe
        self.disk = disk
        self.digest = digest
        self.wasLive = wasLive
    }

    func matches(_ live: Draft?) -> Bool {
        (live.map { $0 === doc } ?? !wasLive) && doc.generation == generation && disk.current
    }
}

private struct BatchTarget {
    let index: Int
    let url: URL
    let revision: String?
    let edit: Fields?
    let review: ReviewInput
    let newVersion: Bool
}

private struct BatchInspection {
    let target: BatchTarget
    let cached: BatchFrame?
    let live: Draft?
    let record: PhotoRecord?
    let generation: UInt64
    let recipe: iris_Recipe?

    init(_ target: BatchTarget, cached: BatchFrame?, live: Draft?) {
        self.target = target
        self.cached = cached
        self.live = live
        record = live?.record
        generation = live?.generation ?? 0
        recipe = live?.revision
    }

    func read() throws -> BatchFrame {
        if let cached { return cached }
        let url = target.url
        guard let visibleStamp = PreviewStamp(url) else { throw ArchiveError.changed(url) }
        let doc = try live ?? Draft(url)
        let record = self.record ?? doc.record
        let source = record.source
        guard let sourceStamp = source == url ? visibleStamp : PreviewStamp(source) else {
            throw ArchiveError.changed(url)
        }
        let disk = BatchDiskVersion(visible: url, visibleStamp: visibleStamp, source: source, sourceStamp: sourceStamp)
        if live != nil || source != url {
            let verified = try Archive.open(url)
            guard verified.source == source, verified.sourceDigest == record.sourceDigest,
                verified.edit == record.edit, verified.lossless == record.lossless, verified.review == record.review
            else { throw ArchiveError.changed(url) }
        }
        guard disk.current else { throw ArchiveError.changed(url) }
        return BatchFrame(
            doc: doc, generation: generation, recipe: recipe ?? doc.revision, disk: disk,
            digest: record.sourceDigest, wasLive: live != nil)
    }
}

private struct BatchPlan {
    let target: BatchTarget
    let frame: BatchFrame
    let recipe: iris_Recipe
    let note: ReviewNote?
}

@MainActor
final class AgentCommands {
    let editor: Editor
    var enabled = true
    var draftsOnly = false
    private let render = DispatchQueue(label: "iris.agent.visuals", qos: .userInitiated)
    private let contactFrames = ContactFrames()
    private let batchFrames = NSCache<NSURL, BatchFrame>()
    private var batchGeneration: UInt64 = 0
    private let panels = ["crop", "adjust"]
    private let guides = ["thirds", "golden", "fine", "off"]
    typealias Reply = (Fields) -> Void

    init(_ editor: Editor) {
        self.editor = editor
        batchFrames.countLimit = 256
    }

    private var stamp: String {
        "\(editor.instanceID)-\(editor.token)-\(editor.draft?.generation ?? 0)-\(batchGeneration)"
    }

    private var busy: Bool {
        editor.saving || editor.drag != nil || NSApp.modalWindow != nil || editor.window?.attachedSheet != nil
    }

    private func settings(_ value: iris_Recipe, doc: Draft) -> Fields {
        var r = value
        let format = PhotoFormat.forURL(doc.record.url) ?? .jpeg
        let plan = format.savePlan(&r, Double(doc.grid?.width ?? 0), Double(doc.grid?.height ?? 0))
        let output: String
        if plan == 0 { output = "original" }
        else if format == .jpeg { output = plan == 1 ? "lossless_eligible" : "jpeg_98" }
        else if format.isCompanion { output = "tiff_companion" }
        else { output = doc.record.url.pathExtension.lowercased() }
        return [
            "crop_pixels": [r.x, r.y, r.w, r.h], "clockwise_degrees": r.angle, "straighten": r.number(30),
            "aspect_lock": iris_ratio(&r, r.lock), "exposure": r.exposure, "contrast": r.contrast,
            "highlights": r.highlights, "shadows": r.shadows, "warmth": r.warmth, "saturation": r.saturation,
            "output": output,
        ]
    }

    private func reviewFields(_ note: ReviewNote) -> Fields {
        ["reason": note.reason, "pick": note.pick]
    }

    private func formatFields(_ file: URL) -> Fields {
        guard let format = PhotoFormat.forURL(file) else { return [:] }
        let name = file.lastPathComponent
        return ["format": format.label, "save_mode": format.isCompanion ? "companion" : "in_place",
                "output_filename": format.isCompanion ? name + ".koma.tif" : name]
    }

    private func draftFields(_ doc: Draft) -> Fields {
        var fields: Fields = [
            "source_pixels": [doc.info.width, doc.info.height], "draft": settings(doc.revision, doc: doc),
            "unsaved": doc.dirty, "has_saved_edit": doc.record.edit != nil,
            "version_index": doc.activeVersion + 1, "version_count": doc.versionCount,
            "version_title": doc.versionTitle,
            "can_undo": !doc.undo.isEmpty, "can_redo": !doc.redo.isEmpty,
        ]
        fields.merge(formatFields(doc.record.url)) { _, value in value }
        if let note = doc.review { fields["review"] = reviewFields(note) }
        if let film = doc.film { fields["film"] = filmFields(film) }
        return fields
    }

    // What the camera recorded. differs lists only departures from the
    // closest published recipe, with both values.
    private func filmFields(_ film: FilmLook) -> Fields {
        var fields: Fields = [
            "look": film.title, "simulation": film.simulation,
            "settings": Dictionary(uniqueKeysWithValues: film.settings.map { ($0.name, $0.value) }),
        ]
        if let recipe = film.recipe {
            fields["recipe"] = recipe
            fields["differs"] = film.changes.map { ["setting": $0.name, "photo": $0.value, "recipe": $0.recipe ?? ""] }
        }
        return fields
    }

    @discardableResult
    private func checkpoint(_ doc: Draft, recipe: iris_Recipe, note: ReviewNote?, newVersion: Bool = false) -> Bool {
        let old = doc.revision
        let oldNote = doc.review
        let recipeChanged = !old.matches(recipe)
        guard recipeChanged || oldNote?.reason != note?.reason || oldNote?.pick != note?.pick else { return false }
        if newVersion {
            doc.fork(recipe, note: note, title: "Agent edit")
            return true
        }
        if recipeChanged { doc.revision = recipe }
        doc.checkpoint(from: old, align: false, review: note)
        return true
    }

    private func state() -> Fields {
        let e = editor
        var s: Fields = [
            "shoot": e.folder?.lastPathComponent ?? "", "count": e.files.count,
            "revision": stamp, "access": draftsOnly ? "drafts" : "edit_and_save",
            "unsaved_count": e.drafts.values.filter(\.dirty).count,
            "palette": Palette.current.rawValue,
            "panel": panels[Int(e.mode)], "guides": guides[Int(e.grid)], "focus": e.focus,
            "busy": busy, "ready": e.preview != nil, "showing_original": e.before,
            "view": e.workspace.name, "shortcuts": e.showsShortcuts, "compare": e.comparing, "compare_outline": e.compareOutline,
            "match_crop": e.matchCrop && e.canMatchCrop, "can_match_crop": e.canMatchCrop,
            "loading_picks": e.reviewGrid?.loadingPicks ?? false,
            "loading_looks": e.loadingLooks, "film_filter": e.reviewGrid?.film ?? "all",
            "has_crop_outline": e.hasCompareOutline, "picks_only": e.reviewGrid?.picksOnly ?? false,
        ]
        if let position = e.reviewGrid?.selectedIndex {
            s["grid_index"] = position + 1
            s["grid_filename"] = e.files[position].lastPathComponent
        }
        if let current = e.current {
            s["filename"] = current.lastPathComponent
            s["index"] = e.index + 1
        }
        if e.problem != nil { s["problem"] = "Could not load this photo. See the Koma window." }
        if let doc = e.draft {
            if let point = e.zoom {
                let r = doc.revision
                s["detail"] = [(point.x - r.x) / r.w, (point.y - r.y) / r.h]
            }
            s.merge(draftFields(doc)) { _, next in next }
        }
        return s
    }

    private func settled(_ done: @escaping Reply, ticket: Int, attempts: Int = 200, extra: Fields = [:]) {
        guard enabled else {
            done(["error": "Agent access paused."])
            return
        }
        guard ticket == editor.token else {
            done(["error": "Selection changed. Read koma_state."])
            return
        }
        if editor.preview == nil && editor.current != nil && editor.problem == nil && attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) {
                self.settled(done, ticket: ticket, attempts: attempts - 1, extra: extra)
            }
        } else {
            done(state().merging(extra) { _, new in new })
        }
    }

    private func rows(_ range: Range<Int>) -> [Fields] {
        range.map { i in
            let file = editor.files[i]
            let doc = editor.drafts[file]
            var row: Fields = ["index": i + 1, "filename": file.lastPathComponent, "unsaved": doc?.dirty == true]
            if let doc {
                row["version_count"] = doc.versionCount
                row["version_index"] = doc.activeVersion + 1
            }
            row.merge(formatFields(file)) { _, value in value }
            if let note = doc?.review { row["review"] = reviewFields(note) }
            if let film = editor.look(file) { row["look"] = film.title }
            return row
        }
    }

    private func onRender<Value>(
        _ work: @escaping () throws -> Value, then complete: @escaping @MainActor (Result<Value, Error>) -> Void
    ) {
        render.async {
            let result = Result(catching: work)
            DispatchQueue.main.async { complete(result) }
        }
    }

    private func image(_ done: @escaping Reply, _ fields: Fields, work: @escaping () throws -> Data) {
        let revision = stamp
        onRender({ try work().base64EncodedString() }) { result in
            guard self.enabled, self.stamp == revision else {
                done([
                    "error": "Access, selection or edits changed during rendering. Check koma_state before retrying."
                ])
                return
            }
            var out = fields
            switch result {
            case .success(let base64): out["image"] = base64
            case .failure: out["error"] = "Could not generate a preview. Check koma_state before retrying."
            }
            done(out)
        }
    }

    private func contact(_ range: Range<Int>, _ reply: @escaping Reply) {
        let photos = range.map { i -> (Int, URL, Edit?, CGSize) in
            let url = editor.files[i]
            if let doc = editor.drafts[url], doc.dirty {
                return (
                    i + 1, doc.record.source, doc.revision.edit,
                    CGSize(width: doc.info.width, height: doc.info.height)
                )
            }
            return (i + 1, url, nil, .zero)
        }
        let cache = contactFrames
        image(reply, ["photos": rows(range), "count": editor.files.count, "revision": stamp]) {
            try cache.sheet(photos)
        }
    }

    private func batchRow(_ target: BatchTarget, _ frame: BatchFrame) -> Fields {
        var row = draftFields(frame.doc)
        row["index"] = target.index
        row["filename"] = target.url.lastPathComponent
        row["frame_revision"] = frame.revision
        return row
    }

    private func batchReply(_ rows: [Fields]) -> Fields {
        ["revision": stamp, "count": editor.files.count, "photos": rows]
    }

    private func checkedFrame(_ url: URL) -> BatchFrame? {
        guard let frame = batchFrames.object(forKey: url as NSURL), frame.matches(editor.drafts[url]) else {
            return nil
        }
        return frame
    }

    private func batch(_ p: inout Params, reply: @escaping Reply) throws {
        guard let mode = try p.text("mode", ["inspect", "preview_only", "apply"]) else {
            throw CommandError("Specify batch mode: inspect, preview_only or apply.")
        }
        let kind = try p.text("kind", mode == "preview_only" ? ["edited", "overlay"] : ["edited", "original", "overlay"])
        let limit = try p.integer("max_pixel", 256...1600)
        var seen = Set<Int>()
        let targets = try p.batchItems().map { args -> BatchTarget in
            var item = Params(input: args)
            guard let index = try item.integer("index", 1...editor.files.count) else {
                throw CommandError("Each item needs its one-based index.")
            }
            guard seen.insert(index).inserted else { throw CommandError("Index \(index) occurs more than once.") }
            let url = editor.files[index - 1]
            guard try item.text("filename") == url.lastPathComponent else {
                throw CommandError("Provide the exact filename for index \(index).")
            }
            let revision = mode == "inspect" ? nil : try item.text("frame_revision")
            let edit = mode == "inspect" ? nil : try item.object("edit")
            let newVersion = mode == "inspect" ? false : try item.bool("new_version") ?? false
            let review = mode == "inspect" ? ReviewInput(reason: nil, pick: nil) : try item.review()
            try item.finish()
            if mode != "inspect" && edit?.isEmpty != false && !review.specified {
                throw CommandError("Index \(index) needs an edit, reason or pick.")
            }
            return BatchTarget(index: index, url: url, revision: revision, edit: edit, review: review, newVersion: newVersion)
        }
        try p.finish()
        if mode == "apply" && (kind != nil || limit != nil) {
            throw CommandError("kind and max_pixel are for inspection and proposals.")
        }
        if mode == "inspect" {
            let inputs = targets.map {
                BatchInspection($0, cached: checkedFrame($0.url), live: editor.drafts[$0.url])
            }
            renderBatch(targets, kind: kind ?? "edited", limit: limit ?? 1024, reply: reply) { offset in
                let frame = try inputs[offset].read()
                return (frame, frame.recipe)
            }
            return
        }
        let plans = try targets.map { target -> BatchPlan in
            guard let frame = checkedFrame(target.url), target.revision == frame.revision else {
                throw CommandError("Stale or missing frame_revision for index \(target.index). Inspect it again.")
            }
            var edit = Params(input: target.edit ?? [:])
            let recipe = try edit.proposed(for: frame.doc)
            let note = target.review.note(previous: frame.doc.review, recipeChanged: frame.recipe.edit != recipe.edit)
            return BatchPlan(target: target, frame: frame, recipe: recipe, note: note)
        }
        if mode == "preview_only" {
            renderBatch(targets, kind: kind ?? "edited", limit: limit ?? 1024, plans: plans, reply: reply) { offset in
                let plan = plans[offset]
                return (plan.frame, plan.recipe)
            }
            return
        }
        let changes = plans.map(apply)
        let count = changes.filter { $0["changed"] as? Bool == true }.count
        if count > 0 {
            batchGeneration &+= 1
            editor.needsDisplay = true
            if plans.contains(where: { $0.target.newVersion }) {
                editor.flash("New versions  ·  [ ] to switch in Compare")
            } else {
                editor.flash(count == 1 ? "Agent draft  ·  ⌘Z to undo" : "Agent updated \(count) photo drafts")
            }
        }
        reply(batchReply(changes))
    }

    private func apply(_ plan: BatchPlan) -> Fields {
        let frame = plan.frame
        let doc = frame.doc
        let changed = checkpoint(doc, recipe: plan.recipe, note: plan.note, newVersion: plan.target.newVersion)
        let output: BatchFrame
        if changed {
            editor.drafts[plan.target.url] = doc
            if plan.target.url == editor.current {
                editor.lastChange = nil
                editor.updateTone()
            }
            output = BatchFrame(
                doc: doc, generation: doc.generation, recipe: doc.revision, disk: frame.disk, digest: frame.digest,
                wasLive: true)
            batchFrames.setObject(output, forKey: plan.target.url as NSURL)
        } else {
            output = frame
        }
        var row = batchRow(plan.target, output)
        row["changed"] = changed
        return row
    }

    private func renderBatch(
        _ targets: [BatchTarget], kind: String, limit: Int, plans: [BatchPlan]? = nil,
        reply: @escaping Reply, read: @escaping (Int) throws -> (BatchFrame, iris_Recipe)
    ) {
        let revision = stamp
        let cache = contactFrames
        let previews = editor.previews
        onRender({
            let (frames, data) = try cache.review(targets, kind: kind, limit: limit, previews: previews, read: read)
            return (frames, data.base64EncodedString())
        }) { result in
            guard self.enabled, !self.editor.closing, self.stamp == revision, !self.busy else {
                reply(["error": "Access, selection or edits changed during rendering. Check koma_state."])
                return
            }
            switch result {
            case .failure(let error): reply(["error": error.localizedDescription])
            case .success(let (frames, base64)):
                guard zip(targets, frames).allSatisfy({ $0.1.matches(self.editor.drafts[$0.0.url]) }) else {
                    reply(["error": "A frame changed during rendering. Inspect it again."])
                    return
                }
                let rows = zip(targets, frames).enumerated().map { offset, pair in
                    let (target, frame) = pair
                    self.batchFrames.setObject(frame, forKey: target.url as NSURL)
                    var row = self.batchRow(target, frame)
                    if let plan = plans?[offset] {
                        row["proposal"] = self.settings(plan.recipe, doc: frame.doc)
                        if let note = plan.note { row["proposal_review"] = self.reviewFields(note) }
                    }
                    return row
                }
                var fields = self.batchReply(rows)
                fields["preview"] = kind
                fields["image"] = base64
                reply(fields)
            }
        }
    }

    func handle(_ request: Fields, reply: @escaping Reply) {
        do { try execute(request, reply: reply) } catch { reply(["error": error.localizedDescription]) }
    }

    // Views never adopt the grid cursor on an agent's behalf. koma_select
    // is the only way to select another file with a checked revision.
    private func changeView(_ p: inout Params) throws {
        let e = editor
        let name = try p.text("view", Workspace.allCases.map(\.name))
        let panel = try p.text("panel", panels)
        let guidesName = try p.text("guides", guides)
        let palette = try p.text("palette", Palette.allCases.map(\.rawValue)).flatMap(Palette.init(rawValue:))
        let focus = try p.bool("focus")
        let compare = try p.bool("compare")
        let hints = try p.bool("shortcuts")
        let outline = try p.bool("compare_outline")
        let match = try p.bool("match_crop")
        let picks = try p.bool("picks_only")
        let film = try p.text("film")
        let point = try p.coordinates("detail", count: 2)
        try p.finish()
        if name != nil && (panel != nil || compare != nil) {
            throw CommandError("Use view alone or the legacy panel and compare options.")
        }
        let requested = name.flatMap { value in Workspace.allCases.first { $0.name == value } }
        let legacy: Workspace? = panel.map { $0 == "crop" ? .crop : .adjust }
        let target = requested ?? (compare == true ? .compare : legacy ?? (compare == false ? e.lastPanel : e.workspace))
        if target == .grid && focus == true { throw CommandError("Grid does not have a solo preview.") }
        if picks != nil && target != .grid { throw CommandError("Use picks_only with the grid view.") }
        if let film {
            guard target == .grid else { throw CommandError("Use film with the grid view.") }
            guard film == "all" || e.files.contains(where: { e.look($0)?.title == film }) else {
                throw CommandError("No photo has that look. Use a look from koma_list, or all.")
            }
        }
        if match == true && (target != .compare || !e.canMatchCrop) {
            throw CommandError("Match crop needs both a framing and a tonal edit in Compare.")
        }
        if point != nil && (target == .grid || target == .compare || e.draft == nil || e.preview == nil) {
            throw CommandError("Detail needs a loaded photo in Crop or Adjust.")
        }
        if let palette { Palette.select(palette, editor: e) }
        if name != nil || panel != nil || compare != nil || focus != nil || point != nil {
            e.cancelGesture()
        }
        if let legacy, compare == true { e.lastPanel = legacy }
        if target != e.workspace { e.navigate(target) }
        if let guidesName, let i = guides.firstIndex(of: guidesName) { e.grid = Int32(i) }
        if let hints { e.setShortcuts(hints, remember: false) }
        if let outline { e.compareOutline = outline }
        if let match { e.matchCrop = match }
        if let film { e.reviewGrid?.setFilm(film == "all" ? nil : film) }
        if let picks { e.reviewGrid?.setPicksOnly(picks) }
        if let focus { e.focus = focus }
        if let point, let r = e.draft?.revision {
            e.zoom = CGPoint(x: r.x + point[0] * r.w, y: r.y + point[1] * r.h)
        }
        e.needsDisplay = true
    }

    private func execute(_ request: Fields, reply: @escaping Reply) throws {
        let e = editor
        guard enabled, !e.closing else { throw CommandError("Agent access is paused.") }
        guard let name = request["tool"] as? String, let args = request["arguments"] as? Fields else {
            throw CommandError("Expected a tool name and arguments object.")
        }
        // A client can keep its old bridge running across an app update.
        let tool = name.hasPrefix("iris_") ? "koma_" + name.dropFirst(5) : name
        var p = Params(input: args)
        if tool == "koma_state" {
            try p.finish()
            settled(reply, ticket: e.token)
            return
        }
        guard !busy else {
            throw CommandError("Koma is busy with a gesture, dialog or save. Check state again shortly.")
        }
        if tool == "koma_open" {
            let choose = try p.bool("choose") ?? false
            try p.finish()
            e.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if choose {
                reply(["picker": "Choose a shoot in Koma, then call koma_state."])
                DispatchQueue.main.async { if self.enabled { e.choose() } }
            } else {
                settled(reply, ticket: e.token)
            }
            return
        }
        guard !e.files.isEmpty else { throw CommandError("Open a folder of photos in Koma first.") }
        if tool == "koma_list" || tool == "koma_contact_sheet" {
            let start = try p.integer("start", 1...e.files.count) ?? 1
            let sheet = tool == "koma_contact_sheet"
            let limit = try p.integer("limit", 1...(sheet ? 12 : 200)) ?? (sheet ? 12 : 100)
            try p.finish()
            let range = (start - 1)..<min(e.files.count, start - 1 + limit)
            if sheet {
                contact(range, reply)
            } else {
                reply(["photos": rows(range), "count": e.files.count, "revision": stamp,
                       "loading_looks": e.loadingLooks])
            }
            return
        }
        guard try p.text("revision") == stamp else {
            throw CommandError(
                "Stale or missing revision. The selection or edits may have changed. Inspect koma_state and the new preview before retrying."
            )
        }
        if tool == "koma_batch" {
            try batch(&p, reply: reply)
            return
        }
        if tool == "koma_select" {
            let number = try p.integer("index", 1...e.files.count)
            let file = try p.text("filename")
            let direction = try p.text("direction", ["previous", "next"])
            try p.finish()
            guard [number != nil, file != nil, direction != nil].filter({ $0 }).count == 1 else {
                throw CommandError("Provide exactly one of index, filename or direction.")
            }
            var i = number.map { $0 - 1 }
            if let file { i = e.files.firstIndex { $0.lastPathComponent == file } }
            if let direction { i = e.index + (direction == "next" ? 1 : -1) }
            guard let i, e.files.indices.contains(i) else {
                throw CommandError("Photo not found in the current folder.")
            }
            if i != e.index { e.select(i) } else { e.reviewGrid?.reveal(i) }
            settled(reply, ticket: e.token)
            return
        }
        if tool == "koma_view" {
            try changeView(&p)
            reply(state())
            return
        }
        guard let doc = e.draft, let pixels = e.preview else {
            throw CommandError("Selected photo is unavailable. Check koma_state.")
        }
        let sourceSize = CGSize(width: doc.info.width, height: doc.info.height)
        switch tool {
        case "koma_preview", "koma_edit":
            let limit = try p.integer("max_pixel", 256...1600) ?? 1024
            var next = doc.revision
            var kind = "edited"
            var proposal = false
            var proposedNote: ReviewNote?
            if tool == "koma_edit" {
                proposal = try p.bool("preview_only") ?? false
                let newVersion = try p.bool("new_version") ?? false
                let review = try p.review()
                guard !p.input.isEmpty || review.specified else {
                    throw CommandError("Supply a crop, rotation, adjustment, reset, reason or pick.")
                }
                next = try p.proposed(for: doc)
                let old = doc.revision
                proposedNote = review.note(previous: doc.review, recipeChanged: old.edit != next.edit)
                if !proposal, checkpoint(doc, recipe: next, note: proposedNote, newVersion: newVersion) {
                    e.lastChange = nil
                    if !old.matches(next) {
                        e.cancelGesture()
                    }
                    e.updateTone()
                    e.flash(newVersion ? "New version  ·  [ ] to switch in Compare" : "Agent draft  ·  ⌘Z to undo")
                }
            } else {
                kind = try p.text("kind", ["original", "edited", "overlay"]) ?? "edited"
                try p.finish()
            }
            var details = state()
            details["preview"] = kind
            if proposal {
                details["proposal"] = settings(next, doc: doc)
                if let note = proposedNote { details["proposal_review"] = reviewFields(note) }
            }
            let edit = next.edit
            image(reply, details) {
                try AgentImages.preview(pixels, sourceSize: sourceSize, edit: edit, kind: kind, maxPixel: limit)
            }
        case "koma_history":
            guard let direction = try p.text("direction", ["undo", "redo", "previous_version", "next_version"]) else {
                throw CommandError("Specify undo, redo, previous_version or next_version.")
            }
            try p.finish()
            if direction.hasSuffix("_version") {
                guard e.cycleVersion(direction == "next_version" ? 1 : -1) else {
                    throw CommandError("No other version for this photo.")
                }
                settled(reply, ticket: e.token)
                return
            }
            guard e.travelHistory(forward: direction == "redo") else {
                throw CommandError("No \(direction) step available.")
            }
            e.flash(direction == "undo" ? "Agent undid one step" : "Agent redid one step")
            reply(state())
        case "koma_save", "koma_restore":
            guard !draftsOnly else { throw CommandError("Agents are limited to drafts in the Koma Agents menu.") }
            guard let filename = try p.text("filename"), filename == e.current?.lastPathComponent else {
                throw CommandError("Provide the exact selected source filename.")
            }
            let restore = tool == "koma_restore"
            let advance = restore ? false : try p.bool("advance") ?? false
            try p.finish()
            if restore {
                guard !doc.dirty && doc.record.edit != nil else {
                    throw CommandError("Restore needs a saved edit and no unsaved draft.")
                }
            } else {
                guard doc.dirty else { throw CommandError("There are no unsaved changes.") }
                guard doc.revision.edit != iris_Recipe(doc.info, nil).edit else {
                    throw CommandError(
                        "This would restore the original. Undo the reset and use koma_restore explicitly.")
                }
            }
            e.save(advance: advance, restore: restore) { error in
                if let error {
                    reply(["error": error.localizedDescription])
                    return
                }
                var details: Fields = [restore ? "restored" : "saved": filename, "lossless": doc.record.lossless]
                if !restore { details["saved_as"] = doc.record.outputURL.lastPathComponent }
                self.settled(reply, ticket: e.token, extra: details)
            }
        default: throw CommandError("Unknown Koma command.")
        }
    }
}

// Confine the parallel work to independent thumbnails. The serial render
// queue snapshots the requests and joins them in filmstrip order.
private final class ContactFrames {
    private final class Frame {
        let version: PreviewStamp
        let edit: Edit?
        let image: CGImage

        init(_ version: PreviewStamp, _ edit: Edit?, _ image: CGImage) {
            self.version = version
            self.edit = edit
            self.image = image
        }
    }

    private final class Slot<Value> {
        var value: Result<Value, Error>?
    }
    private let workers = OperationQueue()
    private let cache = NSCache<NSURL, Frame>()
    private let reviewPixels = NSCache<NSString, CGImage>()

    init() {
        workers.maxConcurrentOperationCount = 4
        workers.qualityOfService = .userInitiated
        cache.totalCostLimit = 32 * 1024 * 1024
        cache.countLimit = 60
        reviewPixels.totalCostLimit = 48 * 1024 * 1024
    }

    func sheet(_ photos: [(Int, URL, Edit?, CGSize)]) throws -> Data {
        let tiles = try parallel(photos.indices) { [self] offset in
            let photo = photos[offset]
            return (photo.0, thumbnail(photo.1, edit: photo.2, size: photo.3))
        }
        return try AgentImages.contactSheet(tiles)
    }

    func review(
        _ targets: [BatchTarget], kind: String, limit: Int, previews: NSCache<NSString, CGImage>,
        read: @escaping (Int) throws -> (BatchFrame, iris_Recipe)
    ) throws -> ([BatchFrame], Data) {
        func input(_ offset: Int) throws -> (BatchFrame, iris_Recipe, CGImage, CGSize) {
            let (frame, recipe) = try read(offset)
            let resolution = targets.count == 1 ? 1600 : 768
            let key = "\(resolution)/\(frame.digest)" as NSString
            let source = frame.disk.source
            guard frame.disk.current else { throw ArchiveError.changed(frame.disk.visible) }
            let image: CGImage
            if let cached = reviewPixels.object(forKey: key)
                ?? (targets.count == 1 ? previews.object(forKey: frame.digest as NSString) : nil)
            {
                image = cached
            } else {
                image = try Imaging.load(source, maxPixel: resolution)
                guard frame.disk.current else { throw ArchiveError.changed(frame.disk.visible) }
                reviewPixels.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
            }
            return (frame, recipe, image, CGSize(width: frame.doc.info.width, height: frame.doc.info.height))
        }
        if targets.count == 1 {
            let (frame, recipe, image, size) = try input(0)
            return (
                [frame],
                try AgentImages.preview(image, sourceSize: size, edit: recipe.edit, kind: kind, maxPixel: limit)
            )
        }
        let tiles = try parallel(targets.indices) { offset in
            let (frame, recipe, image, size) = try input(offset)
            let preview = try AgentImages.previewFrame(
                image, sourceSize: size, edit: recipe.edit, kind: kind, maxPixel: min(limit, 480))
            return (frame, (targets[offset].index, preview as CGImage?))
        }
        return (tiles.map(\.0), try AgentImages.contactSheet(tiles.map(\.1)))
    }

    private func parallel<Value>(
        _ indices: Range<Int>, work: @escaping (Int) throws -> Value
    ) throws -> [Value] {
        let slots = indices.map { _ in Slot<Value>() }
        let jobs = zip(indices, slots).map { offset, slot in
            BlockOperation { slot.value = autoreleasepool { Result { try work(offset) } } }
        }
        workers.addOperations(jobs, waitUntilFinished: true)
        return try slots.map { try $0.value!.get() }
    }

    private func thumbnail(_ url: URL, edit: Edit?, size: CGSize) -> CGImage? {
        guard let stamp = PreviewStamp(url) else { return nil }
        if let frame = cache.object(forKey: url as NSURL), frame.version == stamp, frame.edit == edit {
            return frame.image
        }
        // A saved RAW edit lives beside its source. Resolve the verified
        // companion off the main thread, even before the first selection.
        let display: URL
        if edit == nil, PhotoFormat.forURL(url)?.isCompanion == true, Archive.mayHaveEdit(url) {
            guard let record = try? Archive.open(url) else { return nil }
            display = record.thumbnailURL
        } else { display = url }
        guard var thumb = try? Imaging.load(display, maxPixel: edit == nil ? 480 : 1024) else { return nil }
        if let edit {
            guard let result = try? AgentImages.previewFrame(
                thumb, sourceSize: size, edit: edit, kind: "edited", maxPixel: 480)
            else { return nil }
            thumb = result
        }
        guard PreviewStamp(url) == stamp else { return nil }
        cache.setObject(Frame(stamp, edit, thumb), forKey: url as NSURL, cost: thumb.bytesPerRow * thumb.height)
        return thumb
    }
}
