import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct KomaIcon {
    static func main() {
        guard CommandLine.arguments.count == 2 else {
            FileHandle.standardError.write(Data("Usage: KomaIcon /path/to/Koma.icns\n".utf8))
            exit(64)
        }
        do {
            try build(at: URL(fileURLWithPath: CommandLine.arguments[1]))
        } catch {
            FileHandle.standardError.write(Data("KomaIcon: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func build(at output: URL) throws {
        let folder = output.deletingLastPathComponent()
            .appendingPathComponent("Koma-\(UUID().uuidString).iconset", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        for size in [16, 32, 128, 256, 512] {
            try write(draw(size), scale: 1, to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
            try write(draw(size * 2), scale: 2, to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
        }
        let iconutil = Process()
        iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        iconutil.arguments = ["-c", "icns", "-o", output.path, folder.path]
        try iconutil.run()
        iconutil.waitUntilExit()
        guard iconutil.terminationStatus == 0 else { throw IconError.conversion }
    }

    private static func write(_ image: CGImage, scale: Int, to url: URL) throws {
        guard let writer = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw IconError.encoding }
        let resolution = [kCGImagePropertyDPIWidth as String: 72 * scale,
                          kCGImagePropertyDPIHeight as String: 72 * scale]
        CGImageDestinationAddImage(writer, image, resolution as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw IconError.encoding }
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func draw(_ size: Int) throws -> CGImage {
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw IconError.encoding }

        let scale = CGFloat(size) / 1024
        context.translateBy(x: 0, y: CGFloat(size))
        context.scaleBy(x: scale, y: -scale)
        drawBody(in: context)
        drawFrame(in: context, detailed: size >= 64)
        drawMark(in: context, detailed: size >= 64)
        guard let image = context.makeImage() else { throw IconError.encoding }
        return image
    }

    private static func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }

    private static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x, y: y)
    }

    private static func linear(_ context: CGContext, _ path: CGPath, _ colors: [CGColor],
                               from start: CGPoint, to end: CGPoint) {
        guard let ramp = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else { return }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(ramp, start: start, end: end,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    private static func glow(_ context: CGContext, _ path: CGPath, from center: CGPoint,
                             radius: CGFloat, tint: UInt32, opacity: CGFloat) {
        let colors = [color(tint, opacity), color(tint, 0)]
        guard let ramp = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else { return }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawRadialGradient(ramp, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: radius, options: [])
        context.restoreGState()
    }

    private static func stroke(_ context: CGContext, _ path: CGPath, _ tint: CGColor, width: CGFloat) {
        context.addPath(path)
        context.setStrokeColor(tint)
        context.setLineWidth(width)
        context.setLineJoin(.round)
        context.strokePath()
    }

    // Continuous corners keep the shoulder of the tile smooth where it meets each straight edge.
    private static func tile(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let x = rect.minX, y = rect.minY, w = rect.width, h = rect.height
        func at(_ u: CGFloat, _ v: CGFloat) -> CGPoint { point(x + u * w, y + v * h) }
        path.move(to: at(0.31, 0))
        path.addLine(to: at(0.69, 0))
        path.addCurve(to: at(1, 0.31), control1: at(0.94, 0), control2: at(1, 0.06))
        path.addLine(to: at(1, 0.69))
        path.addCurve(to: at(0.69, 1), control1: at(1, 0.94), control2: at(0.94, 1))
        path.addLine(to: at(0.31, 1))
        path.addCurve(to: at(0, 0.69), control1: at(0.06, 1), control2: at(0, 0.94))
        path.addLine(to: at(0, 0.31))
        path.addCurve(to: at(0.31, 0), control1: at(0, 0.06), control2: at(0.06, 0))
        path.closeSubpath()
        return path
    }

    private static func drawBody(in context: CGContext) {
        let bounds = CGRect(x: 82, y: 72, width: 860, height: 860)
        let outline = tile(in: bounds)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -15), blur: 34, color: color(0x070715, 0.53))
        KomaMark.fill(outline, with: color(0x111222), in: context)
        context.restoreGState()

        linear(context, outline, [color(0x777b9a), color(0x31334e), color(0x141427), color(0x292742)],
               from: point(265, 54), to: point(700, 960))
        let face = tile(in: bounds.insetBy(dx: 3, dy: 3))
        linear(context, face, [color(0x30334c), color(0x1d2035), color(0x141626), color(0x11101f)],
               from: point(134, 58), to: point(755, 930))
        glow(context, face, from: point(308, 161), radius: 575, tint: 0x798aba, opacity: 0.23)
        glow(context, face, from: point(776, 845), radius: 505, tint: 0x6348a2, opacity: 0.29)
        glow(context, face, from: point(161, 776), radius: 340, tint: 0x060713, opacity: 0.28)
    }

    private static func drawFrame(in context: CGContext, detailed: Bool) {
        // Opposite corners describe the edges of a photographic frame.
        let upper = KomaMark.polygon([
            (213, 417), (213, 228), (236, 205), (436, 205),
            (409, 230), (241, 230), (241, 390)
        ])
        let lower = KomaMark.polygon([
            (588, 798), (788, 798), (811, 775), (811, 586),
            (783, 613), (783, 773), (615, 773)
        ])
        linear(context, upper, [color(0xa6b4dc, 0.83), color(0x7485b3, 0.52), color(0x6f81a6, 0.25)],
               from: point(214, 199), to: point(409, 422))
        linear(context, lower, [color(0x685a9f, 0.52), color(0xb2a4ec, 0.79)],
               from: point(668, 585), to: point(811, 810))

        guard detailed else { return }
        let upperEdge = CGMutablePath()
        upperEdge.addLines(between: [point(214, 371), point(214, 228), point(236, 206), point(405, 206)])
        stroke(context, upperEdge, color(0xd0dafa, 0.44), width: 1.8)
        let lowerEdge = CGMutablePath()
        lowerEdge.addLines(between: [point(625, 798), point(788, 798), point(810, 776), point(810, 633)])
        stroke(context, lowerEdge, color(0xd2c2ff, 0.36), width: 1.8)
    }

    private static func drawMark(in context: CGContext, detailed: Bool) {
        context.saveGState()
        context.translateBy(x: 213, y: 203)
        context.scaleBy(x: 5.84, y: 5.84)
        let lower = KomaMark.lowerFold
        let front = KomaMark.front

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: color(0x080819, 0.7))
        KomaMark.fill(lower, with: color(0x13142c), in: context)
        KomaMark.fill(front, with: color(0x13142c), in: context)
        context.restoreGState()

        linear(context, lower, [color(0x4a408d), color(0x8876d1), color(0xb5a0f0), color(0x7465b0)],
               from: point(51, 51), to: point(85, 91))
        if detailed {
            let lowerEdge = KomaMark.polygon([(50, 54), (57, 53), (82, 87), (69, 87)])
            linear(context, lowerEdge, [color(0x6c5db9, 0.65), color(0xdcc7ff, 0.32)],
                   from: point(55, 58), to: point(75, 85))
            stroke(context, lower, color(0xc0b3ff, 0.57), width: 0.28)
        }

        linear(context, front, [color(0xf4faff), color(0xc9defa), color(0x9bb6e5), color(0x7592c7)],
               from: point(38, 10), to: point(54, 87))
        glow(context, front, from: point(70, 15), radius: 50, tint: 0xc3f8ff, opacity: 0.67)

        if detailed {
            let spine = KomaMark.polygon([(12, 24), (21, 19.3), (21, 87), (12, 87)])
            linear(context, spine, [color(0xe7f1ff, 0.64), color(0x5f78af, 0.52)],
                   from: point(17, 21), to: point(17, 87))
            let fold = KomaMark.polygon([(33, 52), (66, 13), (75, 13), (33, 69)])
            linear(context, fold, [color(0xe9fbff, 0.61), color(0x637cb5, 0.32)],
                   from: point(65, 13), to: point(35, 65))
            stroke(context, front, color(0xe0f2ff, 0.75), width: 0.27)

            let leadingEdge = CGMutablePath()
            leadingEdge.addLines(between: [point(33, 52), point(66, 13), point(89.5, 13)])
            stroke(context, leadingEdge, color(0xf4ffff, 0.9), width: 0.37)
        }
        context.restoreGState()
    }
}

private enum IconError: LocalizedError {
    case encoding
    case conversion

    var errorDescription: String? {
        switch self {
        case .encoding: "Could not render the icon PNGs."
        case .conversion: "iconutil could not package the icon set."
        }
    }
}
