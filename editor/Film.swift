import Foundation

struct FilmSetting {
    let name: String
    let value: String
    /// The published value, only when this photo strays from its recipe.
    let recipe: String?
}

/// The in-camera look a Fujifilm body recorded with the photo. Blood decodes
/// the MakerNote and picks the recipe. This adapter words the result.
struct FilmLook {
    let simulation: String
    let recipe: String?
    let settings: [FilmSetting]
    var changes: [FilmSetting] { settings.filter { $0.recipe != nil } }

    /// Groups photos in Grid. A near match keeps its own group.
    var title: String {
        guard let recipe else { return simulation }
        return changes.isEmpty ? recipe : "≈ " + recipe
    }

    /// Reads only the header pages of a JPEG or RAF. Other formats, other
    /// cameras and files without the MakerNote return nil.
    init?(_ url: URL) {
        guard let format = PhotoFormat.forURL(url), format == .jpeg || format == .raw,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let film = data.withUnsafeBytes { raw in
            iris_film(raw.bindMemory(to: UInt8.self).baseAddress, raw.count)
        }
        self.init(film)
    }

    init?(_ value: iris_Film) {
        guard value.simulation != 0 else { return nil }
        var film = value
        let match = iris_film_match(&film)
        let published = iris_recipe_film(match.recipe)
        simulation = Self.name(film.simulation, recipe: false)
        recipe = match.recipe < 0 ? nil : Self.name(match.recipe, recipe: true)
        // Keep this order in step with film_changes in src/film.blood.
        let rows: [(String, (iris_Film) -> String)] = [
            ("Dynamic range", Self.range),
            ("Grain", Self.grain),
            ("Color Chrome", { Self.strength($0.chrome) }),
            ("Chrome FX Blue", { Self.strength($0.chrome_blue) }),
            ("White balance", Self.balance),
            ("WB shift", { "R \(Self.signed($0.red)), B \(Self.signed($0.blue))" }),
            ("Highlight", { Self.tenths($0.highlight) }),
            ("Shadow", { Self.tenths($0.shadow) }),
            ("Color", { Self.signed($0.color) }),
            ("Sharpness", { Self.signed($0.sharpness) }),
            ("High ISO NR", { Self.signed($0.noise) }),
            ("Clarity", { Self.signed($0.clarity) }),
        ]
        settings = rows.enumerated().map { i, row in
            FilmSetting(name: row.0, value: row.1(film),
                        recipe: match.changes & (1 << Int32(i)) == 0 ? nil : row.1(published))
        }
    }

    private static func name(_ id: Int32, recipe: Bool) -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        let count = iris_film_name(id, recipe, &bytes, bytes.count)
        return String(decoding: bytes.prefix(Int(count)), as: UTF8.self)
    }

    // Matches UNSET in src/film.blood.
    private static let unset: Int32 = -999
    private static let missing = "—"

    private static func signed(_ n: Int32) -> String {
        n == unset ? missing : n == 0 ? "0" : String(format: "%+d", n)
    }

    private static func tenths(_ n: Int32) -> String {
        n == unset ? missing : n == 0 ? "0" : String(format: "%+g", Double(n) / 10)
    }

    private static func strength(_ n: Int32) -> String {
        switch n {
        case 0: return "Off"
        case 1: return "Weak"
        case 2: return "Strong"
        default: return missing
        }
    }

    private static func grain(_ film: iris_Film) -> String {
        let size = film.grain_size == 1 ? ", Small" : film.grain_size == 2 ? ", Large" : ""
        return strength(film.grain) + (film.grain > 0 ? size : "")
    }

    private static func range(_ film: iris_Film) -> String {
        switch film.range {
        case unset: return missing
        case 0: return "Auto"
        case -1: return "Priority Weak"
        case -2: return "Priority Strong"
        case -3: return "Priority Auto"
        default: return "DR\(film.range)"
        }
    }

    private static func balance(_ film: iris_Film) -> String {
        switch film.balance {
        case 0: return "Auto"
        case 1: return "Auto White Priority"
        case 2: return "Auto Ambience Priority"
        case 0x100: return "Daylight"
        case 0x200: return "Shade"
        case 0x300...0x302: return "Fluorescent \(film.balance - 0x2ff)"
        case 0x400: return "Incandescent"
        case 0x600: return "Underwater"
        case 0xf00...0xf04: return "Custom \(film.balance - 0xeff)"
        case 0xff0: return film.kelvin == unset ? "Kelvin" : "\(film.kelvin)K"
        default: return missing
        }
    }
}
