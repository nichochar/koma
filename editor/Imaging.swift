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
        case unreadable, multipleImages, invalidCrop, renderFailed, writeFailed, unsupportedOutput

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Could not read this photo. Check the format and filename extension."
            case .multipleImages: return "Choose a single still image. Sequences and multipage files cannot be edited."
            case .unsupportedOutput: return "This edit would lose image depth or transparency. The original is unchanged."
            case .invalidCrop: return "The crop is outside the photo or has no area."
            case .renderFailed: return "Could not render the edited photo."
            case .writeFailed: return "Could not write the edited photo."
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
        guard PhotoFormat.forURL(url) == .jpeg,
              FileManager.default.isExecutableFile(atPath: jpegtran.path),
              let source = try? open(url),
              let properties = try? properties(of: source),
              orientation(properties) == 1,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let jpeg = jpegHeader(data), jpeg.retain else { return nil }
        return CGSize(width: Int(jpeg.tile_w), height: Int(jpeg.tile_h))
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

        guard let format = PhotoFormat.forURL(url),
              PhotoFormat.forURL(destination)?.rawValue == format.codec.output else { throw ImageError.writeFailed }
        let sourceData = format == .jpeg ? try? Data(contentsOf: url, options: .mappedIfSafe) : nil
        let header = sourceData.flatMap(jpegHeader)
        if angle == 0, orientation == 1, isNeutral(edit.tone),
           let header, header.retain,
           Int(crop.minX) % Int(header.tile_w) == 0,
           Int(crop.minY) % Int(header.tile_h) == 0,
           let jpeg = losslessCrop(url, alongside: destination, crop: crop) {
            try jpeg.write(to: destination, options: .atomic)
            return true
        }

        guard let original = CGImageSourceCreateImageAtIndex(source, 0, nil),
              original.width == Int(orientation >= 5 ? uprightSize.height : uprightSize.width),
              original.height == Int(orientation >= 5 ? uprightSize.width : uprightSize.height) else {
            throw ImageError.unreadable
        }
        // Never publish a lower-precision file over an integer or float master.
        let depth = (properties[kCGImagePropertyDepth as String] as? NSNumber)?.intValue
            ?? original.bitsPerComponent
        guard format.isCompanion || format == .jpeg ||
            (depth <= 16 && !original.bitmapInfo.contains(.floatComponents)) else {
            throw ImageError.unsupportedOutput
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
                                           colorSpace: outputColorSpace(original),
                                           precision: original.bitsPerComponent > 8 ? .RGBA16 : .RGBA8) else {
                throw ImageError.renderFailed
            }
            output = rendered
        }

        let destinationData = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(destinationData, format.outputUTI as CFString, 1, nil)
        else { throw ImageError.writeFailed }
        var options: [String: Any] = [
            kCGImageDestinationEmbedThumbnail as String: false,
            kCGImagePropertyOrientation as String: 1
        ]
        if format.codec.quality > 0 {
            options[kCGImageDestinationLossyCompressionQuality as String] = format.codec.quality
        }
        if format == .jpeg {
            options[kCGImageDestinationBackgroundColor as String] = CGColor(gray: 0, alpha: 1)
        }
        for key in [kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyExifAuxDictionary] {
            options[key as String] = properties[key as String]
        }
        var exif = dictionary(properties, kCGImagePropertyExifDictionary)
        exif[kCGImagePropertyExifPixelXDimension as String] = output.width
        exif[kCGImagePropertyExifPixelYDimension as String] = output.height
        var tiff = dictionary(properties, kCGImagePropertyTIFFDictionary)
        tiff[kCGImagePropertyTIFFOrientation as String] = 1
        if format.outputUTI == PhotoFormat.tiff.uti {
            tiff[kCGImagePropertyTIFFCompression as String] = 5 // LZW, including for a previously JPEG-compressed TIFF.
        }
        options[kCGImagePropertyExifDictionary as String] = exif
        options[kCGImagePropertyTIFFDictionary as String] = tiff
        CGImageDestinationAddImage(writer, output, options as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw ImageError.writeFailed }

        let encoded = destinationData as Data
        if format != .jpeg {
            // Some OS encoders succeed while silently reducing precision or dropping alpha.
            guard let check = CGImageSourceCreateWithData(encoded as CFData, nil),
                  CGImageSourceGetType(check) as String? == format.outputUTI,
                  CGImageSourceGetCount(check) == 1 else { throw ImageError.writeFailed }
            let result = try self.properties(of: check)
            guard try self.uprightSize(result) == crop.size, self.orientation(result) == 1 else {
                throw ImageError.writeFailed
            }
            let outputDepth = result[kCGImagePropertyDepth as String] as? Int ?? 0
            guard iris_output_safe(
                format.rawValue, Int32(clamping: depth), Int32(clamping: original.bitsPerComponent),
                Int32(clamping: outputDepth), properties[kCGImagePropertyHasAlpha as String] as? Bool == true,
                result[kCGImagePropertyHasAlpha as String] as? Bool == true
            ) else {
                throw ImageError.unsupportedOutput
            }
        }
        // Keep the original EXIF records, including MakerNote and capture-time tags that
        // aren't necessarily rewritten by ImageIO, when the output uses the same color model.
        if let sourceData, let header, header.exif > 0,
           original.colorSpace?.model == output.colorSpace?.model,
           let result = rewriteJPEG(encoded, exif: sourceData[Int(header.exif)..<Int(header.exif_end)],
                                    width: output.width, height: output.height) {
            try result.write(to: destination, options: .atomic)
        } else {
            try encoded.write(to: destination, options: .atomic)
        }
        return false
    }

    private static func open(_ url: URL) throws -> CGImageSource {
        let options = [kCGImageSourceShouldCache as String: false] as CFDictionary
        guard let format = PhotoFormat.forURL(url),
              let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let uti = CGImageSourceGetType(source) as String?,
              format.accepts(uti), CGImageSourceGetStatus(source) == .statusComplete else {
            throw ImageError.unreadable
        }
        guard CGImageSourceGetCount(source) == 1 else { throw ImageError.multipleImages }
        if format == .raw, UTType(filenameExtension: url.pathExtension.lowercased())?.identifier != uti {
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

    private static func rasterize(
        _ image: CIImage, in rect: CGRect, colorSpace: CGColorSpace, precision: CIFormat = .RGBA8
    ) -> CGImage? {
        context.createCGImage(image, from: rect, format: precision, colorSpace: colorSpace)
            ?? softwareContext.createCGImage(image, from: rect, format: precision, colorSpace: colorSpace)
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
              let frame = jpegHeader(data), frame.retain,
              frame.width == Int(crop.width), frame.height == Int(crop.height) else { return nil }
        return rewriteJPEG(data, exif: Data(), width: Int(frame.width), height: Int(frame.height))
    }

    private static func jpegHeader(_ data: Data) -> iris_JPEGInfo? {
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let info = iris_jpeg_header(bytes.baseAddress, bytes.count)
            return info.scan > 0 && info.tile_w > 0 && info.tile_h > 0 ? info : nil
        }
    }

    // Blood checks each length before applying a marker edit. Keep the output
    // private until the complete rewrite has succeeded.
    private static func rewriteJPEG(_ data: Data, exif: Data, width: Int, height: Int) -> Data? {
        let (capacity, overflow) = data.count.addingReportingOverflow(exif.count)
        guard !overflow else { return nil }
        var result = Data(count: capacity)
        let count = result.withUnsafeMutableBytes { target in
            data.withUnsafeBytes { input in
                exif.withUnsafeBytes { metadata in
                    iris_jpeg_rewrite(input.bindMemory(to: UInt8.self).baseAddress, input.count,
                                      metadata.bindMemory(to: UInt8.self).baseAddress, metadata.count,
                                      target.bindMemory(to: UInt8.self).baseAddress, target.count,
                                      UInt64(width), UInt64(height))
                }
            }
        }
        guard count > 0, count <= capacity else { return nil }
        result.count = Int(count)
        return result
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
