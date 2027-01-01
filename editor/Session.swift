import AppKit
import UniformTypeIdentifiers

extension iris_Recipe {
    init(_ info: ImageInfo, _ edit: Edit?) {
        self.init()
        iw = Double(info.width)
        ih = Double(info.height)
        w = iw
        h = ih
        if let e = edit {
            x = e.crop.minX
            y = e.crop.minY
            w = e.crop.width
            h = e.crop.height
            angle = e.angle
            exposure = e.tone.exposure
            contrast = e.tone.contrast
            highlights = e.tone.highlights
            shadows = e.tone.shadows
            warmth = e.tone.warmth
            saturation = e.tone.saturation
        }
    }

    var edit: Edit {
        Edit(
            crop: CGRect(x: x, y: y, width: w, height: h), angle: angle,
            tone: Tone(
                exposure: exposure, contrast: contrast, highlights: highlights,
                shadows: shadows, warmth: warmth, saturation: saturation))
    }

    func matches(_ other: Self) -> Bool {
        edit == other.edit && lock == other.lock && flip == other.flip
    }

    func changed(_ id: Int32, _ a: Double = 0, _ b: Double = 0) -> Self {
        var next = self
        iris_change(&next, id, a, b)
        return next
    }

    func number(_ id: Int32) -> Double {
        var r = self
        return iris_value(&r, id)
    }
}

extension iris_Item {
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

// Notes follow the exact edit they explain, including through undo/redo.
// Decoded frames live in a separate, evictable cache.
final class Draft {
    struct Step {
        let recipe: iris_Recipe
        let review: ReviewNote?
    }
    private(set) var generation: UInt64 = 0
    var record: PhotoRecord { didSet { generation &+= 1 } }
    let info: ImageInfo
    let format: PhotoFormat
    let grid: CGSize?
    let film: FilmLook?
    var revision: iris_Recipe { didSet { generation &+= 1 } }
    var review: ReviewNote?
    var versions = [PhotoVersion]()
    var activeVersion = 0
    var versionsPending = false
    var lastAnswer: String?
    var undo = [Step]()
    var redo = [Step]()
    var dirty: Bool { revision.edit != iris_Recipe(info, record.edit).edit }

    var savePlan: Int32 {
        var current = revision
        return format.savePlan(&current, Double(grid?.width ?? 0), Double(grid?.height ?? 0))
    }

    var pendingStatus: String {
        switch savePlan {
        case 0: return "Restore original"
        case 1: return "Lossless eligible"
        default: return format.outputLabel
        }
    }

    init(_ url: URL) throws {
        guard let format = PhotoFormat.forURL(url) else { throw ArchiveError.unrecognized(url) }
        self.format = format
        let file = try Archive.open(url)
        let meta = try Imaging.info(file.source)
        record = file
        review = file.review
        info = meta
        grid = Imaging.losslessCropGrid(file.source)
        film = FilmLook(file.source)
        revision = iris_Recipe(meta, file.edit)
        guard iris_valid(&revision) else { throw ArchiveError.unrecognized(url) }
        loadVersions()
    }

    func checkpoint(from old: iris_Recipe, align: Bool) {
        // Manual edits invalidate the explanation. A click without a drag
        // or an aspect-lock change that leaves the pixels intact keeps it.
        if align { alignCrop(from: old) }
        let note = old.edit == revision.edit ? review : (dirty ? nil : record.review)
        checkpoint(from: old, align: false, review: note)
    }

    private func alignCrop(from old: iris_Recipe) {
        if revision.edit.crop != old.edit.crop {
            let mcu = revision.edit.tone == Tone() ? grid : nil
            iris_snap(&revision, Double(mcu?.width ?? 1), Double(mcu?.height ?? 1))
        }
    }

    func checkpoint(from old: iris_Recipe, align: Bool, review note: ReviewNote?) {
        if align { alignCrop(from: old) }
        if !revision.matches(old) || note != review {
            if !versions.isEmpty { versionsPending = true }
            if undo.count == 150 { undo.removeFirst() }
            undo.append(Step(recipe: old, review: review))
            redo.removeAll()
            if review != note { generation &+= 1 }
            review = note
        }
    }

    func travel(forward: Bool) {
        if !versions.isEmpty { versionsPending = true }
        if forward, let next = redo.popLast() {
            undo.append(Step(recipe: revision, review: review))
            revision = next.recipe
            review = next.review
        } else if !forward, let previous = undo.popLast() {
            redo.append(Step(recipe: revision, review: review))
            revision = previous.recipe
            review = previous.review
        }
    }

    func accept(_ updated: PhotoRecord) {
        record = updated
        review = updated.review
        if updated.edit == nil {
            revision = iris_Recipe(info, nil)
            undo.removeAll()
            redo.removeAll()
        }
    }
}

struct Gesture {
    var item: iris_Item
    var start: CGPoint
    var previous: iris_Recipe
    var transform: iris_Projection
    var handle: Int32
    var end: CGPoint
    var fine: Bool
}

enum Workspace: Int32, CaseIterable {
    case crop, adjust, compare, grid
    var name: String { String(describing: self) }
    var command: Int32 { [10, 11, 15, 18][Int(rawValue)] }
}

final class Editor: NSView, NSWindowDelegate {
    let instanceID = UUID().uuidString
    var folder: URL?
    var files = [URL]()
    var index = 0
    var first: Int32 = 0
    var drafts = [URL: Draft]()
    var recordsWithEdits = Set<URL>()
    var current: URL? { files.indices.contains(index) ? files[index] : nil }
    var draft: Draft? { current.flatMap { drafts[$0] } }
    // Grid sits over the last workspace. Exiting it with Esc preserves the
    // current photo. Choosing a tile explicitly commits the cursor selection.
    var reviewGrid: ReviewGrid?
    var lastPanel: Workspace = .crop
    var canvasView: Workspace = .crop
    var workspace: Workspace { reviewGrid == nil ? canvasView : .grid }
    var mode: Int32 { lastPanel.rawValue }
    var comparing: Bool { workspace == .compare }
    var matchCrop = false
    var grid: Int32 = 0
    var focus = false
    var compareOutline = true
    static let shortcutsKey = "showKeyboardShortcuts"
    var showsShortcuts = UserDefaults.standard.bool(forKey: Editor.shortcutsKey)
    var shortcutHeight: CGFloat { showsShortcuts && !files.isEmpty ? iris_shortcut_height() : 0 }
    var batchProgress: String? {
        didSet {
            if batchProgress == nil { reviewGrid?.refresh() }
            else { reviewGrid?.needsDisplay = true }
        }
    }
    var before = false
    var horizon = false
    var saving = false
    var drag: Gesture?
    var hover: Int32 = 0
    var pressedControl: Int32 = 0
    var problem: String?
    var notice: String? { didSet { reviewGrid?.refresh() } }
    var noticeTimer: Timer?
    var scrollAmount = 0.0
    var lastChange: (Int32, TimeInterval)?
    var items = [iris_Item]()
    var scene: iris_Screen?
    var preview: CGImage?
    var displayedTone: Tone?
    var chartEdit: Edit?
    var histogram = [Double]()
    let backdrop = CropBackdrop()
    var rendered: CGImage?
    var painting = false
    var token = 0
    var zoom: CGPoint?
    var tracking: NSTrackingArea?
    var toolTips: [NSView.ToolTipTag: String] = [:]
    let previews = NSCache<NSString, CGImage>()
    // Only immediate neighbors can be speculative. Keep their metadata
    // separate from visited drafts and share the same byte-limited pixel cache.
    private var prepared = [URL: (Draft, PreviewStamp)]()
    private var loading = [URL: BlockOperation]()
    let thumbs = NSCache<NSURL, CGImage>()
    var pending = Set<URL>()
    var failed = Set<URL>()
    var savedPicks = Set<URL>()
    private(set) var looks = [URL: FilmLook]()
    private var lookBatches = 0
    var loadingLooks: Bool { lookBatches > 0 }
    var asking: EditRequest?
    var askPopover: NSPopover?
    var filmCard: NSPopover?
    var filmCardClosed: TimeInterval = 0
    private var thumbEdits = [URL: Edit]()
    private var shootID = UUID()
    let fetch = OperationQueue()
    let strip = OperationQueue()
    let lookScan = OperationQueue()
    let adjustments = DispatchQueue(label: "iris.adjustments", qos: .userInteractive)

    override init(frame: NSRect) {
        super.init(frame: frame)
        previews.totalCostLimit = 110 * 1024 * 1024
        thumbs.countLimit = 240
        fetch.maxConcurrentOperationCount = 2
        fetch.qualityOfService = .userInitiated
        strip.maxConcurrentOperationCount = 3
        strip.qualityOfService = .utility
        lookScan.maxConcurrentOperationCount = 1
        lookScan.qualityOfService = .utility
        registerForDraggedTypes([.fileURL])
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) { paint(dirtyRect) }
    override func mouseDown(with e: NSEvent) { press(e) }
    override func mouseUp(with e: NSEvent) { release(e) }
    override func mouseDragged(with e: NSEvent) { updateDrag(e) }
    override func mouseMoved(with e: NSEvent) { track(e) }
    override func mouseExited(with e: NSEvent) {
        setHover(0)
    }
    override func scrollWheel(with e: NSEvent) { scroll(e) }
    override func keyDown(with e: NSEvent) { key(e) }
    override func keyUp(with e: NSEvent) {
        if e.keyCode == 49 {
            before = false
            needsDisplay = true
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [
                .inVisibleRect, .activeInKeyWindow,
                .mouseMoved, .mouseEnteredAndExited,
            ], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { saving ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL else {
            return false
        }
        open(url)
        return true
    }
    private(set) var closing = false
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closing = canLeave()
        if closing { cancelQuestion() }
        return closing
    }
    func windowDidResignKey(_ notification: Notification) { cancelGesture() }
    func windowDidResize(_ notification: Notification) {
        first = iris_first(bounds.width, first, Int32(index), Int32(files.count))
        needsDisplay = true
    }

    func flash(_ message: String) {
        notice = message
        needsDisplay = true
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 2.4, repeats: false) { [weak self] _ in
            self?.notice = nil
            self?.needsDisplay = true
        }
    }

    func confirm(_ title: String, _ message: String, _ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: action)
        alert.buttons.last?.hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func canLeave() -> Bool {
        if saving {
            flash("Finishing the save…")
            return false
        }
        if drag != nil { return false }
        let count = drafts.values.filter { $0.dirty || $0.versionsPending }.count
        return count == 0
            || confirm(
                "Discard unsaved edits?",
                "There are unsaved edits or versions on \(count) \(count == 1 ? "photo" : "photos"). Cancel to go back and save them.",
                "Discard edits")
    }

    func choose() {
        guard !saving else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = PhotoFormat.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.directoryURL =
            folder ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        panel.prompt = "Open"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ selection: URL) {
        guard !saving, window?.attachedSheet == nil else { return }
        let url = selection.standardizedFileURL.resolvingSymlinksInPath()
        let directory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        let root = directory ? url : url.deletingLastPathComponent()
        guard !root.pathComponents.contains(where: { $0.lowercased() == ".originals" }) else {
            flash("Open the visible photo to protect its original.")
            return
        }
        do {
            let candidates = try FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )
            .filter { file in
                guard PhotoFormat.forURL(file) != nil,
                    let v = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                else { return false }
                return v.isRegularFile == true && v.isSymbolicLink != true
            }

            // Opening a generated TIFF must reopen its source and recipe.
            // Leave unrelated TIFFs alone, even those with a .koma.tif suffix.
            let paths = Set(candidates.map(\.path))
            var selected = url
            let urls = candidates.filter { file in
                guard file.lastPathComponent.hasSuffix(".koma.tif") else { return true }
                let source = file.deletingPathExtension().deletingPathExtension()
                guard paths.contains(source.path), PhotoFormat.forURL(source)?.isCompanion == true,
                      Archive.mayHaveEdit(source) else { return true }
                if file.lastPathComponent == url.lastPathComponent { selected = source }
                return false
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            guard !urls.isEmpty else {
                flash("No supported photos in this folder.")
                return
            }
            guard directory || urls.contains(where: { $0.lastPathComponent == selected.lastPathComponent }) else {
                flash("Choose a supported photo or a folder of photos.")
                return
            }
            guard canLeave() else { return }
            setGrid(false)
            fetch.cancelAllOperations()
            loading.removeAll()
            prepared.removeAll()
            strip.cancelAllOperations()
            pending.removeAll()
            failed.removeAll()
            savedPicks.removeAll()
            lookScan.cancelAllOperations()
            looks.removeAll()
            lookBatches = 0
            thumbEdits.removeAll()
            shootID = UUID()
            drafts.removeAll()
            recordsWithEdits.removeAll()
            previews.removeAllObjects()
            thumbs.removeAllObjects()
            folder = root
            files = urls
            first = 0
            window?.title = "Koma — " + root.lastPathComponent
            select(urls.firstIndex(where: { $0.lastPathComponent == selected.lastPathComponent }) ?? 0)
            scanLooks()
        } catch { show(error) }
    }

    // Saved edits keep the camera's MakerNote, so the visible files are
    // enough. Each read touches the metadata at the front of the file.
    private func scanLooks() {
        let shoot = shootID
        for start in stride(from: 0, to: files.count, by: 64) {
            let batch = files[start..<min(files.count, start + 64)]
            lookBatches += 1
            lookScan.addOperation { [weak self] in
                let found = batch.compactMap { url in FilmLook(url).map { (url, $0) } }
                DispatchQueue.main.async {
                    guard let self, self.shootID == shoot else { return }
                    self.lookBatches -= 1
                    self.acceptLooks(found)
                }
            }
        }
    }

    func acceptLooks(_ found: [(URL, FilmLook)]) {
        guard !found.isEmpty else { return }
        for (url, look) in found { looks[url] = look }
        reviewGrid?.refreshLooks()
    }

    // An opened photo knows its look before the folder scan reaches it.
    // Lists, filters and labels all go through here so they agree.
    func look(_ url: URL) -> FilmLook? { drafts[url]?.film ?? looks[url] }

    func show(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.runModal()
    }

    func select(_ i: Int) {
        guard !saving, files.indices.contains(i) else { return }
        cancelGesture()
        filmCard?.close()
        cancelQuestion()
        index = i
        reviewGrid?.refresh()
        before = false
        zoom = nil
        lastChange = nil
        hover = 0
        token += 1
        let url = files[i]
        first = iris_first(bounds.width, first, Int32(i), Int32(files.count))
        problem = nil
        preview = nil
        backdrop.clear()
        rendered = nil
        displayedTone = nil
        histogram = []
        chartEdit = nil
        needsDisplay = true

        let nearby = files[max(0, i - 1)...min(files.count - 1, i + 1)]
        for (file, job) in loading where !nearby.contains(file) {
            job.cancel()
            loading.removeValue(forKey: file)
        }
        prepared = prepared.filter { nearby.contains($0.key) }
        if let (doc, stamp) = prepared.removeValue(forKey: url), drafts[url] == nil,
            Archive.canPromote(doc.record, since: stamp) {
            drafts[url] = doc
        }
        if let doc = drafts[url], let image = previews.object(forKey: doc.record.sourceDigest as NSString) {
            preview = image
            updateTone()
        } else {
            loadPreview(url)
        }
        // Give the very first frame the decoder to itself. Once the shoot
        // is open, overlap the selected photo with the next one.
        if !drafts.isEmpty { prefetchNeighbors() }
    }

    private func prefetchNeighbors() {
        let i = index
        for offset in [1, -1] where files.indices.contains(i + offset) {
            let neighbor = files[i + offset]
            if let doc = drafts[neighbor] ?? prepared[neighbor]?.0,
                previews.object(forKey: doc.record.sourceDigest as NSString) != nil
            {
                continue
            }
            loadPreview(neighbor)
        }
    }

    private func loadPreview(_ url: URL) {
        if let job = loading[url] {
            if current == url { job.queuePriority = .veryHigh }
            return
        }
        let job = BlockOperation()
        let requested = current == url
        job.queuePriority = requested ? .veryHigh : .normal
        loading[url] = job
        let existing = drafts[url]
        let existingRecord = existing?.record
        let cache = previews
        job.addExecutionBlock { [weak self, weak job] in
            guard let job, !job.isCancelled else { return }
            let result = Result { () throws -> (Draft, CGImage, PreviewStamp) in
                guard let stamp = PreviewStamp(url) else { throw ArchiveError.changed(url) }
                let doc = try existing ?? Draft(url)
                if job.isCancelled { throw CancellationError() }
                let record = existingRecord ?? doc.record
                let key = record.sourceDigest as NSString
                if let image = cache.object(forKey: key) {
                    return (doc, image, stamp)
                }

                // A visited draft can outlive the photo it was opened from. Verify
                // that the current source still matches its digest before decoding.
                let source = record.source
                guard let sourceStamp = source == url ? stamp : PreviewStamp(source) else {
                    throw ArchiveError.changed(url)
                }
                if existingRecord != nil || source != url {
                    let verified = try Archive.open(url)
                    guard verified.source == source, verified.sourceDigest == record.sourceDigest else {
                        throw ArchiveError.changed(url)
                    }
                }
                let image = try Imaging.load(source, maxPixel: 2560)
                guard PreviewStamp(source) == sourceStamp else { throw ArchiveError.changed(url) }
                return (doc, image, stamp)
            }
            DispatchQueue.main.async {
                guard let self, self.loading[url] === job else { return }
                self.loading.removeValue(forKey: url)
                // A background agent can install an offscreen draft while
                // this read is in flight. Never promote over the live draft.
                if let live = self.drafts[url], live !== existing {
                    if self.current == url && self.preview == nil { self.loadPreview(url) }
                    return
                }
                switch result {
                case .success(let (doc, image, stamp)):
                    let speculative = existing == nil && !requested
                    let key = doc.record.sourceDigest as NSString
                    guard PreviewStamp(url) == stamp else {
                        if self.current == url {
                            if requested {
                                self.problem = ArchiveError.changed(url).localizedDescription
                                self.needsDisplay = true
                            } else {
                                self.loadPreview(url)
                            }
                        }
                        return
                    }
                    cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
                    if self.current == url {
                        if speculative && !Archive.canPromote(doc.record, since: stamp) {
                            self.loadPreview(url)
                            return
                        }
                        let firstFrame = self.drafts.isEmpty
                        self.drafts[url] = doc
                        self.preview = image
                        self.updateTone()
                        if firstFrame { self.prefetchNeighbors() }
                    } else if existing == nil {
                        self.prepared[url] = (doc, stamp)
                    }
                case .failure(let error):
                    guard self.current == url else { return }
                    if !requested {
                        self.loadPreview(url)
                        return
                    }
                    self.problem = error.localizedDescription
                    self.needsDisplay = true
                }
            }
        }
        fetch.addOperation(job)
    }

    func thumbnail(_ url: URL) -> CGImage? {
        let doc = drafts[url]
        let edit = doc?.dirty == true ? doc?.revision.edit : nil
        if let image = thumbs.object(forKey: url as NSURL),
            thumbEdits[url] == edit || (current == url && drag != nil) { return image }
        if thumbEdits[url] != edit { failed.remove(url) }
        guard !pending.contains(url), !failed.contains(url) else { return nil }
        pending.insert(url)
        let shoot = shootID
        let size = doc.map { CGSize(width: $0.info.width, height: $0.info.height) } ?? .zero
        let known = doc?.record
        strip.addOperation { [weak self] in
            let record = known ?? (Archive.mayHaveEdit(url) ? try? Archive.open(url) : nil)
            let source = edit == nil ? record?.thumbnailURL : record?.source
            let thumb = try? AgentImages.thumbnail(source ?? url, size: size, edit: edit, limit: 240)
            DispatchQueue.main.async {
                guard let self, self.shootID == shoot else { return }
                self.pending.remove(url)
                let latest = self.drafts[url]
                let currentEdit = latest?.dirty == true ? latest?.revision.edit : nil
                guard currentEdit == edit, latest == nil || latest?.record.edit == record?.edit else {
                    self.needsDisplay = true
                    return
                }
                self.thumbEdits[url] = edit
                if let thumb {
                    self.thumbs.setObject(thumb, forKey: url as NSURL)
                } else {
                    self.failed.insert(url)
                }
                if record?.edit != nil { self.recordsWithEdits.insert(url) }
                if record?.review?.pick == true { self.savedPicks.insert(url) }
                if let i = self.files.firstIndex(of: url), let t = self.items.first(where: { $0.id == i + 100 }) {
                    self.setNeedsDisplay(t.rect.insetBy(dx: -4, dy: -4))
                }
            }
        }
        return nil
    }

    // One frame at a time. Drop obsolete intermediate slider positions.
    func updateTone() {
        needsDisplay = true
        guard let preview, let r = draft?.revision else { return }
        let edit = r.edit
        let tone = edit.tone
        if tone == Tone() {
            rendered = preview
            displayedTone = tone
        }
        let showChart = workspace == .adjust
        guard !painting, displayedTone != tone || (showChart && chartEdit != edit) else {
            return
        }
        painting = true
        let ticket = token
        let reusable = displayedTone == tone ? rendered : nil
        adjustments.async { [weak self] in
            let output = reusable ?? Imaging.adjusted(preview, tone)
            let chart = showChart ? makeHistogram(output, recipe: r) : []
            DispatchQueue.main.async {
                guard let self else { return }
                self.painting = false
                if self.token == ticket && (self.draft?.revision.edit.tone != Tone() || tone == Tone()) {
                    self.rendered = output
                    self.displayedTone = tone
                    self.histogram = chart
                    self.chartEdit = showChart ? edit : nil
                }
                self.updateTone()
            }
        }
    }

    // Agent requests carry the exact filename and a checked live revision.
    // Share the save transaction, returning failures to the requesting client.
    func save(advance: Bool, restore: Bool = false, agentReply: ((Error?) -> Void)? = nil) {
        guard !saving, let doc = draft, let url = current, preview != nil else {
            agentReply?(CocoaError(.userCancelled))
            return
        }
        if !restore && !doc.dirty {
            if advance { select(index + 1) }
            agentReply?(nil)
            return
        }
        let original = iris_Recipe(doc.info, nil)
        let revert = restore || doc.revision.edit == original.edit
        if revert && agentReply == nil
            && !confirm(
                "Restore original?",
                doc.format.isCompanion
                    ? "Move \(doc.record.outputURL.lastPathComponent) into the hidden archive. Your original stays in place."
                    : "Replace the visible photo with the exact original. The archived original will stay in place.",
                "Restore")
        {
            return
        }
        let beforeSave = doc.record
        var revision = doc.revision
        guard iris_valid(&revision) else {
            if let agentReply {
                agentReply(ArchiveError.unrecognized(url))
            } else {
                show(ArchiveError.unrecognized(url))
            }
            return
        }
        let edit = revision.edit
        let review = doc.review
        saving = true
        needsDisplay = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result {
                if revert { return try Archive.restore(beforeSave) }
                return try Archive.save(beforeSave, edit: edit, review: review, render: Imaging.render)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.saving = false
                self.needsDisplay = true
                switch result {
                case .success(let updated):
                    self.acceptSave(updated, for: doc)
                    self.updateTone()
                    if revert {
                        self.flash(doc.format.isCompanion ? "TIFF archived  ·  Original kept" : "Original restored")
                    } else if doc.format.isCompanion {
                        self.flash("Saved \(updated.outputURL.lastPathComponent)  ·  Original kept")
                    } else {
                        let method = updated.lossless ? "losslessly" : doc.format.outputLabel
                        self.flash("Saved \(method)  ·  Original kept")
                    }
                    if advance { self.select(self.index + 1) }
                    agentReply?(nil)
                case .failure(let error):
                    if let agentReply { agentReply(error) } else { self.show(error) }
                }
            }
        }
    }
}

extension Editor {
    func didTrash(_ trashed: Set<URL>) {
        guard let current, trashed.contains(current) else { return }
        let next = files.prefix(index).filter { !trashed.contains($0) }.count
        cancelQuestion()
        fetch.cancelAllOperations()
        strip.cancelAllOperations()
        lookScan.cancelAllOperations()
        shootID = UUID()
        loading.removeAll()
        pending.removeAll()
        lookBatches = 0
        for url in trashed {
            drafts.removeValue(forKey: url)
            prepared.removeValue(forKey: url)
            recordsWithEdits.remove(url)
            savedPicks.remove(url)
            failed.remove(url)
            looks.removeValue(forKey: url)
            thumbs.removeObject(forKey: url as NSURL)
            thumbEdits.removeValue(forKey: url)
        }
        files.removeAll { trashed.contains($0) }
        if files.isEmpty {
            token += 1
            index = 0
            first = 0
            preview = nil
            rendered = nil
            displayedTone = nil
            problem = nil
            canvasView = .crop
            backdrop.clear()
        } else {
            select(min(next, files.count - 1))
            scanLooks()
        }
        needsDisplay = true
        flash(trashed.count == 1 ? "Moved to Trash" : "Moved \(trashed.count) files to Trash")
    }
}
