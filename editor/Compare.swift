import AppKit

// The review and editing layouts share the toolbar style, filmstrip, and hit testing.
private enum CompareItem: Int32 {
    case button = 14, photo, caption, details, shortcuts
}

struct ComparePhoto {
    let projection: iris_ReviewPhoto
    var frame: CGRect { CGRect(x: projection.x, y: projection.y, width: projection.w, height: projection.h) }
    var imageCenter: CGPoint { CGPoint(x: projection.cx, y: projection.cy) }
    var imageSize: CGSize { CGSize(width: projection.iw, height: projection.ih) }
    var angle: CGFloat { projection.angle }

    init(recipe r: iris_Recipe, in area: CGRect, original: Bool) {
        var recipe = r
        projection = iris_review_photo(&recipe, area.minX, area.minY, area.width, area.height, original)
    }

    // Keep all four corners on the stack, including when drawing the mask.
    struct Outline: RandomAccessCollection {
        let corners: iris_ReviewOutline
        var startIndex: Int { 0 }
        var endIndex: Int { 4 }
        subscript(i: Int) -> CGPoint {
            switch i {
            case 0: return CGPoint(x: corners.ax, y: corners.ay)
            case 1: return CGPoint(x: corners.bx, y: corners.by)
            case 2: return CGPoint(x: corners.cx, y: corners.cy)
            case 3: return CGPoint(x: corners.dx, y: corners.dy)
            default: preconditionFailure("Invalid corner")
            }
        }
    }

    func outline(for r: iris_Recipe) -> Outline {
        var recipe = r
        var projected = projection
        return Outline(corners: iris_review_outline(&recipe, &projected))
    }
}

extension Editor {
    func paintCompareItem(_ t: iris_Item, hot: Bool) {
        guard let kind = CompareItem(rawValue: t.kind) else { return }
        let r = t.rect
        switch kind {
        case .button: compareButton(t, hot: hot && canUse(t.id))
        case .photo: comparePicture(r, original: t.value == 1)
        case .caption: compareCaption(r, original: t.value == 1)
        case .details: compareDetails(r)
        case .shortcuts: drawShortcuts(in: r)
        }
    }

    private func drawShortcuts(in rect: CGRect) {
        var keys = ["← →  Browse", "Space  Original"]
        switch workspace {
        case .compare:
            if !focus {
                if hasCompareOutline { keys.append("O  Outline") }
                if canMatchCrop { keys.append("M  Match crop") }
                keys += ["A  Ask AI", "[ ]  Versions", "⌫  Trash"]
            }
            keys.append(focus ? "F  Compare" : "F  Solo")
        case .crop:
            keys += ["X  Swap ratio", "[ ]  Straighten", "⇧G  Guides", horizon ? "Esc  Cancel" : "H  Horizon", "F  Solo"]
        case .adjust:
            keys += ["Shift  Fine adjustment", "Double-click  Reset slider", "⌘Z  Undo", "F  Solo"]
        case .grid:
            keys = ["← ↑ ↓ →  Browse", "Return  Compare", "C  Crop", "E  Adjust", "Esc  Back"]
        }
        if workspace != .grid { keys += ["G  Grid", "Return  Save & advance"] }
        let spacing = "      "
        while keys.count > 1 && chromeWidth(keys.joined(separator: spacing), .caption) > rect.width {
            keys.removeLast()
        }
        textLabel(keys.joined(separator: spacing), rect, .caption, muted, .center)
    }

    private func compareButton(_ t: iris_Item, hot: Bool) {
        let r = t.rect
        let enabled = canUse(t.id)
        if (36...38).contains(t.id) {
            let shade = surface(r, t.id == 36 ? .quiet : .button, enabled: enabled,
                                hot: hot, down: pressedControl == t.id)
            switch t.id {
            case 36: symbol("trash", r.center, 15, shade)
            case 37:
                iconTitle(asking == nil ? "sparkles" : "stop.circle", asking == nil ? "Ask AI" : "Stop",
                          r, shade, compact: true)
            default:
                let number = (draft?.activeVersion ?? 0) + 1
                let count = draft?.versionCount ?? 1
                let title = count > 1 ? "V\(number) of \(count)" : "Versions"
                iconTitle("square.stack", title, r, shade, compact: true)
            }
            return
        }
        let matched = t.id == 34
        let selected = matched ? matchCrop : compareOutline
        let shade = surface(r, .button, enabled: enabled, selected: selected, hot: hot, down: pressedControl == t.id)
        iconTitle(matched ? "rectangle.on.rectangle" : "viewfinder",
                  matched ? "Match crop" : "Outline", r, shade, compact: true)
    }

    var hasCompareOutline: Bool { draft?.revision.comparison.outline == true }
    var canMatchCrop: Bool { draft?.revision.comparison.matchable == true }

    // Compare starts from the source preview backed by the archived original.
    // Matching changes only the projection, never the input to the tone filters.
    private func comparePicture(_ area: CGRect, original: Bool) {
        guard let doc = draft, let preview else {
            textLabel(problem ?? "Opening…", area.insetBy(dx: 12, dy: 0), .control, muted, .center)
            return
        }
        let r = doc.revision
        let change = r.comparison
        let unadjusted = original || before
        let wholeFrame = unadjusted && !(matchCrop && change.matchable)
        let image: CGImage
        if unadjusted || change.tones == 0 {
            image = preview
        } else {
            // A previous render can still be in flight when the agent applies
            // another edit. Never put that image under the new settings.
            guard let rendered, displayedTone == r.edit.tone else {
                textLabel("Rendering adjustments…", area, .control, muted, .center)
                return
            }
            guard rendered !== preview else {
                textLabel("Couldn’t preview adjustments", area, .control, muted, .center)
                return
            }
            image = rendered
        }
        let photo = ComparePhoto(recipe: r, in: area, original: wholeFrame)
        box(photo.frame.insetBy(dx: -1, dy: -1), color(0x070809))
        let context = NSGraphicsContext.current!.cgContext
        context.saveGState()
        context.clip(to: photo.frame)
        backdrop.draw(image, into: context, area: photo.frame, center: photo.imageCenter,
                      size: photo.imageSize, angle: photo.angle, cache: false)
        if original && change.outline && wholeFrame && compareOutline && !before {
            let corners = photo.outline(for: r)
            let outline = NSBezierPath()
            outline.move(to: corners[0])
            for point in corners.dropFirst() { outline.line(to: point) }
            outline.close()
            let mask = NSBezierPath(rect: photo.frame)
            mask.append(outline)
            mask.windingRule = .evenOdd
            color(0x08090b, 0.52).setFill()
            mask.fill()
            outline.lineWidth = 1
            color(0xffffff, 0.86).setStroke()
            outline.stroke()
        }
        context.restoreGState()
    }

    private func compareCaption(_ area: CGRect, original: Bool) {
        let r = draft?.revision
        let unadjusted = original || before
        let wholeFrame = unadjusted && !(matchCrop && canMatchCrop)
        let title = original ? "Before" : before ? (wholeFrame ? "Original" : "Original tones") : "After"
        let width = wholeFrame ? r?.iw : r?.w
        let height = wholeFrame ? r?.ih : r?.h
        var text = title
        if let width, let height {
            text += "  ·  \(Int(width.rounded())) × \(Int(height.rounded()))"
            if !unadjusted {
                let full = text + String(format: "  ·  %.1f MP", width * height / 1_000_000)
                if chromeWidth(full, .caption) + 2 <= area.width { text = full }
            }
        }
        textLabel(text, area, .caption, muted, .center, mono: true)
    }

    private func compareDetails(_ r: CGRect) {
        let leftWidth = min(224.0, r.width * 0.19)
        let left = CGRect(x: r.minX + 20, y: r.midY - (draft?.film == nil ? 23 : 34), width: leftWidth, height: 24)
        let name = current?.lastPathComponent ?? ""
        let picked = draft?.review?.pick == true
        if picked { symbol("star.fill", CGPoint(x: left.minX + 6, y: left.midY), 11, Palette.current.accent) }
        textLabel(name, left.left(picked ? 18 : 0), .heading, ink, mono: true)
        if let doc = draft {
            textLabel(compareSaveStatus(doc), left.offsetBy(dx: 0, dy: 22), .caption,
                      doc.dirty ? Palette.current.secondary : muted)
            let divider = left.maxX + 16
            box(CGRect(x: divider, y: r.midY - 20, width: 1, height: 40), rule)
            let middle = CGRect(x: divider + 20, y: r.minY + 5, width: r.maxX - divider - 232, height: r.height - 10)
            if let progress = batchProgress ?? (asking == nil ? nil : "Asking Codex…   Esc to cancel") {
                textLabel(progress, middle, .label, muted)
            } else { drawComparison(doc, in: middle) }
        }
        textLabel("\(index + 1) / \(files.count)", CGRect(x: r.maxX - 119, y: r.minY, width: 72, height: r.height), .control, ink, .center, mono: true)
    }

    private func compareSaveStatus(_ doc: Draft) -> String {
        if doc.dirty { return "Unsaved · \(doc.pendingStatus)" }
        if doc.versionsPending { return "Unsaved alternatives" }
        guard doc.record.edit != nil else { return "Original \(doc.format.label)" }
        return doc.record.lossless ? "Saved losslessly" : "Saved · \(doc.format.outputLabel)"
    }

    private func drawComparison(_ doc: Draft, in rect: CGRect) {
        let reason = doc.review?.reason ?? ""
        let changes = doc.revision.compareChanges
        if reason.isEmpty && changes.isEmpty {
            textLabel(doc.dirty ? "Matches the original" : "No edits yet", rect, .label, muted)
            return
        }

        // Keep each value beside its label when the line wraps.
        let labels = changes.map { $0.replacingOccurrences(of: " ", with: "\u{00a0}") }
        let settings = ReviewText(labels.joined(separator: "\u{2003}\u{2002}"), in: rect,
                                  roles: [.caption], tint: color(0x929292), digits: true)
        let gap = changes.isEmpty || reason.isEmpty ? 0.0 : 5.0
        let remaining = rect.insetBy(dx: 0, dy: (settings.height + gap) / 2)
        let note = ReviewText(reason, in: remaining, roles: [.review, .label, .caption], tint: ink)
        let top = (rect.midY - (note.height + gap + settings.height) / 2).rounded()
        note.draw(x: rect.minX, y: top)
        settings.draw(x: rect.minX, y: top + note.height + gap)
    }
}

extension iris_Recipe {
    static let toneLabels = ["Exposure", "Contrast", "Highlights", "Shadows", "Warmth", "Saturation"]

    var comparison: iris_Comparison {
        var recipe = self
        return iris_comparison(&recipe)
    }

    // Derive values from the pixels being compared. Notes are optional and
    // can describe intent without repeating numeric settings.
    var compareChanges: [String] {
        let change = comparison
        var labels: [String] = []
        if change.outline { labels.append("Cropped") }
        if change.turn != 0 { labels.append(String(format: "Rotate %+d°", change.turn)) }
        if change.straighten != 0 { labels.append(String(format: "Straighten %+.1f°", change.straighten)) }
        for (i, label) in Self.toneLabels.enumerated() where change.tones & (1 << i) != 0 {
            let value = number(50 + Int32(i))
            labels.append(label + " " + String(format: i == 0 ? "%+.2f EV" : "%+.0f", value))
        }
        return labels
    }
}

// Let a short note use the larger review face. Measure both rows before
// centering them so detailed settings stay visible alongside a long note.
private struct ReviewText {
    private static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
    private let text: NSString
    private let attributes: [NSAttributedString.Key: Any]
    private let width: CGFloat
    let height: CGFloat

    init(_ string: String, in rect: CGRect, roles: [TypeRole], tint: NSColor, digits: Bool = false) {
        text = string as NSString
        width = rect.width
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = digits ? 1 : 2
        var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: tint, .paragraphStyle: paragraph]
        let size = CGSize(width: rect.width, height: .greatestFiniteMagnitude)
        var measured: CGFloat = 0
        if !string.isEmpty {
            for role in roles {
                attrs[.font] = uiFont(role, digits: digits)
                attrs[.kern] = iris_face(role.rawValue).tracking
                measured = ceil(text.boundingRect(with: size, options: Self.options, attributes: attrs).height)
                if measured <= rect.height { break }
            }
        }
        attributes = attrs
        height = min(rect.height, measured)
    }

    func draw(x: CGFloat, y: CGFloat) {
        guard height > 0 else { return }
        text.draw(with: CGRect(x: x, y: y, width: width, height: height), options: Self.options, attributes: attributes)
    }
}
