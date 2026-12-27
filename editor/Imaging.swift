import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ImageInfo: Equatable {
    let width: Int
    let height: Int
    let camera: String
    let lens: String
    let exposure: String
}

enum Imaging {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let softwareContext = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let jpegtran = URL(fileURLWithPath: "/opt/homebrew/bin/jpegtran")

    private enum ImageError: LocalizedError {
        case unreadable, invalidCrop, renderFailed, writeFailed

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Could not read this JPEG."
            case .invalidCrop: return "The crop is outside the photo or has no area."
            case .renderFailed: return "Could not render the edited photo."
            case .writeFailed: return "Could not write the edited JPEG."
            }
        }
    }

    static func load(_ url: URL, maxPixel: Int) throws -> CGImage {
        let source = try open(url)
        let options: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceShouldCacheImmediately as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: max(1, maxPixel)
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ImageError.unreadable
        }
        return image
    }

    static func info(_ url: URL) throws -> ImageInfo {
        let properties = try properties(of: open(url))
        let size = try uprightSize(properties)
        let tiff = dictionary(properties, kCGImagePropertyTIFFDictionary)
        let exif = dictionary(properties, kCGImagePropertyExifDictionary)
        let aux = dictionary(properties, kCGImagePropertyExifAuxDictionary)
        let make = string(tiff, kCGImagePropertyTIFFMake)
        let model = string(tiff, kCGImagePropertyTIFFModel)
        let camera = model.lowercased().hasPrefix(make.lowercased()) || make.isEmpty
            ? model
            : [make, model].filter { !$0.isEmpty }.joined(separator: " ")
        let lensModel = string(exif, kCGImagePropertyExifLensModel)
        let lens = lensModel.isEmpty ? string(aux, kCGImagePropertyExifAuxLensModel) : lensModel

        var exposure: [String] = []
        if let time = positiveNumber(exif, kCGImagePropertyExifExposureTime) {
            if time < 0.5, (1 / time).isFinite {
                exposure.append("1/\(String(format: "%.0f", 1 / time)) s")
            } else {
                exposure.append("\(String(format: "%.3g", time)) s")
            }
        }
        if let aperture = positiveNumber(exif, kCGImagePropertyExifFNumber) {
            exposure.append("ƒ/\(String(format: "%.3g", aperture))")
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first,
           iso.intValue > 0 {
            exposure.append("ISO \(iso.intValue)")
        } else if let iso = positiveNumber(exif, kCGImagePropertyExifISOSpeed) {
            exposure.append("ISO \(String(format: "%.0f", iso))")
        }
        if let focalLength = positiveNumber(exif, kCGImagePropertyExifFocalLength) {
            exposure.append("\(String(format: "%.3g", focalLength)) mm")
        }
        return ImageInfo(width: Int(size.width), height: Int(size.height), camera: camera, lens: lens,
                         exposure: exposure.joined(separator: " · "))
    }

    static func adjusted(_ image: CGImage, _ tone: Tone) -> CGImage {
        guard !isNeutral(tone), isFinite(tone) else { return image }
        let input = CIImage(cgImage: image)
        let adjusted = apply(tone, to: input)
        let colorSpace = outputColorSpace(image)
        return previewBitmap(adjusted, width: image.width, height: image.height, colorSpace: colorSpace)
            ?? rasterize(adjusted, in: input.extent, colorSpace: colorSpace)
            ?? image
    }

    static func losslessCropGrid(_ url: URL) -> CGSize? {
        guard FileManager.default.isExecutableFile(atPath: jpegtran.path),
              let source = try? open(url),
              let properties = try? properties(of: source),
              orientation(properties) == 1,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let jpeg = JPEGHeader(data),
              jpeg.canRetainMetadata(in: data),
              let frame = jpeg.frame else { return nil }
        return frame.grid
    }

    /// Returns true when jpegtran wrote the crop without decoding JPEG pixels.
    static func render(source url: URL, destination: URL, edit: Edit) throws -> Bool {
        let source = try open(url)
        let properties = try properties(of: source)
        let orientation = orientation(properties)
        let uprightSize = try uprightSize(properties)
        guard edit.angle.isFinite, isFinite(edit.tone) else { throw ImageError.invalidCrop }
        let angle = edit.angle.truncatingRemainder(dividingBy: 360)
        let crop = try pixelCrop(edit.crop, size: uprightSize, angle: angle)

        let sourceData = try? Data(contentsOf: url, options: .mappedIfSafe)
        let header = sourceData.flatMap(JPEGHeader.init)
        if angle == 0, orientation == 1, isNeutral(edit.tone),
           let sourceData, let frame = header?.frame, header?.canRetainMetadata(in: sourceData) == true,
           Int(crop.minX) % Int(frame.grid.width) == 0,
           Int(crop.minY) % Int(frame.grid.height) == 0,
           let jpeg = losslessCrop(url, alongside: destination, crop: crop) {
            try jpeg.write(to: destination, options: .atomic)
            return true
        }

        guard let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageError.unreadable
        }
        let output: CGImage
        if angle == 0, orientation == 1, isNeutral(edit.tone), let clipped = original.cropping(to: crop) {
            output = clipped
        } else {
            let upright = CIImage(cgImage: original).oriented(forExifOrientation: Int32(orientation))
            let centeredRotation = CGAffineTransform(translationX: uprightSize.width / 2,
                                                      y: uprightSize.height / 2)
                .rotated(by: -angle * .pi / 180)
                .translatedBy(x: -uprightSize.width / 2, y: -uprightSize.height / 2)
            // A rounded crop can sample a fraction of a pixel outside the rotated edge.
            let rotated = angle == 0 ? upright : upright.clampedToExtent().transformed(by: centeredRotation)
            // Core Image uses a bottom-left origin. Crop coordinates use the upright photo's top edge.
            let renderRect = CGRect(x: crop.minX, y: uprightSize.height - crop.maxY,
                                    width: crop.width, height: crop.height)
            guard let rendered = rasterize(apply(edit.tone, to: rotated), in: renderRect,
                                           colorSpace: outputColorSpace(original)) else {
                throw ImageError.renderFailed
            }
            output = rendered
        }

        let destinationData = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(destinationData, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw ImageError.writeFailed }
        var options: [String: Any] = [
            kCGImageDestinationLossyCompressionQuality as String: 0.98,
            kCGImageDestinationEmbedThumbnail as String: false,
            kCGImagePropertyOrientation as String: 1,
            kCGImageDestinationBackgroundColor as String: CGColor(gray: 0, alpha: 1)
        ]
        for key in [kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyExifAuxDictionary] {
            options[key as String] = properties[key as String]
        }
        var exif = dictionary(properties, kCGImagePropertyExifDictionary)
        exif[kCGImagePropertyExifPixelXDimension as String] = output.width
        exif[kCGImagePropertyExifPixelYDimension as String] = output.height
        var tiff = dictionary(properties, kCGImagePropertyTIFFDictionary)
        tiff[kCGImagePropertyTIFFOrientation as String] = 1
        options[kCGImagePropertyExifDictionary as String] = exif
        options[kCGImagePropertyTIFFDictionary as String] = tiff
        CGImageDestinationAddImage(writer, output, options as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw ImageError.writeFailed }

        let encoded = destinationData as Data
        // Keep the original EXIF records, including MakerNote and capture-time tags that
        // aren't necessarily rewritten by ImageIO, when the output uses the same color model.
        if let sourceData, let header,
           original.colorSpace?.model == output.colorSpace?.model,
           let exifSegment = header.segments.first(where: { $0.isExif(in: sourceData) }),
           let patchedExif = exifSegment.updatedExif(in: sourceData, width: output.width,
                                                      height: output.height),
           let outputHeader = JPEGHeader(encoded) {
            var result = Data(encoded.prefix(2))
            result.reserveCapacity(encoded.count + patchedExif.count)
            // Keep JFIF first for readers that expect it.
            let prefix = outputHeader.segments.prefix(while: { $0.marker == 0xe0 })
            for segment in prefix { result.append(encoded[segment.range]) }
            result.append(patchedExif)
            for segment in outputHeader.segments.dropFirst(prefix.count) where !segment.isExif(in: encoded) {
                result.append(encoded[segment.range])
            }
            result.append(encoded[outputHeader.scanStart...])
            try result.write(to: destination, options: .atomic)
        } else {
            try encoded.write(to: destination, options: .atomic)
        }
        return false
    }

    private static func open(_ url: URL) throws -> CGImageSource {
        let options = [kCGImageSourceShouldCache as String: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              (CGImageSourceGetType(source) as String?) == UTType.jpeg.identifier else {
            throw ImageError.unreadable
        }
        return source
    }

    private static func properties(of source: CGImageSource) throws -> [String: Any] {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            throw ImageError.unreadable
        }
        return properties
    }

    private static func orientation(_ properties: [String: Any]) -> Int {
        let value = (properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        return (1...8).contains(value) ? value : 1
    }

    private static func uprightSize(_ properties: [String: Any]) throws -> CGSize {
        guard let width = positiveNumber(properties, kCGImagePropertyPixelWidth),
              let height = positiveNumber(properties, kCGImagePropertyPixelHeight),
              width <= 65_535, height <= 65_535 else { throw ImageError.unreadable }
        return orientation(properties) >= 5 ? CGSize(width: height, height: width)
                                             : CGSize(width: width, height: height)
    }

    private static func pixelCrop(_ rect: CGRect, size: CGSize, angle: Double) throws -> CGRect {
        let bounds = CGRect(origin: .zero, size: size)
        let rect = rect == .zero ? bounds : rect
        let crop = CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(),
                          width: rect.width.rounded(), height: rect.height.rounded())
        guard !crop.isEmpty, crop.width <= 65_535, crop.height <= 65_535,
              crop.minX.isFinite, crop.minY.isFinite, crop.width.isFinite, crop.height.isFinite else {
            throw ImageError.invalidCrop
        }
        if angle == 0 {
            guard bounds.contains(crop) else { throw ImageError.invalidCrop }
        } else {
            let rotation = CGAffineTransform(translationX: bounds.midX, y: bounds.midY)
                .rotated(by: angle * .pi / 180)
                .translatedBy(x: -bounds.midX, y: -bounds.midY)
            // Rounding independently can move a crop corner by up to two pixels.
            let tolerantBounds = bounds.insetBy(dx: -2, dy: -2)
            let corners = [CGPoint(x: crop.minX, y: crop.minY), CGPoint(x: crop.maxX, y: crop.minY),
                           CGPoint(x: crop.minX, y: crop.maxY), CGPoint(x: crop.maxX, y: crop.maxY)]
            guard corners.allSatisfy({ tolerantBounds.contains($0.applying(rotation.inverted())) }) else {
                throw ImageError.invalidCrop
            }
        }
        return crop
    }

    private static func outputColorSpace(_ image: CGImage) -> CGColorSpace {
        guard let space = image.colorSpace, space.model == .rgb else { return sRGB }
        return space
    }

    private static func rasterize(_ image: CIImage, in rect: CGRect, colorSpace: CGColorSpace) -> CGImage? {
        context.createCGImage(image, from: rect, format: .RGBA8, colorSpace: colorSpace)
            ?? softwareContext.createCGImage(image, from: rect, format: .RGBA8, colorSpace: colorSpace)
    }

    private static func previewBitmap(
        _ image: CIImage, width: Int, height: Int, colorSpace: CGColorSpace
    ) -> CGImage? {
        let (rowBytes, rowOverflow) = width.multipliedReportingOverflow(by: 4)
        let (byteCount, imageOverflow) = rowBytes.multipliedReportingOverflow(by: height)
        guard !rowOverflow, !imageOverflow, let bytes = malloc(byteCount) else { return nil }
        guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: byteCount, releaseData: { _, data, _ in
            free(UnsafeMutableRawPointer(mutating: data))
        }) else {
            free(bytes)
            return nil
        }
        // Render into the final RGBA buffer so Core Graphics can draw it directly.
        let destination = CIRenderDestination(bitmapData: bytes, width: width, height: height,
                                              bytesPerRow: rowBytes, format: .RGBA8)
        destination.colorSpace = colorSpace
        destination.alphaMode = .premultiplied
        destination.isFlipped = true
        do {
            let task = try context.startTask(toRender: image, to: destination)
            _ = try task.waitUntilCompleted()
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: rowBytes, space: colorSpace,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        } catch {
            return nil
        }
    }

    private static func isNeutral(_ tone: Tone) -> Bool {
        tone.exposure == 0 && tone.contrast == 0 && tone.highlights == 0
            && tone.shadows == 0 && tone.warmth == 0 && tone.saturation == 0
    }

    private static func isFinite(_ tone: Tone) -> Bool {
        [tone.exposure, tone.contrast, tone.highlights, tone.shadows, tone.warmth, tone.saturation]
            .allSatisfy(\.isFinite)
    }

    private static func apply(_ tone: Tone, to input: CIImage) -> CIImage {
        var image = input
        if tone.exposure != 0 {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: tone.exposure])
        }
        if tone.shadows != 0 || tone.highlights != 0 {
            image = image.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0),
                "inputPoint1": CIVector(x: 0.25, y: 0.25 + tone.shadows * 0.0011),
                "inputPoint2": CIVector(x: 0.5, y: 0.5),
                "inputPoint3": CIVector(x: 0.75, y: 0.75 + tone.highlights * 0.0011),
                "inputPoint4": CIVector(x: 1, y: 1)
            ])
        }
        if tone.warmth != 0 {
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 + tone.warmth * 0.0012, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 - tone.warmth * 0.0017, w: 0)
            ])
        }
        if tone.contrast != 0 || tone.saturation != 0 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + tone.contrast / 200,
                kCIInputSaturationKey: 1 + tone.saturation / 100
            ])
        }
        return image
    }

    private static func losslessCrop(_ source: URL, alongside destination: URL, crop: CGRect) -> Data? {
        guard FileManager.default.isExecutableFile(atPath: jpegtran.path) else { return nil }
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".jpegtran-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let process = Process()
        process.executableURL = jpegtran
        process.arguments = [
            "-copy", "all", "-perfect", "-crop",
            "\(Int(crop.width))x\(Int(crop.height))+\(Int(crop.minX))+\(Int(crop.minY))",
            "-outfile", temporary.path, source.path
        ]
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0,
              let data = try? Data(contentsOf: temporary, options: .mappedIfSafe),
              let header = JPEGHeader(data),
              let frame = header.frame,
              frame.width == Int(crop.width), frame.height == Int(crop.height) else { return nil }
        return header.removingThumbnails(from: data, width: frame.width, height: frame.height)
    }

    private static func dictionary(_ properties: [String: Any], _ key: CFString) -> [String: Any] {
        properties[key as String] as? [String: Any] ?? [:]
    }

    private static func string(_ properties: [String: Any], _ key: CFString) -> String {
        (properties[key as String] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func positiveNumber(_ properties: [String: Any], _ key: CFString) -> Double? {
        guard let number = (properties[key as String] as? NSNumber)?.doubleValue,
              number.isFinite, number > 0 else { return nil }
        return number
    }
}

private struct JPEGHeader {
    struct Segment {
        let marker: UInt8
        let range: Range<Int>
        let payload: Range<Int>

        func starts(with signature: String, in data: Data) -> Bool {
            data[payload].starts(with: signature.utf8)
        }

        func isExif(in data: Data) -> Bool {
            marker == 0xe1 && starts(with: "Exif\0\0", in: data)
        }

        func updatedExif(in data: Data, width: Int, height: Int) -> Data? {
            let tiffOffset = payload.lowerBound - range.lowerBound + 6
            guard var exif = ExifSegment(Data(data[range]), tiffOffset: tiffOffset),
                  exif.update(width: width, height: height) else { return nil }
            return exif.bytes
        }
    }

    struct Frame {
        let width: Int
        let height: Int
        let grid: CGSize
    }

    let segments: [Segment]
    let frame: Frame?
    let scanStart: Int

    init?(_ data: Data) {
        guard data.count >= 4, data[0] == 0xff, data[1] == 0xd8 else { return nil }
        var segments: [Segment] = []
        var frame: Frame?
        var position = 2
        let frameMarkers: Set<UInt8> = [0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7,
                                         0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf]
        while position < data.count {
            let start = position
            guard data[position] == 0xff else { return nil }
            while position < data.count, data[position] == 0xff { position += 1 }
            guard position < data.count else { return nil }
            let marker = data[position]
            position += 1
            if marker == 0xda {
                self.segments = segments
                self.frame = frame
                scanStart = start
                return
            }
            guard position + 2 <= data.count else { return nil }
            let length = Int(data[position]) * 256 + Int(data[position + 1])
            guard length >= 2, position + length <= data.count else { return nil }
            let payload = position + 2 ..< position + length
            let segment = Segment(marker: marker, range: start ..< position + length, payload: payload)
            if frameMarkers.contains(marker) {
                frame = Self.readFrame(data, payload)
            }
            segments.append(segment)
            position += length
        }
        return nil
    }

    private static func readFrame(_ data: Data, _ payload: Range<Int>) -> Frame? {
        let start = payload.lowerBound
        guard payload.count >= 6 else { return nil }
        let height = Int(data[start + 1]) * 256 + Int(data[start + 2])
        let width = Int(data[start + 3]) * 256 + Int(data[start + 4])
        let components = Int(data[start + 5])
        guard width > 0, height > 0, components > 0, payload.count >= 6 + components * 3 else { return nil }
        // libjpeg treats a one-component crop as an 8x8 block even with larger sampling factors.
        if components == 1 {
            return Frame(width: width, height: height, grid: CGSize(width: 8, height: 8))
        }
        var maxHorizontal = 1
        var maxVertical = 1
        for component in 0..<components {
            let sampling = data[start + 7 + component * 3]
            maxHorizontal = max(maxHorizontal, Int(sampling >> 4))
            maxVertical = max(maxVertical, Int(sampling & 0x0f))
        }
        return Frame(width: width, height: height,
                     grid: CGSize(width: 8 * maxHorizontal, height: 8 * maxVertical))
    }

    func removingThumbnails(from data: Data, width: Int, height: Int) -> Data? {
        var result = Data(data.prefix(2))
        result.reserveCapacity(data.count)
        for segment in segments {
            if segment.isExif(in: data) {
                guard let patched = segment.updatedExif(in: data, width: width, height: height) else { return nil }
                result.append(patched)
            } else if segment.marker == 0xe0, segment.starts(with: "JFXX\0", in: data) {
                continue
            } else if segment.marker == 0xe0, segment.starts(with: "JFIF\0", in: data),
                      segment.payload.count > 14 {
                // Keep JFIF density and replace the two thumbnail dimensions with zero.
                result.append(contentsOf: [0xff, 0xe0, 0x00, 0x10])
                result.append(data[segment.payload.prefix(12)])
                result.append(contentsOf: [0, 0])
            } else if segment.marker == 0xed, segment.starts(with: "Photoshop 3.0\0", in: data) {
                guard let patched = Self.withoutPhotoshopThumbnail(data, segment) else { return nil }
                result.append(patched)
            } else {
                result.append(data[segment.range])
            }
        }
        result.append(data[scanStart...])
        return result
    }

    func canRetainMetadata(in data: Data) -> Bool {
        // JPEG derivatives omit auxiliary pictures and XMP-embedded preview images.
        // Fall back to ImageIO when copied markers would retain their old references.
        !segments.contains { segment in
            if segment.marker == 0xe2, segment.starts(with: "MPF\0", in: data) { return true }
            if segment.marker == 0xe1, segment.starts(with: "http://ns.adobe.com/", in: data) {
                return data[segment.payload].range(of: Data("Thumbnails".utf8)) != nil
            }
            return false
        }
    }

    private static func withoutPhotoshopThumbnail(_ data: Data, _ segment: Segment) -> Data? {
        var result = Data([0xff, 0xed, 0, 0])
        result.append(data[segment.payload.prefix(14)])
        var start = segment.payload.lowerBound + 14
        while start < segment.payload.upperBound {
            guard start + 7 <= segment.payload.upperBound,
                  data[start ..< start + 4].starts(with: "8BIM".utf8) else { return nil }
            let identifier = Int(data[start + 4]) * 256 + Int(data[start + 5])
            let nameBytes = Int(data[start + 6]) + 1
            let sizeOffset = start + 6 + nameBytes + nameBytes % 2
            guard sizeOffset + 4 <= segment.payload.upperBound else { return nil }
            var size = 0
            for byte in data[sizeOffset ..< sizeOffset + 4] { size = size * 256 + Int(byte) }
            let end = sizeOffset + 4 + size + size % 2
            guard end <= segment.payload.upperBound else { return nil }
            if identifier != 0x0409, identifier != 0x040c {
                result.append(data[start..<end])
            }
            start = end
        }
        let length = result.count - 2
        result[2] = UInt8(length >> 8)
        result[3] = UInt8(length & 0xff)
        return result
    }
}

/// Edits TIFF values in place so offsets inside proprietary EXIF tags stay intact.
private struct ExifSegment {
    var bytes: Data
    let base: Int
    let littleEndian: Bool

    init?(_ bytes: Data, tiffOffset: Int) {
        guard tiffOffset + 8 <= bytes.count else { return nil }
        let order = bytes[tiffOffset ..< tiffOffset + 2]
        guard order.elementsEqual([0x49, 0x49]) || order.elementsEqual([0x4d, 0x4d]) else { return nil }
        self.bytes = bytes
        base = tiffOffset
        littleEndian = bytes[tiffOffset] == 0x49
        guard read(base + 2, count: 2) == 42 else { return nil }
    }

    mutating func update(width: Int, height: Int) -> Bool {
        guard let rootOffset = read(base + 4, count: 4),
              let primary = directory(rootOffset) else { return false }
        var exifOffset: Int?
        for entry in primary.entries {
            switch read(entry, count: 2) {
            case 0x0100: updateValue(entry, width)
            case 0x0101: updateValue(entry, height)
            case 0x0112: updateValue(entry, 1)
            case 0x8769: exifOffset = read(entry + 8, count: 4)
            default: break
            }
        }
        if let exifOffset {
            guard let exif = directory(exifOffset) else { return false }
            for entry in exif.entries {
                switch read(entry, count: 2) {
                case 0xa002: updateValue(entry, width)
                case 0xa003: updateValue(entry, height)
                default: break
                }
            }
        }
        if let thumbnailOffset = read(primary.next, count: 4), thumbnailOffset > 0,
           let thumbnail = directory(thumbnailOffset) {
            var jpegOffset: Int?
            var jpegSize: Int?
            for entry in thumbnail.entries {
                switch read(entry, count: 2) {
                case 0x0201: jpegOffset = read(entry + 8, count: 4)
                case 0x0202: jpegSize = read(entry + 8, count: 4)
                default: break
                }
            }
            // Blank a recognized JPEG preview and unlink the thumbnail directory.
            if let jpegOffset, let jpegSize, jpegSize >= 4, base + jpegOffset + jpegSize <= bytes.count,
               bytes[base + jpegOffset] == 0xff, bytes[base + jpegOffset + 1] == 0xd8 {
                bytes.resetBytes(in: base + jpegOffset ..< base + jpegOffset + jpegSize)
            }
        }
        write(primary.next, 0, count: 4)
        return true
    }

    private func directory(_ offset: Int) -> (entries: StrideTo<Int>, next: Int)? {
        let start = base + offset
        guard offset >= 8, let count = read(start, count: 2) else { return nil }
        let next = start + 2 + count * 12
        guard next + 4 <= bytes.count else { return nil }
        return (stride(from: start + 2, to: next, by: 12), next)
    }

    private mutating func updateValue(_ entry: Int, _ value: Int) {
        guard read(entry + 4, count: 4) == 1 else { return }
        switch read(entry + 2, count: 2) {
        case 3: write(entry + 8, value, count: 2)
        case 4: write(entry + 8, value, count: 4)
        default: break
        }
    }

    private func read(_ position: Int, count: Int) -> Int? {
        guard position >= base, position + count <= bytes.count else { return nil }
        var result = 0
        for offset in 0..<count {
            let shift = (littleEndian ? offset : count - 1 - offset) * 8
            result |= Int(bytes[position + offset]) << shift
        }
        return result
    }

    private mutating func write(_ position: Int, _ value: Int, count: Int) {
        for offset in 0..<count {
            let shift = (littleEndian ? offset : count - 1 - offset) * 8
            bytes[position + offset] = UInt8(truncatingIfNeeded: value >> shift)
        }
    }
}
