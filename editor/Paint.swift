import AppKit

func color(_ rgb: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(
        srgbRed: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
        blue: Double(rgb & 255) / 255, alpha: alpha)
}
private var accent: NSColor { Palette.current.accent }
let ink = color(0xf3f2ed)
let muted = color(0xaaa9ad)
let canvas = color(0x111214)
let body = color(0x1d1e21)
let raised = color(0x292b2e)
let rule = color(0x35363a)
let dim = color(0x81838a)
private var active: NSColor { Palette.current.active }

func box(_ rect: CGRect, _ fill: NSColor, _ radius: Double = 0, edge: NSColor? = nil, width: Double = 1) {
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    fill.setFill()
    path.fill()
    if let edge {
        edge.setStroke()
        path.lineWidth = width
        path.stroke()
    }
}

private func line(_ a: CGPoint, _ b: CGPoint, _ tint: NSColor, _ width: Double = 1) {
    let path = NSBezierPath()
    path.move(to: a)
    path.line(to: b)
    path.lineWidth = width
    tint.setStroke()
    path.stroke()
}

private struct LabelStyle: Hashable {
    let size: Double
    let weight: Double
    let alignment: NSTextAlignment
    let mono: Bool
}

private var labelStyles: [LabelStyle: (NSFont, NSParagraphStyle)] = [:]

func label(
    _ text: String, _ rect: CGRect, _ size: Double = 13, _ tint: NSColor = ink,
    _ weight: NSFont.Weight = .regular, _ alignment: NSTextAlignment = .left, mono: Bool = false
) {
    let key = LabelStyle(size: size, weight: weight.rawValue, alignment: alignment, mono: mono)
    let font: NSFont
    let style: NSParagraphStyle
    if let cached = labelStyles[key] {
        (font, style) = cached
    } else {
        font =
            mono
            ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        style = paragraph
        labelStyles[key] = (font, style)
    }
    let attr: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: tint, .paragraphStyle: style]
    let height = ceil((text as NSString).size(withAttributes: attr).height)
    (text as NSString).draw(
        in: CGRect(x: rect.minX, y: floor(rect.midY - height / 2), width: max(0, rect.width), height: height + 2),
        withAttributes: attr)
}

private struct SymbolStyle: Hashable {
    let name: String
    let size: Double
    let tint: NSColor
}

// Retain only the finite set of SF Symbol styles used by the current palette.
private var symbols: [SymbolStyle: NSImage] = [:]

func clearStyledSymbols() {
    symbols.removeAll(keepingCapacity: true)
}

func symbol(_ name: String, _ center: CGPoint, _ size: Double = 15, _ tint: NSColor = ink) {
    let key = SymbolStyle(name: name, size: size, tint: tint)
    let image: NSImage
    if let cached = symbols[key] {
        image = cached
    } else {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            .applying(.init(paletteColors: [tint]))
        guard
            let configured = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
        else { return }
        image = configured
        symbols[key] = image
    }
    let rect = CGRect(
        x: center.x - image.size.width / 2, y: center.y - image.size.height / 2,
        width: image.size.width, height: image.size.height)
    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
    func left(_ amount: Double) -> CGRect {
        CGRect(x: minX + amount, y: minY, width: width - amount, height: height)
    }
    func right(_ amount: Double) -> CGRect { CGRect(x: minX, y: minY, width: width - amount, height: height) }
}

func drawImage(
    _ image: CGImage, in rect: CGRect, using c: CGContext = NSGraphicsContext.current!.cgContext
) {
    c.saveGState()
    c.translateBy(x: rect.minX, y: rect.maxY)
    c.scaleBy(x: 1, y: -1)
    c.interpolationQuality = .medium
    c.draw(image, in: CGRect(origin: .zero, size: rect.size))
    c.restoreGState()
}

// The crop frame moves independently of the photo underneath it. Retain one
// display-sized, color-matched raster only after the same placement repeats.
final class CropBackdrop {
    private struct Key: Equatable {
        let area: CGRect
        let transform: CGAffineTransform
        let center: CGPoint
        let size: CGSize
        let angle: CGFloat
        let color: CGColorSpace
    }
    private var source: CGImage?
    private var key: Key?
    private var surface: CGImage?

    func clear() {
        key = nil
        source = nil
        surface = nil
    }

    func draw(
        _ image: CGImage, into c: CGContext, area: CGRect, center: CGPoint, size: CGSize, angle: CGFloat,
        cache: Bool
    ) {
        func render(_ target: CGContext) {
            target.saveGState()
            target.translateBy(x: center.x, y: center.y)
            target.rotate(by: angle)
            drawImage(
                image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height),
                using: target)
            target.restoreGState()
        }
        guard cache else {
            render(c)
            return
        }
        let pixels = area.applying(c.ctm).standardized.integral
        guard let color = c.colorSpace, color.model == .rgb, c.bitsPerComponent == 8, c.ctm.b == 0, c.ctm.c == 0,
            pixels.width > 0, pixels.height > 0, pixels.width * pixels.height <= 8_000_000
        else {
            clear()
            render(c)
            return
        }
        let next = Key(area: area, transform: c.ctm, center: center, size: size, angle: angle, color: color)
        if source !== image || key != next {
            source = image
            key = next
            surface = nil
            render(c)
            return
        }
        if surface == nil,
            let buffer = CGContext(
                data: nil, width: Int(pixels.width), height: Int(pixels.height),
                bitsPerComponent: 8, bytesPerRow: 0, space: color,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | (c.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue))
        {
            buffer.translateBy(x: -pixels.minX, y: -pixels.minY)
            buffer.concatenate(c.ctm)
            render(buffer)
            surface = buffer.makeImage()
        }
        guard let surface else {
            render(c)
            return
        }
        c.saveGState()
        c.concatenate(c.ctm.inverted())
        c.interpolationQuality = .none
        c.draw(surface, in: pixels)
        c.restoreGState()
    }
}

func makeHistogram(_ image: CGImage, recipe r: iris_Recipe) -> [Double] {
    var bytes = [UInt8](repeating: 0, count: 256 * 192 * 4)
    var values = [Double](repeating: 0, count: 384)
    bytes.withUnsafeMutableBytes { p in
        let context = CGContext(
            data: p.baseAddress, width: 256, height: 192, bitsPerComponent: 8, bytesPerRow: 1024,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .low
        // Downsample the portion inside the crop, using Core Graphics' y-up coordinates.
        context?.scaleBy(x: 256 / r.w, y: 192 / r.h)
        context?.translateBy(x: r.iw / 2 - r.x, y: r.y + r.h - r.ih / 2)
        context?.rotate(by: -r.angle * .pi / 180)
        context?.draw(image, in: CGRect(x: -r.iw / 2, y: -r.ih / 2, width: r.iw, height: r.ih))
    }
    iris_histogram(bytes, bytes.count, &values, values.count)
    return values
}

private func chart(_ data: [Double], _ rect: CGRect) {
    box(rect, canvas, 6)
    guard data.count == 384 else { return }
    let r = rect.insetBy(dx: 4, dy: 5)
    for step in 1...3 {
        let x = r.minX + r.width * Double(step) / 4
        line(CGPoint(x: x, y: r.minY), CGPoint(x: x, y: r.maxY), rule)
    }
    let context = NSGraphicsContext.current!.cgContext
    context.saveGState()
    context.setBlendMode(.screen)
    for (channel, rgb) in [0xff5d46, 0x5cdc86, 0x428aff].enumerated() {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: r.minX, y: r.maxY))
        for i in 0..<128 {
            path.line(
                to: CGPoint(
                    x: r.minX + r.width * Double(i) / 127,
                    y: r.maxY - data[channel * 128 + i] * r.height))
        }
        path.line(to: CGPoint(x: r.maxX, y: r.maxY))
        path.close()
        color(rgb, 0.52).setFill()
        path.fill()
        color(rgb, 0.83).setStroke()
        path.lineWidth = 0.8
        path.stroke()
    }
    context.restoreGState()
}

private func guides(_ r: CGRect, _ grid: Int32, small: Bool = false, selected: Bool = false) {
    let parts: [Double]
    switch grid {
    case 0: parts = [1 / 3, 2 / 3]
    case 1: parts = [0.382, 0.618]
    case 2:
        let n = small ? 5 : 8
        parts = (1..<n).map { Double($0) / Double(n) }
    default: parts = []
    }
    let shade = small ? (selected ? accent : muted) : color(0xffffff, grid == 2 ? 0.49 : 0.76)
    for v in parts {
        let x = r.minX + r.width * v
        let y = r.minY + r.height * v
        line(CGPoint(x: x, y: r.minY), CGPoint(x: x, y: r.maxY), shade, small ? 0.7 : 0.8)
        line(CGPoint(x: r.minX, y: y), CGPoint(x: r.maxX, y: y), shade, small ? 0.7 : 0.8)
    }
    if small { box(r, .clear, 1, edge: shade) }
}

private func frameMarks(_ rect: CGRect) {
    let length = min(18, min(rect.width, rect.height) * 0.18)
    let context = NSGraphicsContext.current!.cgContext
    context.saveGState()
    context.setShadow(offset: .zero, blur: 2, color: NSColor.black.cgColor)
    // Giving the whole rectangle a shadow rasterizes a photo-sized blur
    // buffer every drag event. Each edge only needs a narrow strip.
    let edge = color(0xffffff, 0.92)
    for x in [rect.minX, rect.maxX] {
        line(CGPoint(x: x, y: rect.minY), CGPoint(x: x, y: rect.maxY), edge)
    }
    for y in [rect.minY, rect.maxY] {
        line(CGPoint(x: rect.minX, y: y), CGPoint(x: rect.maxX, y: y), edge)
    }
    for dx in [-1.0, 1.0] {
        let x = rect.midX + dx * rect.width / 2
        line(CGPoint(x: x, y: rect.midY - length / 2), CGPoint(x: x, y: rect.midY + length / 2), .white, 3.5)
        let y = rect.midY + dx * rect.height / 2
        line(CGPoint(x: rect.midX - length / 2, y: y), CGPoint(x: rect.midX + length / 2, y: y), .white, 3.5)
        for dy in [-1.0, 1.0] {
            let yy = rect.midY + dy * rect.height / 2
            let path = NSBezierPath()
            path.move(to: CGPoint(x: x - dx * length, y: yy))
            path.line(to: CGPoint(x: x, y: yy))
            path.line(to: CGPoint(x: x, y: yy - dy * length))
            path.lineWidth = 3.5
            NSColor.white.setStroke()
            path.stroke()
        }
    }
    context.restoreGState()
}

// AppKit keeps an unretained owner until the tooltip timer fires. Use the
// view itself as the owner across every draw and filmstrip page change.
extension Editor: NSViewToolTipOwner {
    func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        toolTips[tag] ?? ""
    }

    func layoutItems() {
        let s = iris_Screen(
            width: bounds.width, height: bounds.height, mode: mode, grid: grid,
            count: Int32(files.count), index: Int32(index), first: first,
            focus: comparing ? (focus ? 3 : 2) : (focus ? 1 : 0))
        if let a = scene, a.width == s.width, a.height == s.height, a.mode == mode, a.grid == grid,
            a.count == s.count, a.index == s.index, a.first == s.first, a.focus == s.focus
        {
            return
        }
        var buffer = [iris_Item](repeating: iris_Item(), count: 256)
        var native = s
        if comparing { native.focus = 0 }
        let n = iris_layout(&native, &buffer, buffer.count)
        let editorItems = Array(buffer.prefix(Int(n)))
        items = comparing && !files.isEmpty
            ? compareItems(s, filmstrip: editorItems.filter { $0.kind == 10 }) : editorItems
        scene = s
        removeAllToolTips()
        toolTips.removeAll(keepingCapacity: true)
        for t in items {
            if let text = hint(t.id) {
                let tag = addToolTip(t.rect, owner: self, userData: nil)
                toolTips[tag] = text
            }
        }
    }

    func paint(_ dirty: CGRect) {
        layoutItems()
        for t in items where dirty.intersects(t.rect.insetBy(dx: -5, dy: -5)) {
            let r = t.rect
            let hot = hover == t.id
            switch t.kind {
            case 0: box(r, t.value == 0 ? canvas : body)
            case 1: button(t, hot: hot)
            case 2: title(t)
            case 3: box(r, rule)
            case 4: picture(t)
            case 5:
                let on = t.id == 10 + mode
                let shade = on || hot ? ink : muted
                symbol(
                    t.id == 10 ? "crop" : "slider.horizontal.3", CGPoint(x: r.midX - 28, y: r.midY), 14,
                    on ? Palette.current.secondary : shade)
                label(t.id == 10 ? "Crop" : "Adjust", r.left(21), 13.5, shade, .semibold, .center)
                if on { box(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 2), accent) }
            case 6, 8:
                let ratio = t.kind == 6
                let selected = Int32(t.value) == (ratio ? (draft?.revision.lock ?? 0) : grid)
                box(r, selected ? active : hot ? rule : raised, 6, edge: selected ? accent : color(0x3c3e42))
                if ratio {
                    let names =
                        draft?.revision.flip == 1
                        ? ["Free", "Original", "1:1", "2:3", "5:4", "9:16"]
                        : ["Free", "Original", "1:1", "3:2", "4:5", "16:9"]
                    label(names[Int(t.value)], r, 12.5, selected ? Palette.current.secondary : ink,
                          .medium, .center, mono: true)
                } else {
                    guides(
                        CGRect(x: r.midX - 11, y: r.midY - 8, width: 22, height: 16), Int32(t.value), small: true,
                        selected: selected)
                }
            case 7: dial(r, angle: draft?.revision.number(30) ?? 0)
            case 9: slider(t, hot: hot)
            case 10: frame(t, hot: hot)
            case 11: chart(histogram, r)
            case 12: status(r)
            default: paintCompareItem(t, hot: hot)
            }
        }
        if let notice {
            let w = min(460, Double(notice.count) * 7.5 + 38)
            let rect = CGRect(x: (bounds.width - w) / 2, y: 74, width: w, height: 36)
            guard dirty.intersects(rect.insetBy(dx: -1, dy: -1)) else { return }
            box(rect, color(0x18191b, 0.97), 18, edge: rule)
            label(notice, rect, 13, ink, .medium, .center)
        }
    }

    private func picture(_ area: iris_Item) {
        let a = area.rect
        guard let doc = draft, let image = before ? preview : (rendered ?? preview) else {
            if problem == nil, let url = current, let thumb = thumbs.object(forKey: url as NSURL) {
                let ratio = min((a.width - 64) / Double(thumb.width), (a.height - 64) / Double(thumb.height))
                let w = Double(thumb.width) * ratio
                let h = Double(thumb.height) * ratio
                drawImage(thumb, in: CGRect(x: a.midX - w / 2, y: a.midY - h / 2, width: w, height: h))
            } else {
                label(problem ?? "Opening…", a.insetBy(dx: 20, dy: 0), 14, muted, .medium, .center)
            }
            return
        }
        var r = doc.revision
        var t = area
        let cropping = mode == 0 && !before && !focus && zoom == nil
        var p = iris_project(&r, &t, before ? 2 : cropping ? 0 : 1)
        if let anchor = zoom, !before {
            p.x = a.midX - anchor.x * p.scale * 2.5
            p.y = a.midY - anchor.y * p.scale * 2.5
            p.scale *= 2.5
        }
        let crop = CGRect(
            x: p.x + r.x * p.scale, y: p.y + r.y * p.scale, width: r.w * p.scale, height: r.h * p.scale)
        let c = NSGraphicsContext.current!.cgContext
        c.saveGState()
        c.clip(to: a)
        if !cropping && !before { c.clip(to: crop) }
        let size = CGSize(width: r.iw * p.scale, height: r.ih * p.scale)
        backdrop.draw(
            image, into: c, area: a, center: CGPoint(x: p.x + size.width / 2, y: p.y + size.height / 2),
            size: size, angle: before ? 0 : r.angle * .pi / 180, cache: cropping)
        if cropping {
            let mask = NSBezierPath(rect: a)
            mask.appendRect(crop)
            mask.windingRule = .evenOdd
            color(0x08090b, 0.65).setFill()
            mask.fill()
            c.saveGState()
            c.setShadow(offset: .zero, blur: 1.3, color: NSColor.black.cgColor)
            guides(crop, drag?.item.id == 30 ? 2 : grid)
            c.restoreGState()
            frameMarks(crop)
            if horizon, let d = drag, d.item.id == 80 {
                line(d.start, d.end, .black, 3)
                line(d.start, d.end, accent, 1.7)
                for pt in [d.start, d.end] {
                    box(CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8), accent, 4, edge: .white)
                }
            }
        }
        c.restoreGState()
        if before || horizon || zoom != nil {
            let text = before ? "Original" : horizon ? "Trace a horizon or vertical edge" : "2.5× preview"
            let w = Double(text.count) * 7 + 34
            let badge = CGRect(x: a.midX - w / 2, y: a.minY + 9, width: w, height: 26)
            box(badge, color(0x0f1011, 0.92), 13, edge: rule)
            label(text, badge, 12, ink, .medium, .center)
        }
    }

    private func title(_ t: iris_Item) {
        let r = t.rect
        switch Int(t.value) {
        case 0:
            drawKomaMark(in: CGRect(x: r.minX + 3, y: r.midY - 11, width: 22, height: 22), accent: accent)
            label("Koma", r.left(33), 20, ink, .bold)
        case 1: label("Aspect ratio", r, 14, ink, .semibold)
        case 2:
            label("Straighten", r, 14, ink, .semibold)
            let angle = draft?.revision.number(30) ?? 0
            label(
                String(format: angle == 0 ? "%.1f°" : "%+.1f°", angle), r, 14, angle == 0 ? muted : accent,
                .medium, .right, mono: true)
        case 3:
            label("Guides", r, 14, ink, .semibold)
            label(["Thirds", "Golden ratio", "Fine grid", "Off"][Int(grid)], r, 12, muted, .regular, .right)
        case 4:
            label(current?.lastPathComponent ?? "", r.offsetBy(dx: 0, dy: -8), 13.5, ink, .semibold, .center)
            label(
                "\(index+1)  /  \(files.count)", r.offsetBy(dx: 0, dy: 10), 11.5, muted, .medium, .center,
                mono: true)
        case 6:
            drawKomaMark(in: CGRect(x: r.midX - 22, y: r.minY - 10, width: 44, height: 44), accent: accent)
            label("Open a shoot", r.offsetBy(dx: 0, dy: 12), 26, ink, .semibold, .center)
            label(
                "Drop a folder or JPEG here to start editing.", r.offsetBy(dx: 0, dy: 45), 14, muted, .regular,
                .center)
        default: break
        }
    }

    private func button(_ t: iris_Item, hot: Bool) {
        let r = t.rect
        let enabled = canUse(t.id)
        if hot && enabled { box(r, rule, 7) }
        let tint = !enabled ? color(0x65666a) : hot ? ink : muted
        switch t.id {
        case 1:
            if t.value == 1 {
                box(r, hot ? Palette.current.hover : accent, 8)
                label("Choose folder", r, 14, Palette.current.onAccent, .semibold, .center)
            } else {
                symbol("folder", CGPoint(x: r.minX + 15, y: r.midY), 15, muted)
                if r.width >= 138 {
                    label(folder?.lastPathComponent ?? "Open folder", r.left(34).right(24), 13, ink, .medium)
                }
                symbol("chevron.down", CGPoint(x: r.maxX - 12, y: r.midY), 10, muted)
            }
        case 2, 3, 4, 5, 7, 8, 12:
            let name: [Int32: String] = [
                2: "arrow.uturn.backward", 3: "arrow.uturn.forward", 4: "eye",
                5: focus ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                7: "chevron.left", 8: "chevron.right", 12: "arrow.left.arrow.right",
            ]
            symbol(name[t.id]!, r.center, t.id == 12 ? 13 : 16, t.id == 4 && before ? accent : tint)
        case 6:
            let isSaved = draft?.record.edit != nil && draft?.dirty == false
            let text = saving ? "Saving…" : isSaved ? "Saved" : "Save edit"
            box(r, enabled ? (hot ? Palette.current.hover : accent) : raised, 7)
            let fg = enabled ? Palette.current.onAccent : muted
            label(text, r.right(saving ? 0 : 24), 13, fg, .semibold, .center)
            if !saving {
                label(isSaved ? "✓" : "⌘S", r.left(77), 11.5, fg.withAlphaComponent(0.8), .medium)
            }
        case 15:
            symbol("rectangle.split.2x1", CGPoint(x: r.minX + 12, y: r.midY), 13, tint)
            label("Compare", r.left(24), 12, tint, .semibold)
        case 13:
            symbol("arrow.counterclockwise", CGPoint(x: r.minX + 13, y: r.midY), 12, tint)
            label(mode == 0 ? "Reset crop" : "Reset color", r.left(26), 12.5, tint, .medium)
        case 14:
            label("Restore original", r.right(6), 12.5, tint, .medium, .right)
        case 32, 33:
            box(r, hot ? rule : raised, 6, edge: color(0x414248))
            symbol(t.id == 32 ? "rotate.left" : "rotate.right", r.center, 14, ink)
        case 31:
            box(r, horizon ? active : hot ? rule : raised, 6, edge: horizon ? accent : color(0x414248))
            let fg = horizon ? Palette.current.secondary : ink
            symbol("level", CGPoint(x: r.midX - 51, y: r.midY), 15, fg)
            label(horizon ? "Cancel line" : "Draw horizon", r.left(20), 13, fg, .medium, .center)
        default: break
        }
    }

    private func status(_ r: CGRect) {
        guard let doc = draft else { return }
        let v = doc.revision
        let raw = before ? iris_Recipe(doc.info, nil) : v
        let size = "\(Int(raw.w.rounded())) × \(Int(raw.h.rounded()))"
        let left = [doc.info.camera, doc.info.exposure].filter { !$0.isEmpty }.joined(separator: "    ·    ")
        label(
            left.isEmpty ? "JPEG" : left,
            r.right(left.count < 52 && r.width > 820 && !before ? r.width / 2 + 90 : 293), 11.5, muted, .medium,
            mono: true)
        label(size, r, 11.5, ink, .medium, .right, mono: true)
        var state = doc.record.edit != nil && !before ? "Original kept" : "Original"
        if doc.dirty && !before {
            var next = v
            let plan = iris_save_plan(&next, Double(doc.grid?.width ?? 0), Double(doc.grid?.height ?? 0))
            switch plan {
            case 0: state = "Restore original"
            case 1: state = "Unsaved  ·  Lossless eligible"
            default: state = "Unsaved  ·  JPEG 98"
            }
        }
        label(batchProgress ?? state, r.right(118), 11.5, doc.dirty && !before ? accent : muted, .medium, .right)
        if left.count < 52 && r.width > 820 && !before && batchProgress == nil {
            let prompt = focus ? "F   Back to edit" : horizon ? "Esc   Cancel" : "Hold Space for original"
            label(prompt, r, 11.5, dim, .regular, .center)
        }
    }

    private func frame(_ t: iris_Item, hot: Bool) {
        let i = Int(t.value)
        let r = t.rect
        let url = files[i]
        let selected = i == index
        let context = NSGraphicsContext.current!.cgContext
        context.saveGState()
        NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).addClip()
        box(r, comparing ? color(0x151619) : raised)
        if let img = thumbnail(url) {
            let xScale = r.width / Double(img.width)
            let yScale = r.height / Double(img.height)
            let z = comparing ? min(xScale, yScale) : max(xScale, yScale)
            let w = Double(img.width) * z
            let h = Double(img.height) * z
            drawImage(img, in: CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h))
            if !selected && !hot { box(r, color(0, 0.16)) }
        }
        context.restoreGState()
        if selected || hot {
            box(r.insetBy(dx: -2.5, dy: -2.5), .clear, 6, edge: selected ? accent : muted, width: selected ? 2 : 1)
        }
        if drafts[url]?.dirty == true || recordsWithEdits.contains(url) {
            let dot = CGRect(x: r.maxX - 15, y: r.minY + 5, width: 10, height: 10)
            box(dot, drafts[url]?.dirty == true ? accent : .white, 5, edge: canvas)
        }
        if comparing && isPick(url) {
            let badge = CGRect(x: r.minX + 4, y: r.maxY - 19, width: 16, height: 16)
            box(badge, color(0x111214, 0.88), 4)
            symbol("star.fill", badge.center, 8, accent)
        }
    }

    private func dial(_ rect: CGRect, angle: Double) {
        let c = NSGraphicsContext.current!.cgContext
        c.saveGState()
        c.clip(to: rect)
        let top = rect.minY + 10
        let pitch = rect.width / 25
        for i in -45...45 {
            let x = rect.midX + (Double(i) - angle) * pitch
            guard x >= rect.minX - 12 && x <= rect.maxX + 12 else { continue }
            let major = i % 5 == 0
            let length = (rect.height - 22) * (major ? 0.58 : 0.29)
            let alpha = min(1, max(0.14, (rect.width / 2 - abs(x - rect.midX)) / 20))
            line(
                CGPoint(x: x, y: top), CGPoint(x: x, y: top + length),
                (major ? muted : dim).withAlphaComponent(alpha))
            if major {
                let text = i > 0 ? "+\(i)" : "\(i)"
                label(
                    text, CGRect(x: x - 16, y: rect.maxY - 18, width: 32, height: 15), 10.5,
                    muted.withAlphaComponent(alpha), .medium, .center, mono: true)
            }
        }
        box(CGRect(x: rect.midX - 1, y: top - 5, width: 2, height: rect.height - 22), accent, 1)
        box(CGRect(x: rect.midX - 3, y: top - 7, width: 6, height: 6), accent, 3)
        c.restoreGState()
    }

    private func slider(_ t: iris_Item, hot: Bool) {
        let r = t.rect
        let n = draft?.revision.number(t.id) ?? 0
        let title = ["Exposure", "Contrast", "Highlights", "Shadows", "Warmth", "Saturation"][Int(t.value)]
        let value = n == 0 ? "0" : String(format: t.id == 50 ? "%+.2f" : "%+.0f", n)
        let text = CGRect(x: r.minX, y: r.minY + r.height * 0.08, width: r.width, height: 19)
        label(title, text, 13, ink, .medium)
        label(value, text, 12.5, n == 0 ? muted : accent, .medium, .right, mono: true)
        let y = r.minY + r.height * 0.70
        let x = r.midX + (r.width / 2 - 5) * n / (t.id == 50 ? 2 : 100)
        if t.id == 54 {
            NSGradient(colors: [color(0x638fdb), dim, color(0xf7b04c)])?.draw(
                in: CGRect(x: r.minX + 5, y: y - 1.5, width: r.width - 10, height: 3), angle: 0)
        } else {
            box(CGRect(x: r.minX + 5, y: y - 1.5, width: r.width - 10, height: 3), color(0x494b51), 1.5)
            box(CGRect(x: min(x, r.midX), y: y - 1.5, width: abs(x - r.midX), height: 3), accent, 1.5)
        }
        box(CGRect(x: r.midX - 0.5, y: y - 4, width: 1, height: 8), muted)
        let radius = hot ? 6.5 : 5.5
        box(CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2), ink, radius, edge: body)
    }
}
