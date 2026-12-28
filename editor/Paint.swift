import AppKit

func color(_ rgb: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(
        srgbRed: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
        blue: Double(rgb & 255) / 255, alpha: alpha)
}
private var accent: NSColor { Palette.current.accent }
let ink = color(0xececec)
let muted = color(0xb6b6b6)
let canvas = color(0x191919)
let body = color(0x292929)
let raised = color(0x373737)
let rule = color(0x3a3a3a)
let dim = color(0x9d9d9d)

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

// Blood defines the visual vocabulary. AppKit resolves those roles into the
// active palette and rasterizes Inter at the window's actual backing scale.
enum TypeRole: Int32 { case caption, label, control, heading, review, brand, title }
enum Component: Int32 { case quiet, button, primary, segment, track, field, thumbnail }

private struct LabelStyle: Hashable {
    let role: TypeRole
    let alignment: NSTextAlignment
    let mono: Bool
}

private struct Typeset {
    let attributes: [NSAttributedString.Key: Any]
    let height: CGFloat
}

private var typeset: [LabelStyle: Typeset] = [:]

private let inter: CGFont? = {
    guard let url = Bundle.main.url(forResource: "InterVariable", withExtension: "ttf"),
          let file = CGDataProvider(url: url as CFURL) else { return nil }
    return CGFont(file)
}()

private var fonts: [LabelStyle: NSFont] = [:]

func uiFont(_ role: TypeRole, digits: Bool = false) -> NSFont {
    let key = LabelStyle(role: role, alignment: .left, mono: digits)
    if let cached = fonts[key] { return cached }
    let font = makeFont(role, digits: digits)
    fonts[key] = font
    return font
}

private func makeFont(_ role: TypeRole, digits: Bool) -> NSFont {
    let face = iris_face(role.rawValue)
    guard let inter else {
        return digits ? .monospacedDigitSystemFont(ofSize: face.size, weight: .regular)
                      : .systemFont(ofSize: face.size, weight: .regular)
    }
    let variation: [NSNumber: NSNumber] = [0x77676874: NSNumber(value: face.weight), 0x6f70737a: 14]
    var attributes: [CFString: Any] = [kCTFontVariationAttribute: variation]
    if digits {
        attributes[kCTFontFeatureSettingsAttribute] = [[
            kCTFontFeatureTypeIdentifierKey: kNumberSpacingType,
            kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector,
        ]]
    }
    let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
    return CTFontCreateWithGraphicsFont(inter, face.size, nil, descriptor) as NSFont
}

func textLabel(_ text: String, _ rect: CGRect, _ role: TypeRole = .control,
               _ tint: NSColor = ink, _ alignment: NSTextAlignment = .left, mono: Bool = false) {
    guard !text.isEmpty, rect.width > 0 else { return }
    let key = LabelStyle(role: role, alignment: alignment, mono: mono)
    let metrics: Typeset
    if let cached = typeset[key] {
        metrics = cached
    } else {
        let font = uiFont(role, digits: mono)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .paragraphStyle: paragraph, .kern: iris_face(role.rawValue).tracking
        ]
        metrics = Typeset(attributes: attrs, height: ceil(("Hg" as NSString).size(withAttributes: attrs).height))
        typeset[key] = metrics
    }
    var attrs = metrics.attributes
    attrs[.foregroundColor] = tint
    let y = (rect.midY - metrics.height * 0.5).rounded(.down)
    (text as NSString).draw(in: CGRect(x: rect.minX, y: y, width: rect.width, height: metrics.height + 2),
                            withAttributes: attrs)
}

private let neutral: [NSColor] = [
    .clear, ink, muted, color(0x868686), raised, color(0x434343), color(0x414141), color(0x303030),
    color(0x464646), color(0x555555),
]

private let elevation = color(0, 0.24)
private let track = color(0x333333)
private let choiceEdge = color(0x727272)
private let selectedHover = color(0x505050)

private func tint(_ id: Int32) -> NSColor {
    switch id {
    case 10: return Palette.current.accent
    case 11: return Palette.current.onAccent
    case 12: return Palette.current.hover
    case 13: return track
    case 14: return Palette.current.secondary
    case 15: return choiceEdge
    case 16: return selectedHover
    default: return neutral[Int(id)]
    }
}

@discardableResult
func surface(_ rect: CGRect, _ kind: Component, enabled: Bool = true, selected: Bool = false,
             hot: Bool = false, down: Bool = false) -> NSColor {
    let style = iris_surface(kind.rawValue, enabled, selected, hot, down)
    if style.fill != 0 || style.border != 0 {
        let offset = style.border == 0 ? 0 : style.stroke / 2
        if style.lift > 0 {
            box(rect.offsetBy(dx: 0, dy: style.lift), elevation, style.radius)
        }
        box(rect.insetBy(dx: offset, dy: offset), tint(style.fill), style.radius,
            edge: style.border == 0 ? nil : tint(style.border), width: style.stroke)
    }
    return tint(style.text)
}

// Only fixed control text enters this cache. File names and counts vary
// with the shoot and must never accumulate here.
private struct ControlLabel: Hashable {
    let title: String
    let role: TypeRole
}
private var labelWidths = [ControlLabel: CGFloat]()

func chromeWidth(_ title: String, _ role: TypeRole = .control) -> CGFloat {
    ceil((title as NSString).size(withAttributes: [.font: uiFont(role),
        .kern: iris_face(role.rawValue).tracking]).width)
}

private func labelWidth(_ title: String, _ role: TypeRole) -> CGFloat {
    let key = ControlLabel(title: title, role: role)
    if let cached = labelWidths[key] { return cached }
    let width = chromeWidth(title, role)
    labelWidths[key] = width
    return width
}

// A button has one group of content, with symmetric padding. Hover, press
// and selection affect only the surface, never the label measurement.
func iconTitle(_ icon: String?, _ title: String, _ rect: CGRect, _ shade: NSColor,
               compact: Bool = false, accessory: String? = nil) {
    let role: TypeRole = compact ? .caption : .control
    let suffix = accessory.map { labelWidth($0, .caption) } ?? 0
    let pack = iris_content(rect.width, labelWidth(title, role), icon != nil, suffix)
    if let icon {
        symbol(icon, CGPoint(x: rect.minX + pack.icon, y: rect.midY), compact ? 11 : 13, shade)
    }
    textLabel(title, CGRect(x: rect.minX + pack.text, y: rect.minY, width: pack.width, height: rect.height),
              role, shade)
    if let accessory {
        textLabel(accessory, rect.left(pack.suffix), .caption, shade.withAlphaComponent(0.8))
    }
}

private let tabs: [Int32: (icon: String, title: String)] = [
    10: ("crop", "Crop"), 11: ("slider.horizontal.3", "Adjust"),
    15: ("rectangle.split.2x1", "Compare"), 18: ("square.grid.2x2", "Grid"),
]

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
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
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
    case 0: parts = [1.0 / 3, 2.0 / 3]
    case 1: parts = [0.382, 0.618]
    case 2:
        let n = small ? 5 : 8
        parts = (1..<n).map { Double($0) / Double(n) }
    default: parts = []
    }
    let shade = small ? (selected ? ink : muted) : color(0xffffff, grid == 2 ? 0.49 : 0.76)
    for v in parts {
        let x = r.minX + r.width * v
        let y = r.minY + r.height * v
        line(CGPoint(x: x, y: r.minY), CGPoint(x: x, y: r.maxY), shade, small ? 0.7 : 0.8)
        line(CGPoint(x: r.minX, y: y), CGPoint(x: r.maxX, y: y), shade, small ? 0.7 : 0.8)
    }
    if small { box(r, .clear, 1, edge: shade) }
}

private let cropDim = color(0x08090b, 0.65)

func dimOutside(_ crop: CGRect, in area: CGRect, using c: CGContext) {
    // Snap shared edges once in device space. A fractional overlap would
    // darken one row twice. The frame and saved crop keep their precision.
    let viewport = area.applying(c.ctm).standardized
    let frame = crop.applying(c.ctm).standardized
    var outer = iris_Box(x: viewport.minX, y: viewport.minY, w: viewport.width, h: viewport.height)
    var inner = iris_Box(x: frame.minX, y: frame.minY, w: frame.width, h: frame.height)
    let bands = iris_crop_shade(&outer, &inner)
    func fill(_ r: iris_Box) {
        if r.w > 0 && r.h > 0 { c.fill(CGRect(x: r.x, y: r.y, width: r.w, height: r.h)) }
    }
    c.saveGState()
    c.concatenate(c.ctm.inverted())
    c.setFillColor(cropDim.cgColor)
    fill(bands.top)
    fill(bands.bottom)
    fill(bands.left)
    fill(bands.right)
    c.restoreGState()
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
        let outline: Int32 = comparing ? (hasCompareOutline ? 1 : 0) + (canMatchCrop ? 2 : 0) : 0
        let s = iris_Screen(
            width: bounds.width, height: bounds.height, mode: workspace.rawValue, outline: outline,
            count: Int32(files.count), index: Int32(index), first: first,
            focus: focus ? 1 : 0)
        if let a = scene, a.width == s.width, a.height == s.height, a.mode == s.mode, a.outline == s.outline,
            a.count == s.count, a.index == s.index, a.first == s.first, a.focus == s.focus
        {
            return
        }
        // Reuse the display list across selection and window changes.
        let capacity = 256
        if items.count < capacity {
            items.append(contentsOf: repeatElement(iris_Item(), count: capacity - items.count))
        }
        var native = s
        let count = iris_layout(&native, &items, capacity)
        items.removeLast(capacity - Int(count))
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
        // Preserve antialiasing without thickening small white text on charcoal.
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        layoutItems()
        for t in items {
            // The canvas and backdrops draw only within their bounds.
            // A toolbar repaint can touch the edge without repainting a photo.
            let bounded = t.kind == 0 || t.kind == 4
            guard dirty.intersects(bounded ? t.rect : t.rect.insetBy(dx: -5, dy: -5)) else { continue }
            let r = t.rect
            let hot = hover == t.id
            switch t.kind {
            case 0: box(r, t.value == 0 ? canvas : body)
            case 1: button(t, hot: hot)
            case 2: title(t)
            case 3: box(r, rule)
            case 4: picture(t)
            case 5:
                guard let tab = tabs[t.id] else { continue }
                let shade = surface(r, .segment, enabled: canUse(t.id), selected: t.id == workspace.command,
                                    hot: hot, down: pressedControl == t.id)
                iconTitle(t.value == 1 ? tab.icon : nil, tab.title, r, shade)
            case 6, 8:
                let ratio = t.kind == 6
                let selected = Int32(t.value) == (ratio ? (draft?.revision.lock ?? 0) : grid)
                let shade = surface(r, .button, selected: selected, hot: hot, down: pressedControl == t.id)
                if ratio {
                    let names =
                        draft?.revision.flip == 1
                        ? ["Free", "Original", "1:1", "2:3", "5:4", "9:16"]
                        : ["Free", "Original", "1:1", "3:2", "4:5", "16:9"]
                    textLabel(names[Int(t.value)], r, .control, shade, .center, mono: true)
                } else {
                    guides(
                        CGRect(x: r.midX - 10, y: r.midY - 7, width: 20, height: 14), Int32(t.value), small: true,
                        selected: selected)
                }
            case 7: dial(r, angle: draft?.revision.number(30) ?? 0)
            case 9: slider(t, hot: hot)
            case 10: frame(t, hot: hot)
            case 11: chart(histogram, r)
            case 12: status(r)
            case 13: surface(r, .track)
            default: paintCompareItem(t, hot: hot)
            }
        }
        if reviewGrid == nil, let notice {
            let w = min(460, Double(notice.count) * 7.5 + 38)
            let rect = CGRect(x: (bounds.width - w) / 2, y: 74, width: w, height: 36)
            guard dirty.intersects(rect.insetBy(dx: -1, dy: -1)) else { return }
            box(rect, color(0x18191b, 0.97), 18, edge: rule)
            textLabel(notice, rect, .control, ink, .center)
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
                textLabel(problem ?? "Opening…", a.insetBy(dx: 20, dy: 0), .control, muted, .center)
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
            dimOutside(crop, in: a, using: c)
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
            textLabel(text, badge, .caption, ink, .center)
        }
    }

    private func title(_ t: iris_Item) {
        let r = t.rect
        switch Int(t.value) {
        case 0:
            drawKomaMark(in: CGRect(x: r.minX + 3, y: r.midY - 10, width: 20, height: 20), accent: accent)
            textLabel("Koma", r.left(28), .brand, ink)
        case 1: textLabel("Aspect ratio", r, .heading, ink)
        case 2:
            textLabel("Straighten", r, .heading, ink)
            let angle = draft?.revision.number(30) ?? 0
            textLabel(
                String(format: angle == 0 ? "%.1f°" : "%+.1f°", angle), r, .control, angle == 0 ? muted : accent, .right, mono: true)
        case 3:
            textLabel("Guides", r, .heading, ink)
            textLabel(["Thirds", "Golden ratio", "Fine grid", "Off"][Int(grid)], r, .caption, muted, .right)
        case 4:
            let count = "\(index + 1) / \(files.count)"
            let available = max(0, r.width - min(r.width / 2, chromeWidth(count, .caption) + 22))
            let name = CGRect(x: r.minX, y: r.minY - 4, width: available, height: r.height)
            textLabel(current?.lastPathComponent ?? "", name, .heading, ink)
            textLabel(count, r.left(available + 8).offsetBy(dx: 0, dy: -4), .caption, muted, .right, mono: true)
        case 6:
            drawKomaMark(in: CGRect(x: r.midX - 22, y: r.minY - 10, width: 44, height: 44), accent: accent)
            textLabel("Open a shoot", r.offsetBy(dx: 0, dy: 12), .title, ink, .center)
            textLabel(
                "Drop a folder or photo here to start editing.", r.offsetBy(dx: 0, dy: 45), .label, muted,
                .center)
        default: break
        }
    }

    private func button(_ t: iris_Item, hot: Bool) {
        let r = t.rect
        let enabled = canUse(t.id)
        let primary = t.id == 6 || t.id == 9
        let kind: Component = primary ? .primary : (t.id == 17 || (31...33).contains(t.id)) ? .button : .quiet
        let tint = surface(r, kind, enabled: enabled, selected: t.id == 31 && horizon,
                           hot: hot, down: pressedControl == t.id)
        switch t.id {
        case 9: textLabel("Choose folder", r, .control, tint, .center)
        case 1:
            let pack = iris_content(r.width, r.width, true, 12)
            symbol("folder", CGPoint(x: r.minX + pack.icon, y: r.midY), 15, muted)
            textLabel(folder?.lastPathComponent ?? "Open folder",
                      CGRect(x: r.minX + pack.text, y: r.minY, width: pack.width, height: r.height), .control, ink)
            symbol("chevron.down", CGPoint(x: r.minX + pack.suffix + 6, y: r.midY), 10, muted)
        case 2, 3, 4, 5, 7, 8, 12:
            let name: [Int32: String] = [
                2: "arrow.uturn.backward", 3: "arrow.uturn.forward", 4: "eye",
                5: focus ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                7: "chevron.left", 8: "chevron.right", 12: "arrow.left.arrow.right",
            ]
            symbol(name[t.id]!, r.center, t.id == 12 ? 13 : 16, t.id == 4 && before ? accent : tint)
        case 6:
            let isSaved = reviewGrid == nil && draft?.record.edit != nil && draft?.dirty == false
            let text = saving ? "Saving…" : isSaved ? "Saved" : "Save edit"
            let key = saving || t.value == 0 ? nil : (isSaved ? "✓" : "⌘S")
            iconTitle(nil, text, r, tint, accessory: key)
        case 17: iconTitle(nil, "Save all…", r, tint)
        case 13: iconTitle("arrow.counterclockwise", mode == 0 ? "Reset crop" : "Reset color", r, tint)
        case 14: iconTitle(nil, "Restore original", r, tint)
        case 32, 33:
            symbol(t.id == 32 ? "rotate.left" : "rotate.right", r.center, 14, tint)
        case 31:
            iconTitle("level", horizon ? "Cancel line" : "Draw horizon", r, tint)
        case 35:
            // Crop and Adjust draw the look with the capture details.
            if t.value == 1, let look = draft?.film {
                textLabel(look.title, r.insetBy(dx: 12, dy: 0), .caption, hot ? ink : muted)
            }
        default: break
        }
    }

    private func status(_ r: CGRect) {
        guard let doc = draft else { return }
        let v = doc.revision
        let raw = before ? iris_Recipe(doc.info, nil) : v
        let size = "\(Int(raw.w.rounded())) × \(Int(raw.h.rounded()))"
        let look = doc.film?.title
        let capture = [doc.info.camera, doc.info.exposure].filter { !$0.isEmpty }
        let left = ([look].compactMap { $0 } + capture).joined(separator: "    ·    ")
        let details = r.right(left.count < 52 && r.width > 820 && !before ? r.width / 2 + 90 : 293)
        textLabel(look ?? (left.isEmpty ? doc.format.label : left), details, .caption, look == nil ? muted : ink, mono: true)
        if let look, !capture.isEmpty {
            textLabel("    ·    " + capture.joined(separator: "    ·    "),
                      details.left(min(details.width, chromeWidth(look, .caption))), .caption, muted, mono: true)
        }
        textLabel(size, r, .caption, ink, .right, mono: true)
        var state = "Original"
        if !before {
            if doc.dirty {
                state = "Unsaved  ·  \(doc.pendingStatus)"
            } else if doc.record.edit != nil {
                state = doc.format.isCompanion ? "TIFF copy saved" : "Original kept"
            }
        }
        textLabel(batchProgress ?? state, r.right(118), .caption, doc.dirty && !before ? accent : muted, .right)
        if left.count < 52 && r.width > 820 && !before && batchProgress == nil {
            let prompt = focus ? "F   Back to edit" : horizon ? "Esc   Cancel" : "Hold Space for original"
            textLabel(prompt, r, .caption, dim, .center)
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
        box(r, comparing ? color(0x1e1e1e) : raised)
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
            surface(r.insetBy(dx: -3, dy: -3), .thumbnail, selected: selected, hot: hot)
        }
        if drafts[url]?.dirty == true || recordsWithEdits.contains(url) {
            let dot = CGRect(x: r.maxX - 13, y: r.minY + 5, width: 8, height: 8)
            box(dot, drafts[url]?.dirty == true ? accent : .white, 5, edge: canvas)
        }
        if comparing && isPick(url) {
            let badge = CGRect(x: r.minX + 4, y: r.maxY - 19, width: 16, height: 16)
            box(badge, color(0x191919, 0.88), 4)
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
                textLabel(
                    text, CGRect(x: x - 16, y: rect.maxY - 18, width: 32, height: 15), .caption,
                    muted.withAlphaComponent(alpha), .center, mono: true)
            }
        }
        box(CGRect(x: rect.midX - 1, y: top - 5, width: 2, height: rect.height - 22), accent, 1)
        box(CGRect(x: rect.midX - 3, y: top - 7, width: 6, height: 6), accent, 3)
        c.restoreGState()
    }

    private func slider(_ t: iris_Item, hot: Bool) {
        let r = t.rect
        let n = draft?.revision.number(t.id) ?? 0
        let title = iris_Recipe.toneLabels[Int(t.value)]
        let value = n == 0 ? "0" : String(format: t.id == 50 ? "%+.2f" : "%+.0f", n)
        let text = CGRect(x: r.minX, y: r.minY + r.height * 0.08, width: r.width, height: 19)
        textLabel(title, text, .label, ink)
        let field = CGRect(x: text.maxX - 52, y: text.midY - 11, width: 52, height: 22)
        let valueColor = surface(field, .field, selected: n != 0)
        textLabel(value, field, .caption, valueColor, .center, mono: true)
        let y = r.minY + r.height * 0.70
        let x = r.midX + (r.width / 2 - 5) * n / (t.id == 50 ? 2 : 100)
        if t.id == 54 {
            NSGradient(colors: [color(0x638fdb), dim, color(0xf7b04c)])?.draw(
                in: CGRect(x: r.minX + 5, y: y - 1.5, width: r.width - 10, height: 3), angle: 0)
        } else {
            box(CGRect(x: r.minX + 5, y: y - 1.5, width: r.width - 10, height: 3), color(0x535353), 1.5)
            box(CGRect(x: min(x, r.midX), y: y - 1.5, width: abs(x - r.midX), height: 3), accent, 1.5)
        }
        box(CGRect(x: r.midX - 0.5, y: y - 4, width: 1, height: 8), muted)
        let radius = hot || pressedControl == t.id ? 6.5 : 5.5
        box(CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2), ink, radius, edge: body)
    }
}
