import AppKit
import ImageIO

@main
struct PalettePreview {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            print("Usage: PalettePreview <sample JPEG> <output directory>")
            return
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        application.appearance = NSAppearance(named: .darkAqua)
        application.finishLaunching()

        let photo = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let editor = Editor(frame: CGRect(x: 0, y: 0, width: 1216, height: 748))
        let window = editor.makeWindow()
        editor.open(photo)
        try wait("photo") { editor.preview != nil && !editor.painting }
        editor.change(50, 0.28)
        editor.change(51, 12)
        editor.change(52, -18)
        editor.change(53, 16)
        editor.change(55, 6)
        editor.grid = 1

        for (mode, action) in [("adjust", Int32(11)), ("crop", Int32(10))] {
            editor.action(action)
            try wait(mode) { !editor.painting }
            _ = try draw(editor)
            try wait("filmstrip") { editor.pending.isEmpty }
            for palette in Palette.allCases {
                Palette.current = palette
                let image = try draw(editor)
                let url = output.appendingPathComponent("\(palette.rawValue)-\(mode).png")
                try write(image, to: url)
            }
        }
        withExtendedLifetime(window) {}
    }

    private static func wait(_ subject: String, until ready: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(12)
        while !ready() {
            guard Date() < deadline else {
                throw NSError(domain: "PalettePreview", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Timed out waiting for \(subject)."
                ])
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.015))
        }
    }

    private static func draw(_ editor: Editor) throws -> CGImage {
        let bounds = editor.bounds
        return try bitmap(bounds.size, scale: 2) { editor.paint(bounds) }
    }

    private static func bitmap(_ size: CGSize, scale: Int, paint: () -> Void) throws -> CGImage {
        guard let bitmap = CGContext(
            data: nil, width: Int(size.width) * scale, height: Int(size.height) * scale,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw CocoaError(.fileWriteUnknown) }

        bitmap.translateBy(x: 0, y: size.height * Double(scale))
        bitmap.scaleBy(x: Double(scale), y: -Double(scale))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        paint()
        NSGraphicsContext.restoreGraphicsState()
        guard let image = bitmap.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }

    private static func write(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
