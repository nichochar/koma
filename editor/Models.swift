import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Tone: Codable, Equatable {
    var exposure = 0.0
    var contrast = 0.0
    var highlights = 0.0
    var shadows = 0.0
    var warmth = 0.0
    var saturation = 0.0
}

struct Edit: Codable, Equatable {
    var crop: CGRect
    var angle: Double = 0
    var tone = Tone()
}

struct ReviewNote: Codable, Equatable {
    let reason: String
    let pick: Bool

    init(reason: String, pick: Bool = false) {
        self.reason = reason
        self.pick = pick
    }
}

/// Extensions are a discovery filter only. Imaging verifies the source's actual
/// container before decoding. The archive separately checks the rendered type.
enum PhotoFormat: Int32 {
    // Keep these adapter IDs synchronized with src/formats.blood.
    case jpeg = 1, png, tiff, heic, avif, jp2, bmp, webp, jxl, raw

    var uti: String {
        switch self {
        case .jpeg: return "public.jpeg"
        case .png: return "public.png"
        case .tiff: return "public.tiff"
        case .heic: return "public.heic"
        case .avif: return "public.avif"
        case .jp2: return "public.jpeg-2000"
        case .bmp: return "com.microsoft.bmp"
        case .webp: return "org.webmproject.webp"
        case .jxl: return "public.jpeg-xl"
        case .raw: return "public.camera-raw-image"
        }
    }

    private static let available: (mask: UInt64, extensions: [String]) = {
        let readers = Set(CGImageSourceCopyTypeIdentifiers() as! [String])
        let writers = Set(CGImageDestinationCopyTypeIdentifiers() as! [String])
        var mask: UInt64 = 0
        var list = [String]()
        var bytes = [UInt8](repeating: 0, count: 4)
        for index in 0..<64 {
            guard let format = PhotoFormat(rawValue: iris_format_at(UInt64(index), &bytes, 4)) else { break }
            let suffix = String(decoding: bytes.prefix { $0 != 32 }, as: UTF8.self)
            let reader = format == .raw ? UTType(filenameExtension: suffix)?.identifier : format.uti
            if let reader, readers.contains(reader), writers.contains(format.outputUTI) {
                mask |= 1 << index
                list.append(suffix)
            }
        }
        return (mask, list.sorted())
    }()

    static var extensions: [String] { available.extensions }

    static func forURL(_ url: URL) -> PhotoFormat? {
        // Local file URLs retain the literal ASCII suffix. Borrow their UTF-8
        // storage instead of allocating a path extension and lowercasing it.
        var location = url.absoluteString
        return location.withUTF8 { bytes in
            guard let path = bytes.baseAddress else { return nil }
            return PhotoFormat(rawValue: iris_format_for_path(path, bytes.count, available.mask))
        }
    }

    func accepts(_ declared: String) -> Bool {
        switch self {
        case .raw: return UTType(declared)?.conforms(to: .rawImage) == true
        case .heic: return declared == uti || declared == "public.heif"
        default: return declared == uti
        }
    }

    func savePlan(_ recipe: inout iris_Recipe, _ gridWidth: Double, _ gridHeight: Double) -> Int32 {
        iris_format_save_plan(rawValue, &recipe, gridWidth, gridHeight)
    }

    var codec: iris_CodecPlan { iris_codec_plan(rawValue) }
    var isCompanion: Bool { codec.output != rawValue }
    var outputUTI: String { PhotoFormat(rawValue: codec.output)?.uti ?? "" }

    var label: String {
        switch self {
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .tiff: return "TIFF"
        case .heic: return "HEIC"
        case .avif: return "AVIF"
        case .jp2: return "JPEG 2000"
        case .bmp: return "BMP"
        case .webp: return "WebP"
        case .jxl: return "JPEG XL"
        case .raw: return "RAW"
        }
    }

    var outputLabel: String {
        if isCompanion { return "TIFF copy" }
        return self == .jpeg ? "JPEG 98" : label
    }
}
