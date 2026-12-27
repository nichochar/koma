import AppKit

// The review and editing layouts share the toolbar style, filmstrip, and hit testing.
private enum CompareItem: Int32 {
    case controls = 13, button, photo, caption, details, shortcuts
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
    func setCompare(_ enabled: Bool) {
        guard enabled != comparing, !saving, drag == nil, !enabled || !files.isEmpty else { return }
        comparing = enabled
        focus = false
        lastChange = nil
        scrollAmount = 0
        setHover(0)
        backdrop.clear()
        cancelGesture()
    }

    func paintCompareItem(_ t: iris_Item, hot: Bool) {
        guard let kind = CompareItem(rawValue: t.kind) else { return }
        let r = t.rect
        switch kind {
        case .controls: surface(r, .track)
        case .button: compareButton(t, hot: hot && canUse(t.id))
        case .photo: comparePicture(r, original: t.value == 1)
        case .caption: compareCaption(r, original: t.value == 1)
        case .details: compareDetails(r)
        case .shortcuts:
            let keys = focus
                ? "← →  Browse      Space  Original      F  Compare      G  Grid      V  Edit"
                : "← →  Browse      Space  Original      O  Outline      F  Solo      G  Grid      V  Edit"
            textLabel(batchProgress ?? keys, r, .caption, batchProgress == nil ? muted : Palette.current.secondary, .center)
        }
    }

    private func compareButton(_ t: iris_Item, hot: Bool) {
        let r = t.rect
        let enabled = canUse(t.id)
        let selected = t.id == 15 || (t.id == 16 && compareOutline)
        let kind: Component = t.id == 17 ? .button : t.id == 16 ? .quiet : .segment
        let shade = surface(r, kind, enabled: enabled, selected: selected, hot: hot, down: pressedControl == t.id)
        switch t.id {
        case 10: iconTitle("crop", "Crop", r, shade)
        case 11: iconTitle("slider.horizontal.3", "Adjust", r, shade)
        case 15: iconTitle("rectangle.split.2x1", "Compare", r, shade)
        case 16: iconTitle("viewfinder", "Outline", r, shade, compact: true)
        case 17: textLabel("Save all…", r, .control, shade, .center)
        case 18: iconTitle("square.grid.2x2", "Grid", r, shade)
        default: break
        }
    }

    private func comparePicture(_ area: CGRect, original: Bool) {
        guard let doc = draft, let preview else {
            textLabel(problem ?? "Opening…", area.insetBy(dx: 12, dy: 0), .control, muted, .center)
            return
        }
        let r = doc.revision
        let raw = original || before
        let image = raw || r.edit.tone == Tone() ? preview : rendered
        guard let image, raw || r.edit.tone == Tone() || displayedTone == r.edit.tone else {
            textLabel("Rendering adjustments…", area, .control, muted, .center)
            return
        }
        let photo = ComparePhoto(recipe: r, in: area, original: raw)
        box(photo.frame.insetBy(dx: -1, dy: -1), color(0x070809))
        let context = NSGraphicsContext.current!.cgContext
        context.saveGState()
        context.clip(to: photo.frame)
        backdrop.draw(image, into: context, area: photo.frame, center: photo.imageCenter,
                      size: photo.imageSize, angle: photo.angle, cache: false)
        if original && compareOutline && !before {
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
        let raw = original || before
        let title = raw ? "Before" : "After"
        let width = raw ? r?.iw : r?.w
        let height = raw ? r?.ih : r?.h
        let text: String
        if let width, let height {
            let pixels = "\(Int(width.rounded())) × \(Int(height.rounded()))"
            text = raw ? "\(title)  ·  \(pixels)" : "\(title)  ·  \(pixels)  ·  "
                + String(format: "%.1f MP", width * height / 1_000_000)
        } else {
            text = title
        }
        let rCaption = original ? area.offsetBy(dx: -37, dy: 0) : area
        textLabel(text, rCaption, .caption, raw ? muted : Palette.current.secondary, .center, mono: true)
    }

    private func compareDetails(_ r: CGRect) {
        let doc = draft
        let leftWidth = min(234.0, r.width * 0.23)
        let left = CGRect(x: 24, y: r.minY + 16, width: leftWidth, height: 24)
        let name = current?.lastPathComponent ?? ""
        let picked = doc?.review?.pick == true
        if picked { symbol("star.fill", CGPoint(x: left.minX + 6, y: left.midY), 11, Palette.current.accent) }
        textLabel(name, left.left(picked ? 18 : 0), .heading, ink, mono: true)
        if let doc {
            textLabel(compareSaveStatus(doc), left.offsetBy(dx: 0, dy: 22), .caption,
                  doc.dirty ? Palette.current.secondary : muted)
        }
        let note = doc?.review?.reason ?? ""
        let noteRect = CGRect(x: left.maxX + 18, y: r.minY + 10, width: r.width - left.maxX - 184, height: 60)
        if !note.isEmpty {
            box(CGRect(x: noteRect.minX - 20, y: r.minY + 20, width: 1, height: 40), rule)
            drawReviewReason(note, in: noteRect)
        }
        textLabel("\(index + 1) / \(files.count)", CGRect(x: r.maxX - 119, y: r.minY, width: 72, height: r.height), .control, ink, .center, mono: true)
    }

    private func compareSaveStatus(_ doc: Draft) -> String {
        if doc.dirty { return "Unsaved · \(doc.pendingStatus)" }
        guard doc.record.edit != nil else { return "Original \(doc.format.label)" }
        return doc.record.lossless ? "Saved losslessly" : "Saved · \(doc.format.outputLabel)"
    }

    private func drawReviewReason(_ reason: String, in rect: CGRect) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        paragraph.lineBreakMode = .byWordWrapping
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
        let text = reason as NSString
        let optionsHeight = CGSize(width: rect.width, height: .greatestFiniteMagnitude)
        paragraph.lineSpacing = 2
        var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: ink, .paragraphStyle: paragraph]
        var height = rect.height
        for role in [TypeRole.review, .label, .caption] {
            attrs[.font] = uiFont(role)
            attrs[.kern] = iris_face(role.rawValue).tracking
            height = ceil(text.boundingRect(with: optionsHeight, options: options, attributes: attrs).height)
            if height <= rect.height { break }
        }
        let heightToDraw = min(rect.height, height)
        text.draw(with: CGRect(x: rect.minX, y: rect.midY - heightToDraw / 2, width: rect.width, height: heightToDraw),
                  options: options, attributes: attrs)
    }
}
