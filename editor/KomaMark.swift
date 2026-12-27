import AppKit

/// Draws the mark in a flipped AppKit context, centered in the supplied bounds.
func drawKomaMark(in rect: CGRect, accent: NSColor) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let side = min(rect.width, rect.height)
    guard side > 0 else { return }

    context.saveGState()
    let markSide = side >= 36 ? side * 0.9 : side
    context.translateBy(x: rect.midX - markSide / 2, y: rect.midY - markSide / 2)
    context.scaleBy(x: markSide / 100, y: markSide / 100)
    if side >= 36 {
        let frame = accent.withAlphaComponent(accent.alphaComponent * 0.4).cgColor
        KomaMark.fill(KomaMark.upperCorner, with: frame, in: context)
        KomaMark.fill(KomaMark.lowerCorner, with: frame, in: context)
    }
    let secondary = accent.withAlphaComponent(accent.alphaComponent * 0.62)
    KomaMark.fill(KomaMark.lowerFold, with: secondary.cgColor, in: context)
    KomaMark.fill(KomaMark.front, with: accent.cgColor, in: context)
    context.restoreGState()
}

enum KomaMark {
    // Coordinates increase downward. The clean edges and open counter
    // are shared by the full-size icon and the single-color interface mark.
    static let upperCorner = polygon([
        (0, 36.6), (0, 4.3), (3.9, 0.3), (38.2, 0.3),
        (33.6, 4.6), (4.8, 4.6), (4.8, 32)
    ])

    static let lowerCorner = polygon([
        (64.2, 101.9), (98.5, 101.9), (102.4, 97.9), (102.4, 65.6),
        (97.6, 70.2), (97.6, 97.6), (68.8, 97.6)
    ])

    static let lowerFold = polygon([
        (40, 51), (58, 40), (91, 87), (69, 87), (44, 57)
    ])

    static let front = polygon([
        (12, 24), (33, 13), (33, 52), (66, 13), (90, 13),
        (55, 55), (33, 69), (33, 87), (12, 87)
    ])

    static func polygon(_ points: [(CGFloat, CGFloat)]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        return path
    }

    static func fill(_ path: CGPath, with color: CGColor, in context: CGContext) {
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath()
    }
}
