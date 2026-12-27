import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct ImagingTests {
    private struct Failure: LocalizedError {
        let errorDescription: String?

        init(_ message: String) {
            errorDescription = message
        }
    }

    private static let width = 192
    private static let height = 128
    private static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    private static let captureTime = "2023:03:04 05:06:07"

    static func main() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("photo-editor-imaging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = directory.appendingPathComponent("upright.jpg")
        try fixture(source, orientation: 1)
        let unedited = try Data(contentsOf: source)
        let image = try original(source)
        let originalHasThumbnail = try hasEmbeddedJPEG(source)
        try check(originalHasThumbnail, "fixture must contain an embedded thumbnail")
        let info = try Imaging.info(source)
        try check(info.width == width && info.height == height, "upright size")
        try check(info.camera == "Test Camera", "camera description")
        try check(info.lens == "Sample 50", "lens description")
        try check(info.exposure == "1/250 s · ƒ/2.8 · ISO 320 · 50 mm", "exposure description")
        let scaled = try Imaging.load(source, maxPixel: 96)
        try check(scaled.width == 96 && scaled.height == 64, "preview is resized")

        let aligned = directory.appendingPathComponent("aligned.jpg")
        if let grid = Imaging.losslessCropGrid(source) {
            let alignedCrop = CGRect(x: grid.width, y: grid.height, width: 71, height: 51)
            let lossless = try Imaging.render(source: source, destination: aligned, edit: Edit(crop: alignedCrop))
            try check(lossless, "MCU-aligned crop with nonaligned width and height is lossless")
            let alignedImage = try original(aligned)
            try verifyOutput(aligned, width: 71, height: 51)
            let sourcePixel = try pixel(image, x: Int(grid.width) + 10, y: Int(grid.height) + 10)
            let cropPixel = try pixel(alignedImage, x: 10, y: 10)
            try check(sourcePixel == cropPixel, "lossless crop retains decoded pixels away from MCU edges")
        } else {
            print("jpegtran unavailable, skipped its lossless crop test")
        }

        let unaligned = directory.appendingPathComponent("unaligned.jpg")
        let unalignedCrop = CGRect(x: 97, y: 9, width: 55, height: 45)
        let exact = try Imaging.render(source: source, destination: unaligned, edit: Edit(crop: unalignedCrop))
        try check(!exact, "non-MCU-aligned crop is re-encoded")
        try verifyOutput(unaligned, width: 55, height: 45)
        let unalignedPixel = try pixel(original(unaligned), x: 20, y: 20)
        try check(unalignedPixel[1] > 180 && unalignedPixel[0] < 50,
                  "unaligned export uses the selected top-right area")

        let oriented = directory.appendingPathComponent("orientation-6.jpg")
        try fixture(oriented, orientation: 6)
        let orientedInfo = try Imaging.info(oriented)
        try check(orientedInfo.width == height && orientedInfo.height == width, "orientation swaps dimensions")
        try check(Imaging.losslessCropGrid(oriented) == nil, "upright grid requires EXIF orientation 1")
        let orientedPreview = try Imaging.load(oriented, maxPixel: 96)
        try check(orientedPreview.width == 64 && orientedPreview.height == 96, "preview is EXIF-upright")
        let previewPixel = try pixel(orientedPreview, x: 12, y: 12)
        try check(previewPixel[2] > 180 && previewPixel[0] < 50, "oriented preview top-left is blue")

        let normalized = directory.appendingPathComponent("normalized.jpg")
        let normalizedCrop = CGRect(x: 8, y: 8, width: 48, height: 70)
        let wasLossless = try Imaging.render(source: oriented, destination: normalized, edit: Edit(crop: normalizedCrop))
        try check(!wasLossless, "EXIF orientation is rasterized during export")
        try verifyOutput(normalized, width: 48, height: 70)
        let normalizedPixel = try pixel(original(normalized), x: 20, y: 25)
        try check(normalizedPixel[2] > 180 && normalizedPixel[0] < 50, "export crop uses upright coordinates")

        let rotated = directory.appendingPathComponent("rotated.jpg")
        let rotatedCrop = CGRect(x: 48, y: -16, width: 96, height: 160)
        let rotationLossless = try Imaging.render(source: source, destination: rotated,
                                                  edit: Edit(crop: rotatedCrop, angle: 90))
        try check(!rotationLossless, "rotation uses Core Image")
        try verifyOutput(rotated, width: 96, height: 160)
        let rotatedImage = try original(rotated)
        let rotatedBlue = try pixel(rotatedImage, x: 10, y: 12)
        let rotatedRed = try pixel(rotatedImage, x: 85, y: 12)
        try check(rotatedBlue[2] > 180 && rotatedBlue[0] < 50, "rotation is clockwise about original center")
        try check(rotatedRed[0] > 180 && rotatedRed[2] < 50, "crop samples rotated area beyond original bounds")

        let tone = Tone(exposure: 0.5, saturation: -100)
        let adjusted = Imaging.adjusted(image, tone)
        let adjustedPixel = try pixel(adjusted, x: 20, y: 20)
        try check(abs(adjustedPixel[0] - adjustedPixel[1]) < 4 && abs(adjustedPixel[1] - adjustedPixel[2]) < 4,
                  "color preview applies saturation")
        let toned = directory.appendingPathComponent("tone.jpg")
        let toneLossless = try Imaging.render(source: source, destination: toned,
                                             edit: Edit(crop: CGRect(x: 0, y: 0, width: 90, height: 60), tone: tone))
        try check(!toneLossless, "color adjustment uses Core Image")
        let tonedPixel = try pixel(original(toned), x: 20, y: 20)
        try check(zip(tonedPixel, adjustedPixel).allSatisfy { abs($0 - $1) < 4 },
                  "export and color preview use the same tone controls")
        try verifyOutput(toned, width: 90, height: 60)
        let sourceAfterExport = try Data(contentsOf: source)
        try check(unedited == sourceAfterExport, "render leaves the source intact")
        try otherFormats(directory, jpeg: source)
        try rawCompanion(directory)
        print("Imaging tests passed")
    }

    private static func otherFormats(_ directory: URL, jpeg: URL) throws {
        let crop = CGRect(x: 16, y: 10, width: 138, height: 90)
        let edit = Edit(crop: crop, tone: Tone(exposure: 0.15))
        for ext in ["png", "tif", "tiff", "heic", "heif", "avif", "bmp", "jp2"] {
            let input = directory.appendingPathComponent("test." + ext)
            guard let format = PhotoFormat.forURL(input) else {
                print("No system codec for \(ext), skipped")
                continue
            }
            let deep = format == .png || format == .tiff
            let alpha = deep ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
            let flags = alpha.rawValue | (deep ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
            let space = [.bmp, .jp2].contains(format) ? CGColorSpace(name: CGColorSpace.sRGB)! : p3
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: deep ? 16 : 8,
                                          bytesPerRow: 0, space: space, bitmapInfo: flags) else {
                throw Failure("creating a \(ext) context")
            }
            context.setFillColor(red: 0.3, green: 0.7, blue: 0.5, alpha: deep ? 0.44 : 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let image = context.makeImage()!
            guard let writer = CGImageDestinationCreateWithURL(input as CFURL, format.outputUTI as CFString, 1, nil)
            else { throw Failure("creating \(ext) fixture") }
            let oriented = ext == "tiff"
            CGImageDestinationAddImage(writer, image, [kCGImagePropertyOrientation: oriented ? 6 : 1] as CFDictionary)
            try check(CGImageDestinationFinalize(writer), "encoding \(ext)")
            let originalBytes = try Data(contentsOf: input)
            let preview = try Imaging.load(input, maxPixel: 96)
            try check(preview.width == (oriented ? 64 : 96), "upright \(ext) thumbnail")
            try check(Imaging.losslessCropGrid(input) == nil, "no JPEG block snapping for \(ext)")
            let output = directory.appendingPathComponent("saved." + ext)
            let change = oriented ? Edit(crop: CGRect(x: 8, y: 8, width: 90, height: 138)) : edit
            let lossless = try Imaging.render(source: input, destination: output, edit: change)
            let result = try original(output)
            let reopened = try Imaging.info(output)
            try check(!lossless && reopened.width == Int(change.crop.width) && reopened.height == Int(change.crop.height),
                      "round trip for \(ext)")
            if deep {
                try check(result.bitsPerComponent == 16, "preserve 16-bit \(ext)")
                try check(result.colorSpace?.name == p3.name, "preserve Display P3 \(ext)")
                try check(result.alphaInfo != .none, "preserve alpha \(ext)")
                var rgba = [UInt8](repeating: 0, count: 4)
                let sampled = rgba.withUnsafeMutableBytes { raw in
                    guard let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 4, space: p3,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                    context.draw(result, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    return true
                }
                try check(sampled && (110...115).contains(rgba[3]), "translucent pixels survived \(ext)")
            }
            let untouched = try Data(contentsOf: input)
            try check(untouched == originalBytes, "source unchanged for \(ext)")
            print("Verified \(ext) preview, crop and render")
        }

        // Synthetic red and green rectangles, encoded once so tests need no external tools.
        for (ext, base64) in [
            ("webp", "UklGRioAAABXRUJQVlA4TB0AAAAvf8AXAA9QwPmP+Q8DmbRNpc95TOyI6H9UVQP4ewA="),
            ("jxl", "/wrXwEoIEBAAsABLKDQmvkZBQQDUvxtjjHH/AiIABBJ4AACS+AcS9PcfqgIA0v39KcPxarw1Ag==")
        ] {
            let input = directory.appendingPathComponent("companion." + ext)
            guard let format = PhotoFormat.forURL(input) else { continue }
            let bytes = Data(base64Encoded: base64)!
            try bytes.write(to: input)
            let output = input.appendingPathExtension("tif")
            _ = try Imaging.render(source: input, destination: output,
                                   edit: Edit(crop: CGRect(x: 80, y: 10, width: 38, height: 72)))
            let rendered = try original(output)
            let color = try pixel(rendered, x: 8, y: 8)
            let after = try Data(contentsOf: input)
            try check(format.isCompanion && format.outputUTI == UTType.tiff.identifier && bytes == after,
                      "never alter the \(ext) source")
            try check(rendered.width == 38 && color[0] > 200 && color[1] < 100, "render \(ext) to TIFF")
            print("Verified \(ext) to TIFF")
        }

        let multiple = directory.appendingPathComponent("stack.tif")
        let page = try original(jpeg)
        let writer = CGImageDestinationCreateWithURL(multiple as CFURL, UTType.tiff.identifier as CFString, 2, nil)!
        for _ in 0..<2 { CGImageDestinationAddImage(writer, page, nil) }
        try check(CGImageDestinationFinalize(writer), "multipage fixture")
        let mismatch = directory.appendingPathComponent("wrong.png")
        try FileManager.default.copyItem(at: jpeg, to: mismatch)
        for invalid in [multiple, mismatch] {
            let info = try? Imaging.info(invalid)
            try check(info == nil, "reject \(invalid.lastPathComponent)")
        }
    }

    private static func rawCompanion(_ directory: URL) throws {
        // Minimal little-endian DNG 1.4 header for a synthetic Bayer array. The
        // active area omits a 10-pixel border, with no embedded JPEG preview.
        let header = """
        SUkqAAgAAAAcAP4ABAABAAAAAAAAAAABBAABAAAAAAQAAAEBBAABAAAAwAMAAAIBAwABAAAAEAAAAAMB
        AwABAAAAAQAAAAYBAwABAAAAI4AAAA8BAgAFAAAAXgEAABABAgAFAAAAZAEAABEBBAABAAAA1AEAABIB
        AwABAAAAAQAAABUBAwABAAAAAQAAABYBBAABAAAAwAMAABcBBAABAAAAAAAeABwBAwABAAAAAQAAAI2C
        AwACAAAAAgACAI6CAQAEAAAAAAEBAhLGAQAEAAAAAQQAABPGAQAEAAAAAQEAABTGAgAKAAAAagEAABbG
        AQADAAAAAAECABfGAwABAAAAAQAAABrGAwABAAAAAAAAAB3GBAABAAAA//8AAB/GAwACAAAACgAKACDG
        AwACAAAA7AOsAyHGCgAJAAAAdAEAACjGBQADAAAAvAEAAFrGAwABAAAAFQAAAAAAAABLT01BAABURVNU
        AABLT01BIFRFU1QAAQAAAAEAAAAAAAAAAQAAAAAAAAABAAAAAAAAAAEAAAABAAAAAQAAAAAAAAABAAAA
        AAAAAAEAAAAAAAAAAQAAAAEAAAABAAAAAQAAAAEAAAABAAAAAQAAAAEAAAABAAAA
        """
        var bytes = Data(base64Encoded: header, options: .ignoreUnknownCharacters)!
        bytes.append(Data(repeating: 192, count: 1024 * 250 * 2))
        bytes.append(Data(repeating: 40, count: 1024 * 710 * 2))
        let input = directory.appendingPathComponent("sensor.DNG")
        let output = input.appendingPathExtension("tif")
        try bytes.write(to: input)
        let info = try Imaging.info(input)
        let preview = try Imaging.load(input, maxPixel: 480)
        try check(info.width == 1004 && info.height == 940 && preview.width == 480, "DNG active area")
        let change = Edit(crop: CGRect(x: 50, y: 50, width: 800, height: 700), tone: Tone(exposure: 0.1))
        _ = try Imaging.render(source: input, destination: output, edit: change)
        let result = try original(output)
        let untouched = try Data(contentsOf: input)
        try check(untouched == bytes && result.bitsPerComponent == 16 && result.width == 800 && result.height == 700,
                  "decoded DNG becomes a 16-bit TIFF companion")
        print("Verified DNG to TIFF")
    }

    private static func fixture(_ url: URL, orientation: Int) throws {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: p3,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw Failure("creating test image")
        }
        let squares: [(CGFloat, CGFloat, [CGFloat])] = [
            (0, 64, [0.88, 0.07, 0.07, 1]),
            (96, 64, [0.07, 0.88, 0.07, 1]),
            (0, 0, [0.07, 0.07, 0.88, 1]),
            (96, 0, [0.88, 0.88, 0.07, 1])
        ]
        for (x, y, components) in squares {
            context.setFillColor(CGColor(colorSpace: p3, components: components)!)
            context.fill(CGRect(x: x, y: y, width: 96, height: 64))
        }
        guard let image = context.makeImage(),
              let writer = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure("creating test JPEG") }
        let exif: [String: Any] = [
            kCGImagePropertyExifPixelXDimension as String: width,
            kCGImagePropertyExifPixelYDimension as String: height,
            kCGImagePropertyExifDateTimeOriginal as String: captureTime,
            kCGImagePropertyExifOffsetTimeOriginal as String: "-05:00",
            kCGImagePropertyExifSubsecTimeOriginal as String: "123",
            kCGImagePropertyExifExposureTime as String: 1.0 / 250,
            kCGImagePropertyExifFNumber as String: 2.8,
            kCGImagePropertyExifISOSpeedRatings as String: [320],
            kCGImagePropertyExifFocalLength as String: 50,
            kCGImagePropertyExifLensModel as String: "Sample 50"
        ]
        let tiff = [
            kCGImagePropertyTIFFMake as String: "Test",
            kCGImagePropertyTIFFModel as String: "Test Camera",
            kCGImagePropertyTIFFDateTime as String: captureTime
        ]
        let options: [String: Any] = [
            kCGImagePropertyOrientation as String: orientation,
            kCGImageDestinationLossyCompressionQuality as String: 0.94,
            kCGImageDestinationEmbedThumbnail as String: true,
            kCGImagePropertyTIFFDictionary as String: tiff,
            kCGImagePropertyExifDictionary as String: exif
        ]
        CGImageDestinationAddImage(writer, image, options as CFDictionary)
        try check(CGImageDestinationFinalize(writer), "writing test JPEG")
    }

    private static func hasEmbeddedJPEG(_ url: URL) throws -> Bool {
        let data = try Data(contentsOf: url)
        // These fixtures use only a JPEG-compressed EXIF thumbnail. ImageIO may synthesize
        // a thumbnail for small inputs, so check the fixture's bytes for a second JPEG start.
        return data.dropFirst(2).range(of: Data([0xff, 0xd8, 0xff])) != nil
    }

    private static func original(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw Failure("decoding \(url.lastPathComponent)")
        }
        return image
    }

    private static func verifyOutput(_ url: URL, width: Int, height: Int) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] else {
            throw Failure("reading \(url.lastPathComponent) metadata")
        }
        let name = url.lastPathComponent
        try check(image.width == width && image.height == height, "\(name) has selected pixel dimensions")
        try check((properties[kCGImagePropertyOrientation as String] as? Int ?? 1) == 1, "\(name) orientation is normalized")
        try check(exif[kCGImagePropertyExifPixelXDimension as String] as? Int == width, "\(name) EXIF width")
        try check(exif[kCGImagePropertyExifPixelYDimension as String] as? Int == height, "\(name) EXIF height")
        try check(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == captureTime, "\(name) capture time")
        try check(exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String == "-05:00", "\(name) time zone")
        try check(exif[kCGImagePropertyExifSubsecTimeOriginal as String] as? String == "123", "\(name) subseconds")
        try check(image.colorSpace?.name == p3.name, "\(name) retains Display P3 profile")
        let hasThumbnail = try hasEmbeddedJPEG(url)
        try check(!hasThumbnail, "\(name) has no stale embedded thumbnail")
    }

    private static func pixel(_ image: CGImage, x: Int, y: Int) throws -> [Int] {
        guard let sample = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else {
            throw Failure("cropping a sample pixel")
        }
        var colors = [UInt8](repeating: 0, count: 4)
        let drawn = colors.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: p3,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        try check(drawn, "sampling a pixel")
        return colors.prefix(3).map(Int.init)
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(message) }
    }
}
