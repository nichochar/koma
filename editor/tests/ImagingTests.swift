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
        print("Imaging tests passed")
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
