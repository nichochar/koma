import AppKit

private extension iris_Box {
    var gridRect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

// AppKit supplies radio-button semantics and keyboard focus. The visuals
// and pointer states match the common mode switcher above the grid.
private class ReviewFilter: NSButton {
    fileprivate var hot = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    var inset: CGFloat = 0
    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hot = true }
    override func mouseExited(with event: NSEvent) { hot = false }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        let r = bounds.insetBy(dx: 0, dy: inset)
        let shade = surface(r, .segment, enabled: isEnabled, selected: state == .on, hot: hot, down: isHighlighted)
        let padding = iris_content(r.width, r.width, false, 0).text
        textLabel(title, r.insetBy(dx: padding, dy: 0), .control, shade, .center, mono: true)
    }
}

// Opens a menu of the looks in this shoot. It stays hidden without any.
private final class FilmFilter: ReviewFilter {
    var active = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        let shade = surface(bounds, .button, enabled: isEnabled, selected: active, hot: hot, down: isHighlighted)
        textLabel(title, CGRect(x: 12, y: 0, width: bounds.width - 38, height: bounds.height), .control, shade, mono: true)
        symbol("chevron.down", CGPoint(x: bounds.maxX - 17, y: bounds.midY), 10, muted)
    }
}

private final class GridScroll: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if let grid = superview as? ReviewGrid { grid.focusForBrowsing() }
        super.scrollWheel(with: event)
        (superview as? ReviewGrid)?.tiles.mouseMoved(with: event)
    }
}

final class ReviewGrid: NSView {
    private weak var editor: Editor?
    private var editorIndex: Int
    private let scroll = GridScroll()
    private let all = ReviewFilter()
    private let picks = ReviewFilter()
    private let films = FilmFilter()
    private let helpButton = NSButton()
    private var bar: iris_GridBar
    let tiles: ReviewTiles
    private let scan = OperationQueue()
    private var remaining = 0
    private var stopped = false
    private(set) var picksOnly = false
    var selectedIndex: Int? { tiles.selectedIndex }
    var loadingPicks: Bool { !stopped && remaining > 0 }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    init(editor: Editor, size: CGSize) {
        self.editor = editor
        editorIndex = editor.index
        bar = iris_grid_bar(size.width, size.height, false)
        tiles = ReviewTiles(editor: editor, size: bar.photos.gridRect.size)
        super.init(frame: CGRect(origin: .zero, size: size))
        // AppKit can expand dirty rectangles beyond a subview's bounds.
        // The gallery owns only the space below the editor toolbar.
        clipsToBounds = true
        autoresizingMask = [.width, .height]
        for button in [all, picks] {
            button.setButtonType(.radio)
            button.target = self
            button.action = #selector(filterChanged(_:))
            button.font = uiFont(.control)
            addSubview(button)
        }
        all.state = .on
        films.setButtonType(.momentaryPushIn)
        films.target = self
        films.action = #selector(chooseFilm(_:))
        films.font = uiFont(.control)
        scroll.frame = bar.photos.gridRect
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.documentView = tiles
        addSubview(scroll)
        helpButton.image = NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: "Show keyboard shortcuts")
        helpButton.isBordered = false
        helpButton.contentTintColor = dim
        helpButton.toolTip = "Show keyboard shortcuts   ?"
        helpButton.target = editor
        helpButton.action = #selector(Editor.shortcuts)
        addSubview(helpButton)
        positionViews()
        tiles.rebuild(picksOnly: false, preserving: editor.index)
        scanPicks(editor)
        refresh()
        refreshLooks()
    }

    required init?(coder: NSCoder) { fatalError("Use init(editor:size:)") }

    override func layout() {
        super.layout()
        positionViews()
    }

    private func positionViews() {
        bar = iris_grid_bar(bounds.width, bounds.height, films.superview != nil)
        films.frame = bar.film.gridRect
        helpButton.isHidden = editor?.showsShortcuts == true
        helpButton.frame = CGRect(x: bounds.maxX - 40, y: bar.hint.gridRect.midY - 14, width: 28, height: 28)
        let track = bar.filter.gridRect.insetBy(dx: bar.segment_inset, dy: 0)
        for (i, button) in [all, picks].enumerated() {
            button.inset = bar.segment_inset
            button.frame = CGRect(x: track.minX + CGFloat(i) * track.width / 2, y: track.minY,
                                  width: track.width / 2, height: track.height)
        }
        scroll.frame = bar.photos.gridRect
        tiles.resize(to: scroll.contentSize)
    }

    // Read archived picks off the main thread in small groups. A draft may
    // have arrived during this scan, so the live note always takes priority.
    private func scanPicks(_ editor: Editor) {
        scan.maxConcurrentOperationCount = 2
        scan.qualityOfService = .utility
        let files = editor.files
        let unknown = files.indices.filter { editor.drafts[files[$0]] == nil }
        for start in stride(from: 0, to: unknown.count, by: 32) {
            let batch = unknown[start..<min(unknown.count, start + 32)]
            remaining += 1
            scan.addOperation { [weak self] in
                let found = batch.filter { i in
                    Archive.mayHaveEdit(files[i]) && (try? Archive.open(files[i]).review?.pick) == true
                }
                DispatchQueue.main.async {
                    guard let self, !self.stopped else { return }
                    self.remaining -= 1
                    if !found.isEmpty {
                        self.tiles.archivedPicks.formUnion(found)
                        self.refresh()
                    } else if self.remaining == 0 { self.updateCounts() }
                }
            }
        }
    }

    func refresh() {
        guard let editor, !stopped else { return }
        let moved = editorIndex != editor.index
        editorIndex = editor.index
        let changed = tiles.refreshPicks()
        if moved {
            reveal(editorIndex)
        } else if picksOnly && changed {
            picksOnly = !tiles.shownPicks.isEmpty
            tiles.rebuild(picksOnly: picksOnly, preserving: selectedIndex)
        }
        updateCounts()
        tiles.needsDisplay = true
        needsDisplay = true
    }

    // A direct selection (including an agent selecting the current photo)
    // must reveal its tile, even if a filter or local cursor had hidden it.
    func reveal(_ index: Int) {
        guard !stopped, tiles.files.indices.contains(index) else { return }
        if picksOnly && !tiles.picks.contains(index) { picksOnly = false }
        if !tiles.matchesFilm(index) { tiles.film = nil }
        updateCounts()
        tiles.rebuild(picksOnly: picksOnly, preserving: index)
    }

    private func updateCounts() {
        let looks = tiles.looks
        all.title = "All  \(tiles.film.flatMap { film in looks.first { $0.title == film }?.count } ?? tiles.files.count)"
        films.title = tiles.film ?? "All looks"
        films.active = tiles.film != nil
        films.setAccessibilityLabel("Film look, " + films.title)
        let count = tiles.shownPicks.count
        picks.title = loadingPicks && count == 0 ? "Picks  …" : "Picks  \(count)"
        picks.isEnabled = count > 0
        picks.state = picksOnly ? .on : .off
        all.state = picksOnly ? .off : .on
    }

    @discardableResult
    func setPicksOnly(_ enabled: Bool) -> Bool {
        guard !stopped, !enabled || !tiles.shownPicks.isEmpty else { return false }
        picksOnly = enabled
        updateCounts()
        tiles.rebuild(picksOnly: enabled, preserving: selectedIndex)
        return true
    }

    @objc private func filterChanged(_ sender: NSButton) {
        setPicksOnly(sender === picks)
        window?.makeFirstResponder(self)
    }

    var film: String? { tiles.film }
    var looks: [(title: String, count: Int)] { tiles.looks }

    // The menu appears once the background scan finds a look.
    func refreshLooks() {
        guard !stopped else { return }
        tiles.refreshLooks()
        if !tiles.looks.isEmpty && films.superview == nil {
            addSubview(films)
            positionViews()
        }
        if tiles.film != nil { tiles.updateMembership(picksOnly: picksOnly) }
        updateCounts()
        tiles.needsDisplay = true
        needsDisplay = true
    }

    /// Show one look, or every photo with nil. Combines with Picks unless
    /// that would leave the view empty.
    @discardableResult
    func setFilm(_ title: String?) -> Bool {
        refreshLooks()
        guard !stopped, title == nil || tiles.looks.contains(where: { $0.title == title }) else { return false }
        tiles.film = title
        if tiles.shownPicks.isEmpty { picksOnly = false }
        updateCounts()
        tiles.rebuild(picksOnly: picksOnly, preserving: selectedIndex)
        needsDisplay = true
        return true
    }

    @objc private func chooseFilm(_ sender: NSButton) {
        let menu = NSMenu()
        func add(_ title: String, _ look: String?, _ count: Int) {
            let item = menu.addItem(withTitle: "\(title)  (\(count))", action: #selector(filmChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = look
            item.state = tiles.film == look ? .on : .off
        }
        add("All looks", nil, tiles.files.count)
        menu.addItem(.separator())
        for look in tiles.looks { add(look.title, look.title, look.count) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        window?.makeFirstResponder(self)
    }

    @objc private func filmChosen(_ item: NSMenuItem) { setFilm(item.representedObject as? String) }

    func move(_ offset: Int) { tiles.move(offset) }

    func stop() {
        stopped = true
        scan.cancelAllOperations()
        tiles.stop()
    }

    fileprivate func focusForBrowsing() {
        if let window, window.firstResponder !== self { window.makeFirstResponder(self) }
    }

    override func mouseDown(with event: NSEvent) { focusForBrowsing() }

    override func keyDown(with event: NSEvent) {
        guard let editor, !editor.saving, !stopped else { return }
        if (123...126).contains(event.keyCode) { tiles.arrow(event.keyCode) }
        else { editor.key(event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        box(dirtyRect.intersection(bounds), canvas)
        surface(bar.filter.gridRect, .track)
        if let hint = editor?.batchProgress ?? editor?.notice {
            textLabel(hint, bar.hint.gridRect.right(32), .caption, muted, .right)
        }
        box(bar.divider.gridRect, rule)
    }
}

// Check both pending and cached images against the live edit. Changes to
// stars or notes can retain the same thumbnail without a second decode.
private struct GridVersion: Equatable {
    let source: String?
    let edit: Edit?
    let dirty: Bool

    init(_ doc: Draft?) {
        source = doc?.record.sourceDigest
        edit = doc?.revision.edit
        dirty = doc?.dirty == true
    }
}

private final class GridThumbnail {
    let version: GridVersion
    let image: CGImage?
    init(_ version: GridVersion, _ image: CGImage?) {
        self.version = version
        self.image = image
    }
}

final class ReviewTiles: NSView {
    private weak var editor: Editor?
    let files: [URL]
    private let indices: [URL: Int]
    var archivedPicks = Set<Int>()
    private(set) var picks = Set<Int>()
    var film: String?
    private(set) var looks: [(title: String, count: Int)] = []
    var shownPicks: Set<Int> { film == nil ? picks : picks.filter(matchesFilm) }
    private let queue = OperationQueue()
    private let cache = NSCache<NSNumber, GridThumbnail>()
    private var pending = Set<Int>()
    private var order = [Int]()
    private var cursor = 0
    private var hover = -1
    private var tracking: NSTrackingArea?
    private var viewport: CGSize
    private var layoutGrid: iris_ReviewGrid
    var columns: Int { Int(layoutGrid.columns) }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    var selectedIndex: Int? { order.indices.contains(cursor) ? order[cursor] : nil }

    init(editor: Editor, size: CGSize) {
        self.editor = editor
        files = editor.files
        indices = Dictionary(uniqueKeysWithValues: files.enumerated().map { ($0.element, $0.offset) })
        viewport = size
        layoutGrid = iris_review_grid(size.width, size.height, Int32(files.count))
        super.init(frame: CGRect(origin: .zero, size: size))
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    required init?(coder: NSCoder) { fatalError("Use init(editor:size:)") }

    func stop() {
        queue.cancelAllOperations()
        highlight(-1)
        editor = nil
        cache.removeAllObjects()
    }

    func refreshPicks() -> Bool {
        guard let editor else { return false }
        var next = archivedPicks
        for (url, doc) in editor.drafts {
            guard let i = indices[url] else { continue }
            if doc.review?.pick == true { next.insert(i) }
            else { next.remove(i) }
        }
        if next == picks { return false }
        picks = next
        return true
    }

    func rebuild(picksOnly: Bool, preserving index: Int?) {
        if film != nil { order = filmOrder(picksOnly: picksOnly) }
        else if picksOnly { order = picks.sorted() }
        else if order.count != files.count { order = Array(files.indices) }
        cursor = index.flatMap(position) ?? 0
        reflow()
    }

    func matchesFilm(_ index: Int) -> Bool {
        film == nil || editor?.look(files[index])?.title == film
    }

    private func filmOrder(picksOnly: Bool) -> [Int] {
        files.indices.filter { matchesFilm($0) && (!picksOnly || picks.contains($0)) }
    }

    // Background results must not move the photos under the reader. Pin the
    // first visible tile, and leave the cursor wherever it is.
    func updateMembership(picksOnly: Bool) {
        let next = filmOrder(picksOnly: picksOnly)
        guard next != order else { return }
        let top = visibleRect.minY
        let n = Int(iris_review_row(&layoutGrid, top, false))
        let anchor = order.indices.contains(n) ? (index: order[n], offset: rect(n).minY - top) : nil
        let selected = selectedIndex
        order = next
        cursor = selected.flatMap(position) ?? max(0, min(cursor, order.count - 1))
        reflow(revealCursor: false)
        if let anchor, let moved = tileRect(for: anchor.index) {
            scroll(CGPoint(x: 0, y: moved.minY - anchor.offset))
        }
    }

    func tileRect(for index: Int) -> CGRect? { position(of: index).map(rect) }

    // Most used first, then by name so equal counts never trade places.
    func refreshLooks() {
        guard let editor else { return }
        let counts = Dictionary(files.compactMap { editor.look($0) }.map { ($0.title, 1) }, uniquingKeysWith: +)
        looks = counts.map { (title: $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.title < $1.title : $0.count > $1.count }
    }

    private func position(of index: Int) -> Int? {
        if order.indices.contains(index), order[index] == index { return index }
        return order.firstIndex(of: index)
    }

    func resize(to size: CGSize) {
        guard size != viewport else { return }
        viewport = size
        reflow()
    }

    private func reflow(revealCursor: Bool = true) {
        layoutGrid = iris_review_grid(viewport.width, viewport.height, Int32(order.count))
        setFrameSize(CGSize(width: viewport.width, height: layoutGrid.height))
        if revealCursor && !order.isEmpty { scrollToVisible(rect(cursor).insetBy(dx: -6, dy: -6)) }
        hover = -1
        needsDisplay = true
    }

    private func rect(_ n: Int) -> CGRect { iris_review_tile(&layoutGrid, Int32(n)).rect }

    func arrow(_ code: UInt16) {
        let delta = iris_grid_step(&layoutGrid, Int32(cursor), Int32(code))
        if delta != 0 { move(Int(delta)) }
    }

    func move(_ delta: Int) {
        guard !order.isEmpty else { return }
        setNeedsDisplay(rect(cursor))
        cursor = max(0, min(order.count - 1, cursor + delta))
        scrollToVisible(rect(cursor).insetBy(dx: -6, dy: -6))
        setNeedsDisplay(rect(cursor))
    }

    func choose() {
        if let selectedIndex, editor?.saving == false { editor?.openGridPhoto(selectedIndex) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    private func hit(_ event: NSEvent) -> Int {
        let point = convert(event.locationInWindow, from: nil)
        return Int(iris_review_hit(&layoutGrid, point.x, point.y))
    }

    private func highlight(_ n: Int) {
        guard hover != n else { return }
        if order.indices.contains(hover) { setNeedsDisplay(rect(hover)) }
        hover = n
        if order.indices.contains(n) { setNeedsDisplay(rect(n)) }
        (n < 0 ? NSCursor.arrow : NSCursor.pointingHand).set()
    }

    override func mouseEntered(with event: NSEvent) { highlight(hit(event)) }
    override func mouseMoved(with event: NSEvent) { highlight(hit(event)) }
    override func mouseExited(with event: NSEvent) { highlight(-1) }

    override func mouseDown(with event: NSEvent) {
        editor?.reviewGrid?.focusForBrowsing()
        let n = hit(event)
        guard order.indices.contains(n), editor?.saving == false else { return }
        cursor = n
        choose()
    }

    private func fetch(_ index: Int, doc: Draft?, version: GridVersion) {
        guard pending.insert(index).inserted else { return }
        let url = files[index]
        let edit = version.dirty ? version.edit : nil
        let size = doc.map { CGSize(width: $0.info.width, height: $0.info.height) } ?? .zero
        let known = doc?.record
        queue.addOperation { [weak self] in
            let hasCompanion = PhotoFormat.forURL(url)?.isCompanion == true
            let record = known ?? (hasCompanion && Archive.mayHaveEdit(url) ? try? Archive.open(url) : nil)
            let source = edit == nil ? record?.thumbnailURL : record?.source
            let image = try? AgentImages.thumbnail(source ?? url, size: size, edit: edit, limit: 600)
            DispatchQueue.main.async {
                guard let self, let editor = self.editor else { return }
                self.pending.remove(index)
                if GridVersion(editor.drafts[url]) == version {
                    let cost = image.map { $0.bytesPerRow * $0.height } ?? 1
                    self.cache.setObject(GridThumbnail(version, image), forKey: NSNumber(value: index), cost: cost)
                }
                if let n = self.position(of: index) { self.setNeedsDisplay(self.rect(n)) }
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        box(dirtyRect.intersection(bounds), canvas)
        let rectToDraw = visibleRect.intersection(dirtyRect)
        guard !rectToDraw.isEmpty else { return }
        let start = Int(iris_review_row(&layoutGrid, rectToDraw.minY, false))
        let end = Int(iris_review_row(&layoutGrid, rectToDraw.maxY, true))
        guard start < end else { return }
        for n in start..<end {
            let i = order[n]
            var tile = iris_review_tile(&layoutGrid, Int32(n))
            let r = tile.rect
            guard r.intersects(rectToDraw) else { continue }
            let url = files[i]
            let doc = editor?.drafts[url]
            let version = GridVersion(doc)
            let pick = picks.contains(i)
            let content = iris_grid_tile(&tile, pick, version.dirty)
            let frame = content.photo.gridRect
            box(r, hover == n ? raised : body, 6)
            surface(r, .thumbnail, selected: cursor == n, hot: hover == n)
            box(frame, canvas, 3)
            if let cached = cache.object(forKey: NSNumber(value: i)), cached.version == version {
                if let image = cached.image {
                    let scale = min(frame.width / CGFloat(image.width), frame.height / CGFloat(image.height))
                    let w = CGFloat(image.width) * scale
                    let h = CGFloat(image.height) * scale
                    drawImage(image, in: CGRect(x: frame.midX - w/2, y: frame.midY - h/2, width: w, height: h))
                } else { textLabel("Unavailable", frame, .caption, muted, .center) }
            } else { fetch(i, doc: doc, version: version) }
            let caption = content.caption.gridRect
            let name = "\(i + 1)    \(url.lastPathComponent)"
            textLabel(name, caption, .control, cursor == n ? ink : muted, .left, mono: true)
            if let look = editor?.look(url)?.title {
                // Give the filename priority and drop a sliver of a label.
                let space = caption.left(min(caption.width, chromeWidth(name) + 14))
                if space.width >= 60 { textLabel(look, space, .caption, dim, .right) }
            }
            let accent = Palette.current.accent
            if pick { symbol("star.fill", CGPoint(x: content.star_x, y: caption.midY), 11, accent) }
            if version.dirty { box(CGRect(x: content.dot_x - 3, y: caption.midY - 3, width: 6, height: 6), accent, 3) }
        }
    }
}
