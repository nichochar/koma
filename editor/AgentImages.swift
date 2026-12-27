import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum AgentImages {
    private enum PreviewKind: String { case original, edited, overlay }

    private enum RenderError: LocalizedError {
        case invalidPreview, invalidContactSheet, bitmap, jpeg

        var errorDescription: String? {
            switch self {
            case .invalidPreview: return "Invalid photo preview dimensions or edit."
            case .invalidContactSheet: return "A contact sheet requires 1 to 12 photos."
            case .bitmap: return "Could not draw the photo preview."
            case .jpeg: return "Could not encode the photo preview as JPEG."
            }
        }
    }

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    static func preview(_ image: CGImage, sourceSize: CGSize, edit: Edit, kind: String, maxPixel: Int) throws -> Data {
        try jpeg(proof(image, sourceSize: sourceSize, edit: edit, kind: kind, maxPixel: maxPixel), quality: 0.92)
    }

    // The strip and grid share the exact crop projection and color pipeline
    // with the agent preview, without a JPEG round trip for unsaved drafts.
    static func thumbnail(_ source: URL, size: CGSize, edit: Edit?, limit: Int) throws -> CGImage {
        guard let edit else { return try Imaging.load(source, maxPixel: limit) }
        let cropScale = max(size.width, size.height) / max(1, edit.crop.width, edit.crop.height)
        let input = min(2560, Double(limit) * max(1, cropScale))
        let image = try Imaging.load(source, maxPixel: Int(input.rounded(.up)))
        return try previewFrame(image, sourceSize: size, edit: edit, kind: "edited", maxPixel: limit)
    }

    static func previewFrame(_ image: CGImage, sourceSize: CGSize, edit: Edit, kind: String, maxPixel: Int) throws -> CGImage {
        let context = try proof(image, sourceSize: sourceSize, edit: edit, kind: kind, maxPixel: maxPixel)
        guard let result = context.makeImage() else { throw RenderError.bitmap }
        return result
    }

    private static func proof(_ image: CGImage, sourceSize: CGSize, edit: Edit, kind: String, maxPixel: Int) throws -> CGContext {
        guard let kind = PreviewKind(rawValue: kind), maxPixel > 0,
              sourceSize.width.isFinite, sourceSize.width > 0,
              sourceSize.height.isFinite, sourceSize.height > 0 else { throw RenderError.invalidPreview }

        let photo = CGRect(origin: .zero, size: sourceSize)
        let crop = kind == .original || edit.crop == .zero ? photo : edit.crop
        let angle = kind == .original ? 0 : edit.angle
        guard crop.origin.x.isFinite, crop.origin.y.isFinite,
              crop.size.width.isFinite, crop.size.width > 0,
              crop.size.height.isFinite, crop.size.height > 0,
              angle.isFinite else { throw RenderError.invalidPreview }

        // Koma stores crop coordinates from the top left of the upright source. The crop's
        // coordinate system stays fixed when the photo turns clockwise around its center.
        let cropUp = CGRect(x: crop.minX, y: photo.height - crop.maxY, width: crop.width, height: crop.height)
        let rotation = CGAffineTransform(translationX: photo.midX, y: photo.midY)
            .rotated(by: -angle.truncatingRemainder(dividingBy: 360) * .pi / 180)
            .translatedBy(x: -photo.midX, y: -photo.midY)
        let view = kind == .edited ? cropUp : photo.applying(rotation)
        guard view.minX.isFinite, view.minY.isFinite, view.width.isFinite, view.height.isFinite,
              view.width > 0, view.height > 0 else { throw RenderError.invalidPreview }
        let limit = CGFloat(min(1_600, maxPixel))
        let availableScale = min(CGFloat(image.width) / photo.width, CGFloat(image.height) / photo.height)
        let padding = kind == .overlay ? min(10, (limit * 0.025).rounded(.down)) : 0
        let scale = min(availableScale, (limit - 2 * padding) / max(view.width, view.height))
        let width = max(1, (view.width * scale).rounded())
        let height = max(1, (view.height * scale).rounded())
        let output = CGRect(x: 0, y: 0, width: width + 2 * padding, height: height + 2 * padding)
        let content = output.insetBy(dx: padding, dy: padding)
        let context = try bitmap(width: Int(output.width), height: Int(output.height))
        context.setFillColor(color(0x111214))
        context.fill(output)

        let projection = CGAffineTransform(translationX: content.minX, y: content.minY)
            .scaledBy(x: content.width / view.width, y: content.height / view.height)
            .translatedBy(x: -view.minX, y: -view.minY)
        let frame = kind == .original ? image : Imaging.adjusted(image, edit.tone)
        context.saveGState()
        context.concatenate(projection)
        context.concatenate(rotation)
        context.draw(frame, in: photo)
        context.restoreGState()

        if kind == .overlay {
            let frame = cropUp.applying(projection)
            let mask = CGMutablePath()
            mask.addRect(output)
            if frame.intersects(output) { mask.addRect(frame.intersection(output)) }
            context.setFillColor(color(0x08090b, alpha: 0.65))
            context.addPath(mask)
            context.fillPath(using: .evenOdd)
            let stroke = max(1, min(3, limit * 0.003))
            context.setStrokeColor(color(0x111214, alpha: 0.8))
            context.setLineWidth(stroke + 2)
            context.stroke(frame)
            context.setStrokeColor(color(0xffffff))
            context.setLineWidth(stroke)
            context.stroke(frame)
        }
        return context
    }

    static func contactSheet(_ frames: [(Int, CGImage?)]) throws -> Data {
        guard (1...12).contains(frames.count) else { throw RenderError.invalidContactSheet }
        let columns: Int
        switch frames.count {
        case 4: columns = 2
        case 1...3: columns = frames.count
        case 5...9: columns = 3
        default: columns = 4
        }
        let rows = (frames.count + columns - 1) / columns
        let tileWidth = 340
        let tileHeight = 248
        let padding = 20
        let gap = 14
        let width = 2 * padding + columns * tileWidth + (columns - 1) * gap
        let height = 2 * padding + rows * tileHeight + (rows - 1) * gap
        let context = try bitmap(width: width, height: height)
        context.setFillColor(color(0x151618))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let indexFont = CTFontCreateWithName("Menlo-Regular" as CFString, 18, nil)
        let placeholderFont = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 15, nil)

        for (position, frame) in frames.enumerated() {
            let column = position % columns
            let row = position / columns
            let x = padding + column * (tileWidth + gap)
            let y = height - padding - tileHeight - row * (tileHeight + gap)
            let tile = CGRect(x: x, y: y, width: tileWidth, height: tileHeight)
            let tilePath = CGPath(roundedRect: tile, cornerWidth: 8, cornerHeight: 8, transform: nil)
            context.setFillColor(color(0x25272b))
            context.addPath(tilePath)
            context.fillPath()
            context.setStrokeColor(color(0x37393d))
            context.setLineWidth(1)
            context.addPath(tilePath)
            context.strokePath()

            let media = CGRect(x: tile.minX + 7, y: tile.minY + 36, width: tile.width - 14, height: tile.height - 43)
            let mediaPath = CGPath(roundedRect: media, cornerWidth: 4, cornerHeight: 4, transform: nil)
            context.setFillColor(color(0x111214))
            context.addPath(mediaPath)
            context.fillPath()

            if let image = frame.1 {
                let scale = min(media.width / CGFloat(image.width), media.height / CGFloat(image.height))
                let w = CGFloat(image.width) * scale
                let h = CGFloat(image.height) * scale
                let thumbnail = CGRect(x: media.midX - w / 2, y: media.midY - h / 2, width: w, height: h)
                context.draw(image, in: thumbnail)
            } else {
                let mark = CGRect(x: media.midX - 18, y: media.midY + 3, width: 36, height: 26)
                context.setStrokeColor(color(0x696d75))
                context.setLineWidth(1.5)
                context.addPath(CGPath(roundedRect: mark, cornerWidth: 4, cornerHeight: 4, transform: nil))
                context.strokePath()
                context.addLines(between: [
                    CGPoint(x: mark.minX + 4, y: mark.minY + 5),
                    CGPoint(x: mark.minX + 15, y: mark.minY + 16),
                    CGPoint(x: mark.minX + 23, y: mark.minY + 8),
                    CGPoint(x: mark.minX + 27, y: mark.minY + 12),
                    CGPoint(x: mark.maxX - 4, y: mark.minY + 5),
                ])
                context.strokePath()
                label("Unavailable", in: context, at: CGPoint(x: media.midX, y: media.midY - 20),
                      font: placeholderFont, color: color(0xa6a9b0), centered: true)
            }

            label(String(frame.0), in: context, at: CGPoint(x: tile.minX + 12, y: tile.minY + 11),
                  font: indexFont, color: color(0xf3f2ed))
        }
        return try jpeg(context, quality: 0.90)
    }

    private static func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
        let red = CGFloat((rgb >> 16) & 0xff) / 255
        let green = CGFloat((rgb >> 8) & 0xff) / 255
        let blue = CGFloat(rgb & 0xff) / 255
        return CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    private static func bitmap(width: Int, height: Int) throws -> CGContext {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: sRGB,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw RenderError.bitmap
        }
        context.interpolationQuality = .high
        return context
    }

    private static func label(_ text: String, in context: CGContext, at point: CGPoint, font: CTFont,
                              color: CGColor, centered: Bool = false) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let offset = centered ? CTLineGetTypographicBounds(line, nil, nil, nil) / 2 : 0
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: point.x - offset, y: point.y)
        CTLineDraw(line, context)
    }

    private static func jpeg(_ context: CGContext, quality: Double) throws -> Data {
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw RenderError.jpeg
        }
        let properties = [
            kCGImageDestinationLossyCompressionQuality as String: quality,
            kCGImageDestinationEmbedThumbnail as String: false,
        ] as [String: Any]
        CGImageDestinationAddImage(writer, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw RenderError.jpeg }
        return data as Data
    }
}
