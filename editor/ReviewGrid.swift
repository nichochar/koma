import AppKit

extension Editor {
    func showReviewGrid() {
        guard !saving, drag == nil, !files.isEmpty, let window, window.attachedSheet == nil else { return }
        let size = CGSize(width: min(1380, bounds.width - 48), height: bounds.height - 72)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = canvas
        let gallery = ReviewGrid(editor: self, size: size)
        panel.contentView = gallery
        window.beginSheet(panel) { [weak self] response in
            gallery.stop()
            guard let self, response == .OK, let index = gallery.selectedIndex else { return }
            self.setCompare(true)
            self.focus = false
            if index != self.index { self.select(index) }
            self.needsDisplay = true
        }
        panel.makeFirstResponder(gallery)
    }
}

// A sheet keeps the shoot and its drafts fixed while reviewing picks.
// Resolve archived notes on a separate queue, never on the draw path.
final class ReviewGrid: NSView {
    let scroll = NSScrollView()
    let filter = NSSegmentedControl(labels: ["All", "Picks"], trackingMode: .selectOne, target: nil, action: nil)
    let tiles: ReviewTiles
    private let scan = OperationQueue()
    private var remaining = 0
    var selectedIndex: Int? { tiles.selectedIndex }
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    init(editor: Editor, size: CGSize) {
        let width = size.width
        let photoArea = CGRect(x: 0, y: 65, width: width, height: size.height - 98)
        tiles = ReviewTiles(editor: editor, size: photoArea.size)
        super.init(frame: CGRect(origin: .zero, size: size))
        filter.frame = CGRect(x: (width - 246) / 2, y: 17, width: 246, height: 32)
        filter.selectedSegment = 0
        filter.target = self
        filter.action = #selector(filterChanged)
        filter.setWidth(116, forSegment: 0)
        filter.setWidth(116, forSegment: 1)
        filter.segmentStyle = .rounded
        filter.selectedSegmentBezelColor = Palette.current.active
        addSubview(filter)
        let close = NSButton(title: "Done", target: self, action: #selector(dismiss))
        close.bezelStyle = .rounded
        close.frame = CGRect(x: width - 102, y: 17, width: 86, height: 32)
        close.keyEquivalent = "\u{1b}"
        addSubview(close)
        scroll.frame = photoArea
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.documentView = tiles
        addSubview(scroll)
        tiles.rebuild(picksOnly: false, preserving: editor.index)
        scan.maxConcurrentOperationCount = 2
        scan.qualityOfService = .utility
        for (i, url) in editor.files.enumerated() where editor.drafts[url] == nil {
            remaining += 1
            scan.addOperation { [weak self] in
                let found = Archive.mayHaveEdit(url) ? try? Archive.open(url).review : nil
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let found {
                        self.tiles.notes[i] = found
                        self.tiles.needsDisplay = true
                    }
                    self.remaining -= 1
                    if self.remaining == 0 { self.updateCounts() }
                }
            }
        }
        updateCounts()
    }

    required init?(coder: NSCoder) { fatalError("Use init(editor:size:)") }

    private func updateCounts() {
        let picks = tiles.notes.values.filter(\.pick).count
        filter.setLabel("All  \(tiles.files.count)", forSegment: 0)
        filter.setLabel(remaining > 0 ? "Picks  …" : "★  Picks  \(picks)", forSegment: 1)
        filter.setEnabled(remaining == 0 && picks > 0, forSegment: 1)
    }

    @objc func filterChanged() {
        tiles.rebuild(picksOnly: filter.selectedSegment == 1, preserving: selectedIndex)
        window?.makeFirstResponder(self)
    }

    @objc func dismiss() {
        if let window { window.sheetParent?.endSheet(window, returnCode: .cancel) }
    }

    func stop() {
        scan.cancelAllOperations()
        tiles.queue.cancelAllOperations()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: tiles.move(-1)
        case 124: tiles.move(1)
        case 125: tiles.move(tiles.columns)
        case 126: tiles.move(-tiles.columns)
        case 36, 76: tiles.choose()
        case 53: dismiss()
        default:
            if event.charactersIgnoringModifiers?.lowercased() == "g" { dismiss() }
            else { super.keyDown(with: event) }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        box(bounds, canvas)
        label("Review", CGRect(x: 24, y: 0, width: 180, height: 63), 19, ink, .semibold)
        box(CGRect(x: 0, y: 63, width: bounds.width, height: 1), rule)
        label("Click to compare     ·     Arrow keys to browse     ·     Return to open     ·     Esc to close",
              CGRect(x: 0, y: bounds.height - 33, width: bounds.width, height: 33), 12, muted, .medium, .center)
    }
}

final class ReviewTiles: NSView {
    let files: [URL]
    var notes: [Int: ReviewNote]
    let queue = OperationQueue()
    private let drafts: [URL: Draft]
    private let cache = NSCache<NSNumber, CGImage>()
    private var pending = Set<Int>()
    private var unavailable = Set<Int>()
    private var order = [Int]()
    private var cursor = 0
    private let viewport: CGSize
    let columns: Int
    private let step: CGSize
    override var isFlipped: Bool { true }
    var selectedIndex: Int? { order.indices.contains(cursor) ? order[cursor] : nil }

    init(editor: Editor, size: CGSize) {
        files = editor.files
        drafts = editor.drafts
        notes = Dictionary(uniqueKeysWithValues: editor.files.enumerated().compactMap { i, url in
            editor.drafts[url]?.review.map { (i, $0) }
        })
        viewport = size
        columns = max(2, Int((size.width - 28) / 265))
        let width = floor((size.width - 28) / CGFloat(columns))
        step = CGSize(width: width, height: floor((width - 24) * 0.72) + 52)
        super.init(frame: CGRect(origin: .zero, size: size))
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    required init?(coder: NSCoder) { fatalError("Use init(editor:size:)") }

    func rebuild(picksOnly: Bool, preserving index: Int?) {
        order = files.indices.filter { !picksOnly || notes[$0]?.pick == true }
        cursor = order.firstIndex(of: index ?? -1) ?? 0
        let rows = (order.count + columns - 1) / columns
        setFrameSize(CGSize(width: viewport.width, height: max(viewport.height, CGFloat(rows) * step.height + 24)))
        if !order.isEmpty { scrollToVisible(rect(cursor).insetBy(dx: -6, dy: -6)) }
        needsDisplay = true
    }

    private func rect(_ n: Int) -> CGRect {
        CGRect(x: 20 + CGFloat(n % columns) * step.width, y: 17 + CGFloat(n / columns) * step.height,
               width: step.width - 12, height: step.height - 12)
    }

    func move(_ delta: Int) {
        guard !order.isEmpty else { return }
        cursor = max(0, min(order.count - 1, cursor + delta))
        scrollToVisible(rect(cursor).insetBy(dx: -6, dy: -6))
        needsDisplay = true
    }

    func choose() {
        if selectedIndex != nil, let window { window.sheetParent?.endSheet(window, returnCode: .OK) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let n = order.indices.first(where: { rect($0).contains(point) }) {
            cursor = n
            choose()
        }
    }

    private func fetch(_ index: Int) {
        guard !unavailable.contains(index), pending.insert(index).inserted else { return }
        let url = files[index]
        let doc = drafts[url]
        let edit = doc?.dirty == true ? doc?.revision.edit : nil
        let size = doc.map { CGSize(width: $0.info.width, height: $0.info.height) } ?? .zero
        let source = edit != nil ? doc?.record.source ?? url : url
        queue.addOperation { [weak self] in
            let image = try? AgentImages.thumbnail(source, size: size, edit: edit, limit: 600)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pending.remove(index)
                if let image {
                    self.cache.setObject(image, forKey: NSNumber(value: index), cost: image.bytesPerRow * image.height)
                } else { self.unavailable.insert(index) }
                if let n = self.order.firstIndex(of: index) { self.setNeedsDisplay(self.rect(n)) }
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        box(dirtyRect, canvas)
        let rectToDraw = visibleRect.intersection(dirtyRect)
        guard !rectToDraw.isEmpty else { return }
        let start = max(0, Int((rectToDraw.minY - 17) / step.height)) * columns
        let end = min(order.count, (Int(rectToDraw.maxY / step.height) + 1) * columns)
        guard start < end else { return }
        for n in start..<end {
            let i = order[n]
            let r = rect(n)
            guard r.intersects(rectToDraw) else { continue }
            let url = files[i]
            let accent = Palette.current.accent
            box(r, body, 7, edge: cursor == n ? accent : nil, width: 1.5)
            let frame = CGRect(x: r.minX + 6, y: r.minY + 6, width: r.width - 12, height: r.height - 40)
            box(frame, color(0x0d0e10), 3)
            if let image = cache.object(forKey: NSNumber(value: i)) {
                let scale = min(frame.width / CGFloat(image.width), frame.height / CGFloat(image.height))
                let w = CGFloat(image.width) * scale
                let h = CGFloat(image.height) * scale
                drawImage(image, in: CGRect(x: frame.midX - w/2, y: frame.midY - h/2, width: w, height: h))
            } else if unavailable.contains(i) {
                label("Unavailable", frame, 12, muted, .medium, .center)
            } else { fetch(i) }
            let caption = CGRect(x: frame.minX + 6, y: frame.maxY, width: frame.width - 38, height: 34)
            label("\(i + 1)    \(url.lastPathComponent)", caption, 12, cursor == n ? ink : muted, .medium, .left, mono: true)
            if notes[i]?.pick == true { symbol("star.fill", CGPoint(x: r.maxX - 19, y: caption.midY), 11, accent) }
            if drafts[url]?.dirty == true {
                box(CGRect(x: r.maxX - 18, y: r.minY + 11, width: 7, height: 7), accent, 3.5)
            }
        }
    }
}
