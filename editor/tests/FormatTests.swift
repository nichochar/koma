import CoreGraphics
import Foundation
import ImageIO

/// Test ImageIO and the file transaction together, including the actual
/// extensions used on disk, with no photo library or live editor.
@main
struct FormatTests {
    private struct Failure: Error {
        let filename: String
        let operation: String
    }

    static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".local/formats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let samples = ["jpg", "PNG", "tif", "TIFF", "heic", "heif", "avif", "bmp", "jp2", "webp", "jxl"]
        var verified: [String] = []
        for suffix in samples {
            let photo = root.appendingPathComponent("frame." + suffix)
            guard let format = PhotoFormat.forURL(photo) else {
                if ["jpg", "PNG", "tif", "TIFF", "webp"].contains(suffix) {
                    throw Failure(filename: photo.lastPathComponent, operation: "required image codec unavailable")
                }
                continue
            }
            try autoreleasepool {
                try fixture(photo, format)
                try roundTrip(photo, format)
            }
            verified.append(suffix)
        }
        print("Archive and renderer round trips passed for", verified.joined(separator: ", "))
    }

    private static func roundTrip(_ photo: URL, _ format: PhotoFormat) throws {
        func check(_ condition: @autoclosure () throws -> Bool, _ operation: String) throws {
            guard try condition() else { throw Failure(filename: photo.lastPathComponent, operation: operation) }
        }
        let bytes = try Data(contentsOf: photo)
        let initial = try Archive.open(photo)
        let note = ReviewNote(reason: "Keep the green band.", pick: true)
        let edit = Edit(crop: CGRect(x: 8, y: 8, width: 80, height: 64), tone: Tone(exposure: 0.15))
        let saved = try Archive.save(initial, edit: edit, review: note, render: Imaging.render)
        let target = format.isCompanion ? photo.appendingPathExtension("koma.tif") : photo
        try check(saved.outputURL == target && saved.thumbnailURL == target, "save path")
        try check(try Data(contentsOf: saved.source) == bytes, "original preservation")
        let visible = try Imaging.info(target)
        try check(visible.width == 80 && visible.height == 64, "full resolution crop")
        let next = try Archive.open(photo)
        try check(next.edit == edit && next.review == note, "reopen saved note and edit")
        // The second crop reaches outside the first. Reusing the derivative
        // instead of the original would fail or yield a different size.
        let change = Edit(crop: CGRect(x: 13, y: 6, width: 105, height: 72))
        let revised = try Archive.save(next, edit: change, render: Imaging.render)
        let revisedInfo = try Imaging.info(target)
        try check(revisedInfo.width == 105 && revisedInfo.height == 72, "second crop")
        try check(revised.edit == change && revised.review == nil, "re-edit")
        let restored = try Archive.restore(revised)
        try check(try Data(contentsOf: photo) == bytes && restored.edit == nil, "byte-exact restore")
        if format.isCompanion {
            try check(!FileManager.default.fileExists(atPath: target.path), "retire managed TIFF")
        }
    }

    private static func fixture(_ photo: URL, _ format: PhotoFormat) throws {
        // Synthetic red and green rectangles. These two decoders lack a
        // corresponding macOS encoder, so use pre-encoded test pixels.
        let sample: String?
        switch format {
        case .webp: sample = "UklGRioAAABXRUJQVlA4TB0AAAAvf8AXAA9QwPmP+Q8DmbRNpc95TOyI6H9UVQP4ewA="
        case .jxl: sample = "/wrXwEoIEBAAsABLKDQmvkZBQQDUvxtjjHH/AiIABBJ4AACS+AcS9PcfqgIA0v39KcPxarw1Ag=="
        default: sample = nil
        }
        if let sample {
            try Data(base64Encoded: sample)!.write(to: photo)
            return
        }
        let context = CGContext(data: nil, width: 192, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 192, height: 128))
        context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        context.fill(CGRect(x: 80, y: 0, width: 112, height: 128))
        guard let writer = CGImageDestinationCreateWithURL(photo as CFURL, format.outputUTI as CFString, 1, nil),
              let pixels = context.makeImage() else {
            throw Failure(filename: photo.lastPathComponent, operation: "create fixture")
        }
        CGImageDestinationAddImage(writer, pixels, nil)
        guard CGImageDestinationFinalize(writer) else {
            throw Failure(filename: photo.lastPathComponent, operation: "encode fixture")
        }
    }
}
