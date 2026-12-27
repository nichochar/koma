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

// Keep AppKit button semantics, keyboard focus and actions in the sheet.
// Appearance and interaction states come from the editor's shared components.
private final class ReviewButton: NSButton {
    private var hot = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    var segment = false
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
        let r = segment ? bounds.insetBy(dx: 0, dy: 2) : bounds
        let shade = surface(r, segment ? .segment : .button, enabled: isEnabled,
                            selected: segment && state == .on, hot: hot, down: isHighlighted)
        textLabel(title, r, .control, shade, .center, mono: segment)
    }
}

// A sheet keeps the shoot and its drafts fixed while reviewing picks.
// Resolve archived notes on a separate queue, never on the draw path.
final class ReviewGrid: NSView {
    let scroll = NSScrollView()
    private let track: CGRect
    private let all = ReviewButton()
    private let picks = ReviewButton()
    let tiles: ReviewTiles
    private let scan = OperationQueue()
    private var remaining = 0
    var selectedIndex: Int? { tiles.selectedIndex }
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    init(editor: Editor, size: CGSize) {
        let width = size.width
        track = CGRect(x: (width - 244) / 2, y: 16, width: 244, height: 32)
        let photoArea = CGRect(x: 0, y: 65, width: width, height: size.height - 98)
        tiles = ReviewTiles(editor: editor, size: photoArea.size)
        super.init(frame: CGRect(origin: .zero, size: size))
        let segmentWidth = (track.width - 4) / 2
        for (i, button) in [all, picks].enumerated() {
            button.segment = true
            button.setButtonType(.radio)
            button.target = self
            button.action = #selector(filterChanged(_:))
            button.frame = CGRect(x: track.minX + 2 + CGFloat(i) * segmentWidth, y: track.minY,
                                  width: segmentWidth, height: track.height)
            button.font = uiFont(.control)
            addSubview(button)
        }
        all.state = .on
        let close = ReviewButton(title: "Done", target: self, action: #selector(dismiss))
        close.font = uiFont(.control)
        close.frame = CGRect(x: width - 102, y: track.minY, width: 82, height: track.height)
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
        let count = tiles.notes.values.filter(\.pick).count
        all.title = "All  \(tiles.files.count)"
        picks.title = remaining > 0 ? "Picks  …" : "Picks  \(count)"
        picks.isEnabled = remaining == 0 && count > 0
    }

    @objc private func filterChanged(_ sender: NSButton) {
        tiles.rebuild(picksOnly: sender === picks, preserving: selectedIndex)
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
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        box(bounds, canvas)
        surface(track, .track)
        textLabel("Review", CGRect(x: 24, y: 0, width: 180, height: 63), .brand, ink)
        box(CGRect(x: 0, y: 63, width: bounds.width, height: 1), rule)
        textLabel("Click to compare     ·     Arrow keys to browse     ·     Return to open     ·     Esc to close",
              CGRect(x: 0, y: bounds.height - 33, width: bounds.width, height: 33), .caption, muted, .center)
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
    private var layoutGrid: iris_ReviewGrid
    var columns: Int { Int(layoutGrid.columns) }
    override var isFlipped: Bool { true }
    var selectedIndex: Int? { order.indices.contains(cursor) ? order[cursor] : nil }

    init(editor: Editor, size: CGSize) {
        files = editor.files
        drafts = editor.drafts
        notes = Dictionary(uniqueKeysWithValues: editor.files.enumerated().compactMap { i, url in
            editor.drafts[url]?.review.map { (i, $0) }
        })
        viewport = size
        layoutGrid = iris_review_grid(size.width, size.height, Int32(files.count))
        super.init(frame: CGRect(origin: .zero, size: size))
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    required init?(coder: NSCoder) { fatalError("Use init(editor:size:)") }

    func rebuild(picksOnly: Bool, preserving index: Int?) {
        order = files.indices.filter { !picksOnly || notes[$0]?.pick == true }
        cursor = order.firstIndex(of: index ?? -1) ?? 0
        layoutGrid = iris_review_grid(viewport.width, viewport.height, Int32(order.count))
        setFrameSize(CGSize(width: viewport.width, height: layoutGrid.height))
        if !order.isEmpty { scrollToVisible(rect(cursor).insetBy(dx: -6, dy: -6)) }
        needsDisplay = true
    }

    private func rect(_ n: Int) -> CGRect {
        iris_review_tile(&layoutGrid, Int32(n)).rect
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
        let n = Int(iris_review_hit(&layoutGrid, point.x, point.y))
        if order.indices.contains(n) {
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
        let known = doc?.record
        queue.addOperation { [weak self] in
            let hasCompanion = PhotoFormat.forURL(url)?.isCompanion == true
            let record = known ?? (hasCompanion && Archive.mayHaveEdit(url) ? try? Archive.open(url) : nil)
            let source = edit == nil ? record?.thumbnailURL : record?.source
            let image = try? AgentImages.thumbnail(source ?? url, size: size, edit: edit, limit: 600)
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
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        box(dirtyRect, canvas)
        let rectToDraw = visibleRect.intersection(dirtyRect)
        guard !rectToDraw.isEmpty else { return }
        let start = Int(iris_review_row(&layoutGrid, rectToDraw.minY, false))
        let end = Int(iris_review_row(&layoutGrid, rectToDraw.maxY, true))
        guard start < end else { return }
        for n in start..<end {
            let i = order[n]
            let r = rect(n)
            guard r.intersects(rectToDraw) else { continue }
            let url = files[i]
            let accent = Palette.current.accent
            box(r, body, 6)
            surface(r, .thumbnail, selected: cursor == n)
            let frame = CGRect(x: r.minX + 6, y: r.minY + 6, width: r.width - 12, height: r.height - 40)
            box(frame, canvas, 3)
            if let image = cache.object(forKey: NSNumber(value: i)) {
                let scale = min(frame.width / CGFloat(image.width), frame.height / CGFloat(image.height))
                let w = CGFloat(image.width) * scale
                let h = CGFloat(image.height) * scale
                drawImage(image, in: CGRect(x: frame.midX - w/2, y: frame.midY - h/2, width: w, height: h))
            } else if unavailable.contains(i) {
                textLabel("Unavailable", frame, .caption, muted, .center)
            } else { fetch(i) }
            let caption = CGRect(x: frame.minX + 6, y: frame.maxY, width: frame.width - 38, height: 34)
            textLabel("\(i + 1)    \(url.lastPathComponent)", caption, .caption, cursor == n ? ink : muted, .left, mono: true)
            if notes[i]?.pick == true { symbol("star.fill", CGPoint(x: r.maxX - 19, y: caption.midY), 11, accent) }
            if drafts[url]?.dirty == true {
                box(CGRect(x: r.maxX - 18, y: r.minY + 11, width: 7, height: 7), accent, 3.5)
            }
        }
    }
}
