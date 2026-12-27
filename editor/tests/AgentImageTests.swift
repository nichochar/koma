import CoreGraphics
import Foundation
import ImageIO

@main
struct AgentImageTests {
    private struct Failure: LocalizedError {
        let errorDescription: String?

        init(_ message: String) { errorDescription = message }
    }

    static func main() throws {
        let landscape = try fixture(width: 180, height: 120)
        let landscapeSize = CGSize(width: 360, height: 240)
        let turn = Edit(crop: CGRect(x: 90, y: -40, width: 180, height: 190), angle: 90)
        let tone = Tone(saturation: -100)

        let original = try decode(AgentImages.preview(landscape, sourceSize: landscapeSize,
                                                      edit: Edit(crop: turn.crop, angle: 90, tone: tone),
                                                      kind: "original", maxPixel: 90))
        try check(original.width == 90 && original.height == 60, "Original preview fits the requested size")
        let originalRed = try pixel(original, x: 14, y: 14)
        try check(originalRed[0] > 220 && originalRed[1] < 35, "Original preview shows the unedited top left")

        let cropped = try decode(AgentImages.preview(landscape, sourceSize: landscapeSize, edit: turn,
                                                     kind: "edited", maxPixel: 1600))
        try check(cropped.width == 90 && cropped.height == 95, "Crop coordinates map from the full-size source")
        let clockwiseBlue = try pixel(cropped, x: 12, y: 15)
        let clockwiseRed = try pixel(cropped, x: 75, y: 15)
        try check(clockwiseBlue[2] > 220 && clockwiseBlue[0] < 35, "Clockwise rotation places blue at the top left")
        try check(clockwiseRed[0] > 220 && clockwiseRed[2] < 35, "Clockwise rotation places red at the top right")

        let overlay = try decode(AgentImages.preview(landscape, sourceSize: landscapeSize, edit: turn,
                                                     kind: "overlay", maxPixel: 1600))
        try check(overlay.width == 140 && overlay.height == 200, "Overlay encloses the whole quarter-turned photo")
        let dimBlue = try pixel(overlay, x: 16, y: 50)
        let brightBlue = try pixel(overlay, x: 40, y: 50)
        let border = try pixel(overlay, x: 25, y: 50)
        try check(dimBlue[2] < 120 && brightBlue[2] > 220, "Overlay dims only the area outside the crop")
        try check(border.allSatisfy { $0 > 220 }, "Overlay outlines the crop in white")

        let portrait = try fixture(width: 120, height: 180)
        let portraitSize = CGSize(width: 240, height: 360)
        let leftTurn = Edit(crop: CGRect(x: -60, y: 60, width: 360, height: 240), angle: -90)
        let counterclockwise = try decode(AgentImages.preview(portrait, sourceSize: portraitSize, edit: leftTurn,
                                                              kind: "edited", maxPixel: 96))
        try check(counterclockwise.width == 96 && counterclockwise.height == 64,
                  "A rotated portrait fits the requested pixel limit")
        let counterclockwiseGreen = try pixel(counterclockwise, x: 12, y: 12)
        try check(counterclockwiseGreen[1] > 220 && counterclockwiseGreen[0] < 35,
                  "Counterclockwise rotation places green at the top left")

        let grayscale = try decode(AgentImages.preview(portrait, sourceSize: portraitSize,
                                                       edit: Edit(crop: .zero, tone: tone), kind: "edited", maxPixel: 96))
        let gray = try pixel(grayscale, x: 12, y: 12)
        try check(abs(gray[0] - gray[1]) < 6 && abs(gray[1] - gray[2]) < 6, "The edited preview applies Koma tone controls")

        let sheet = try decode(AgentImages.contactSheet([(7, landscape), (19, nil), (104, portrait)]))
        try check(sheet.width == 1088 && sheet.height == 288, "Three frames use three columns including the missing frame")
        let landscapeEdge = try pixel(sheet, x: 34, y: 30)
        let portraitEdge = try pixel(sheet, x: 738, y: 50)
        let portraitRed = try pixel(sheet, x: 850, y: 50)
        try check(landscapeEdge.allSatisfy { $0 < 45 } && portraitEdge.allSatisfy { $0 < 45 },
                  "Landscape and portrait thumbnails have room to fit")
        try check(portraitRed[0] > 220 && portraitRed[1] < 35, "The portrait is centered in its cell")
        let fullSheet = try decode(AgentImages.contactSheet((1...12).map { ($0, landscape) }))
        try check(fullSheet.width == 1442 && fullSheet.height == 812, "Twelve frames use four columns and three rows")
        print("Agent image tests passed")
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message) }
    }

    private static func fixture(width: Int, height: Int) throws -> CGImage {
        let colors: [[UInt8]] = [[240, 20, 20, 255], [20, 240, 20, 255], [20, 20, 240, 255], [240, 240, 20, 255]]
        var bytes = [UInt8]()
        for y in 0..<height {
            for x in 0..<width {
                let index = (y < height / 2 ? 0 : 2) + (x < width / 2 ? 0 : 1)
                bytes.append(contentsOf: colors[index])
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw Failure("Could not create synthetic image")
        }
        return image
    }

    private static func decode(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            throw Failure("Could not read JPEG output")
        }
        for key in [kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
            try check(properties[key as String] == nil, "Preview does not include \(key) metadata")
        }
        if let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            let outputKeys = [kCGImagePropertyExifColorSpace, kCGImagePropertyExifPixelXDimension,
                              kCGImagePropertyExifPixelYDimension].map { $0 as String }
            try check(Set(exif.keys).isSubset(of: Set(outputKeys)), "EXIF describes only the newly generated image")
        }
        return image
    }

    private static func pixel(_ image: CGImage, x: Int, y: Int) throws -> [Int] {
        guard let sample = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure("Could not crop sample pixel") }
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw Failure("Could not read sample pixel")
            }
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return bytes.prefix(3).map(Int.init)
    }
}
