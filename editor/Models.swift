import Foundation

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
