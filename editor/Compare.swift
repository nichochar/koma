import AppKit

// The review and editing layouts share the toolbar style, filmstrip, and hit testing.
private enum CompareItem: Int32 {
    case controls = 13, button, photo, caption, details, shortcuts
}

struct ComparePhoto {
    let frame: CGRect
    let imageCenter: CGPoint
    let imageSize: CGSize
    let angle: CGFloat

    init(recipe r: iris_Recipe, in area: CGRect, original: Bool) {
        let crop = original ? CGRect(x: 0, y: 0, width: r.iw, height: r.ih) : r.edit.crop
        let scale = min(area.width / crop.width, area.height / crop.height)
        frame = CGRect(x: area.midX - crop.width * scale / 2, y: area.midY - crop.height * scale / 2,
                       width: crop.width * scale, height: crop.height * scale)
        imageCenter = CGPoint(x: area.midX + (r.iw / 2 - crop.midX) * scale,
                              y: area.midY + (r.ih / 2 - crop.midY) * scale)
        imageSize = CGSize(width: r.iw * scale, height: r.ih * scale)
        angle = original ? 0 : r.angle * .pi / 180
    }

    func outline(for r: iris_Recipe) -> [CGPoint] {
        let crop = r.edit.crop
        // The crop is axis-aligned after straightening. Undo that rotation when projecting onto the original.
        let transform = CGAffineTransform(translationX: frame.midX, y: frame.midY)
            .scaledBy(x: frame.width / r.iw, y: frame.height / r.ih)
            .rotated(by: -r.angle * .pi / 180)
            .translatedBy(x: -r.iw / 2, y: -r.ih / 2)
        return [CGPoint(x: crop.minX, y: crop.minY), CGPoint(x: crop.maxX, y: crop.minY),
                CGPoint(x: crop.maxX, y: crop.maxY), CGPoint(x: crop.minX, y: crop.maxY)]
            .map { $0.applying(transform) }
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

    func compareItems(_ s: iris_Screen, filmstrip: [iris_Item]) -> [iris_Item] {
        let w = s.width
        let h = s.height
        let solo = s.focus == 3
        let header = 60.0
        let footer = h - 30
        let stripHeight = h < 740 ? 74.0 : 82.0
        let detailsBottom = solo ? footer : footer - stripHeight
        let detailsTop = solo ? footer : detailsBottom - 80
        let captionY = detailsTop - 33
        let photoY = header + 17
        let margin = w < 1100 ? 24.0 : 32.0
        let controls = CGRect(x: w / 2 - 159, y: 12, width: 318, height: 36)
        var result = [iris_Item]()
        func add(_ id: Int32, _ kind: Int32, _ r: CGRect, _ value: Double = 0) {
            result.append(iris_Item(id: id, kind: kind, x: r.minX, y: r.minY, w: r.width, h: r.height, value: value))
        }
        func bar(_ y: Double, _ height: Double, raised: Bool = false) {
            add(0, 0, CGRect(x: 0, y: y, width: w, height: height), raised ? 1 : 0)
        }
        func ruleAt(_ y: Double) {
            add(0, 3, CGRect(x: 0, y: y, width: w, height: 1))
        }

        bar(0, h)
        bar(0, header, raised: true)
        add(0, 2, CGRect(x: 86, y: 0, width: 102, height: header))
        add(0, 3, CGRect(x: 188, y: 18, width: 1, height: 24))
        add(1, 1, CGRect(x: 201, y: 12, width: min(290, controls.minX - 213), height: 36))
        add(0, CompareItem.controls.rawValue, controls)
        var x = controls.minX + 3
        for (id, width) in [(15, 92.0), (10, 68.0), (11, 82.0), (18, 70.0)] {
            add(Int32(id), CompareItem.button.rawValue, CGRect(x: x, y: 15, width: width, height: 30))
            x += width
        }
        add(5, 1, CGRect(x: w - 262, y: 13, width: 34, height: 34))
        add(17, CompareItem.button.rawValue, CGRect(x: w - 221, y: 13, width: 82, height: 34))
        add(6, 1, CGRect(x: w - 132, y: 13, width: 112, height: 34))
        ruleAt(header - 1)

        let pane = CGRect(x: margin, y: photoY, width: solo ? w - 2 * margin : w / 2 - 1.5 * margin,
                          height: max(1, captionY - photoY))
        func photo(_ r: CGRect, original: Bool) {
            add(original ? 19 : 29, CompareItem.photo.rawValue, r, original ? 1 : 0)
            let caption = CGRect(x: r.minX, y: captionY, width: r.width, height: 32)
            add(0, CompareItem.caption.rawValue, caption, original ? 1 : 0)
            if original {
                add(16, CompareItem.button.rawValue,
                    CGRect(x: r.midX + 59, y: captionY + 4, width: 78, height: 24))
            }
        }
        if solo {
            photo(pane, original: false)
        } else {
            photo(pane, original: true)
            photo(pane.offsetBy(dx: w / 2 - margin / 2, dy: 0), original: false)
            ruleAt(detailsTop)
            add(0, CompareItem.details.rawValue, CGRect(x: 0, y: detailsTop, width: w, height: 80))
            let arrowsY = detailsTop + 23
            add(7, 1, CGRect(x: w - 150, y: arrowsY, width: 32, height: 34))
            add(8, 1, CGRect(x: w - 48, y: arrowsY, width: 32, height: 34))

            bar(detailsBottom, stripHeight, raised: true)
            ruleAt(detailsBottom)
            for t in filmstrip {
                let r = t.rect
                add(t.id, t.kind, CGRect(x: r.minX, y: detailsBottom + (stripHeight - r.height) / 2,
                                        width: r.width, height: r.height), t.value)
            }
        }
        bar(footer, h - footer, raised: true)
        ruleAt(footer)
        add(0, CompareItem.shortcuts.rawValue, CGRect(x: 0, y: footer, width: w, height: h - footer))
        return result
    }

    func paintCompareItem(_ t: iris_Item, hot: Bool) {
        guard let kind = CompareItem(rawValue: t.kind) else { return }
        let r = t.rect
        switch kind {
        case .controls: box(r, canvas, 8, edge: color(0x2c2d30))
        case .button: compareButton(t, hot: hot && canUse(t.id))
        case .photo: comparePicture(r, original: t.value == 1)
        case .caption: compareCaption(r, original: t.value == 1)
        case .details: compareDetails(r)
        case .shortcuts:
            let keys = focus
                ? "← →  Browse      Space  Original      F  Compare      G  Grid      V  Edit"
                : "← →  Browse      Space  Original      O  Outline      F  Solo      G  Grid      V  Edit"
            label(batchProgress ?? keys, r, 11.5, batchProgress == nil ? muted : Palette.current.secondary,
                  .medium, .center)
        }
    }

    private func compareButton(_ t: iris_Item, hot: Bool) {
        let r = t.rect
        let enabled = canUse(t.id)
        let selected = t.id == 15 || (t.id == 16 && compareOutline)
        let shade = selected && enabled ? Palette.current.secondary : hot ? ink : enabled ? muted : dim
        if t.id == 17 {
            box(r, hot ? raised : .clear, 7, edge: rule)
            label("Save All…", r, 12.5, shade, .semibold, .center)
            return
        }
        if selected && t.id == 15 { box(r, Palette.current.active, 6) }
        if hot && (!selected || t.id == 16) { box(r, raised, 6) }
        let entry: (icon: String, title: String, inset: CGFloat)
        switch t.id {
        case 10: entry = ("crop", "Crop", 12)
        case 11: entry = ("slider.horizontal.3", "Adjust", 12)
        case 15: entry = ("rectangle.split.2x1", "Compare", 12)
        case 16: entry = ("viewfinder", "Outline", 8)
        case 18: entry = ("square.grid.2x2", "Grid", 12)
        default: return
        }
        symbol(entry.icon, CGPoint(x: r.minX + entry.inset + 6, y: r.midY), t.id == 16 ? 12 : 13, shade)
        label(entry.title, r.left(entry.inset + 18), t.id == 16 ? 11.5 : 12.5, shade, .semibold)
    }

    private func comparePicture(_ area: CGRect, original: Bool) {
        guard let doc = draft, let preview else {
            label(problem ?? "Opening…", area.insetBy(dx: 12, dy: 0), 14, muted, .medium, .center)
            return
        }
        let r = doc.revision
        let raw = original || before
        let image = raw || r.edit.tone == Tone() ? preview : rendered
        guard let image, raw || r.edit.tone == Tone() || displayedTone == r.edit.tone else {
            label("Rendering adjustments…", area, 14, muted, .medium, .center)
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
        let title = raw ? "BEFORE" : "AFTER"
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
        label(text, rCaption, 11.5, raw ? muted : Palette.current.secondary, .semibold, .center, mono: true)
    }

    private func compareDetails(_ r: CGRect) {
        let doc = draft
        let leftWidth = min(234.0, r.width * 0.23)
        let left = CGRect(x: 24, y: r.minY + 16, width: leftWidth, height: 24)
        let name = current?.lastPathComponent ?? ""
        let picked = doc?.review?.pick == true
        if picked { symbol("star.fill", CGPoint(x: left.minX + 6, y: left.midY), 11, Palette.current.accent) }
        label(name, left.left(picked ? 18 : 0), 13, ink, .semibold, mono: true)
        if let doc {
            label(compareSaveStatus(doc), left.offsetBy(dx: 0, dy: 22), 11.5,
                  doc.dirty ? Palette.current.secondary : muted, .medium)
        }
        let note = doc?.review?.reason ?? ""
        let noteRect = CGRect(x: left.maxX + 18, y: r.minY + 10, width: r.width - left.maxX - 184, height: 60)
        if !note.isEmpty { drawReviewReason(note, in: noteRect) }
        label("\(index + 1) / \(files.count)", CGRect(x: r.maxX - 119, y: r.minY, width: 72, height: r.height),
              12.5, ink, .medium, .center, mono: true)
    }

    private func compareSaveStatus(_ doc: Draft) -> String {
        guard doc.dirty else {
            guard doc.record.edit != nil else { return "Original JPEG" }
            return doc.record.lossless ? "Saved losslessly" : "Saved · JPEG 98"
        }
        var revision = doc.revision
        switch iris_save_plan(&revision, Double(doc.grid?.width ?? 0), Double(doc.grid?.height ?? 0)) {
        case 0: return "Unsaved · Restore original"
        case 1: return "Unsaved · Lossless eligible"
        default: return "Unsaved · JPEG 98"
        }
    }

    private func drawReviewReason(_ reason: String, in rect: CGRect) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        paragraph.lineBreakMode = .byWordWrapping
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
        let text = reason as NSString
        let preferredSize = bounds.width < 1100 ? 18.0 : 20.0
        var descriptor = NSFont.systemFont(ofSize: preferredSize).fontDescriptor
        if let serif = descriptor.withDesign(.serif) { descriptor = serif }
        var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: ink, .paragraphStyle: paragraph]
        var height = rect.height
        for size in stride(from: preferredSize, through: 14, by: -1) {
            attrs[.font] = NSFont(descriptor: descriptor, size: size) ?? NSFont.systemFont(ofSize: size)
            height = ceil(text.boundingRect(with: CGSize(width: rect.width, height: .greatestFiniteMagnitude),
                                            options: options, attributes: attrs).height)
            if height <= rect.height { break }
        }
        let heightToDraw = min(rect.height, height)
        text.draw(with: CGRect(x: rect.minX, y: rect.midY - heightToDraw / 2, width: rect.width, height: heightToDraw),
                  options: options, attributes: attrs)
    }
}
