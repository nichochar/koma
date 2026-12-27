import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct ArchiveTests {
    static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".local", isDirectory: true)
            .appendingPathComponent("archive-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let original = try imageData(red: 230, green: 25, blue: 80)
        let firstRender = try imageData(red: 30, green: 230, blue: 80)
        let secondRender = try imageData(red: 30, green: 80, blue: 230)
        let firstEdit = Edit(crop: CGRect(x: 1, y: 1, width: 14, height: 12), angle: 0, tone: Tone())
        let secondEdit = Edit(crop: CGRect(x: 2, y: 2, width: 10, height: 10), angle: 1, tone: Tone())

        let shoot = try directory("Round Trip", in: root)
        let photo = try file("photo.JPEG", data: original, in: shoot)
        let originals = shoot.appendingPathComponent(".originals", isDirectory: true)
        let archivedPhoto = originals.appendingPathComponent(photo.lastPathComponent)
        let versions = originals.appendingPathComponent(".iris/photo.JPEG", isDirectory: true)

        let untouched = try Archive.open(photo)
        try check(untouched.source == photo && untouched.edit == nil, "Untouched source")
        try check(!Archive.mayHaveEdit(photo), "No edit hint on untouched image")
        try check(!FileManager.default.fileExists(atPath: originals.path), "Browsing writes nothing")

        let firstSave = try Archive.save(untouched, edit: firstEdit) { source, destination, edit in
            try check(try Data(contentsOf: source) == original, "First render receives original bytes")
            try check(!FileManager.default.fileExists(atPath: destination.path), "Renderer receives a fresh path")
            try check(edit == firstEdit, "Renderer receives requested edit")
            try firstRender.write(to: destination)
            return true
        }
        try check(try Data(contentsOf: archivedPhoto) == original, "First Save keeps exact original bytes")
        try check(try Data(contentsOf: photo) == firstRender, "First Save replaces visible bytes")
        try check(firstSave.source == archivedPhoto && firstSave.edit == firstEdit && firstSave.lossless, "First Save result")
        try check(Archive.mayHaveEdit(photo), "Saved image has edit hint")
        let reopenedFirst = try Archive.open(photo)
        try check(reopenedFirst.edit == firstEdit && reopenedFirst.lossless, "Reopen first saved edit")
        let firstRecipe = try onlyRecipe(in: versions)
        let firstRecipeBytes = try Data(contentsOf: firstRecipe)

        let secondSave = try Archive.save(reopenedFirst, edit: secondEdit) { source, destination, _ in
            try check(try Data(contentsOf: source) == original, "Repeated Save still renders the original")
            try secondRender.write(to: destination)
            return false
        }
        try check(secondSave.edit == secondEdit && !secondSave.lossless, "Second Save result")
        try check(try Data(contentsOf: archivedPhoto) == original, "Second Save preserves original")
        try check(try Data(contentsOf: firstRecipe) == firstRecipeBytes, "Second Save leaves prior recipe byte-exact")
        try check(try FileManager.default.contentsOfDirectory(atPath: versions.path).count == 2, "New recipe appends")
        let reopenedSecond = try Archive.open(photo)
        try check(reopenedSecond.edit == secondEdit && !reopenedSecond.lossless, "Reopen second saved edit")

        try expectFailure("Stale record") {
            _ = try Archive.restore(reopenedFirst)
        }
        try expectFailure("Same rendered bytes with a conflicting recipe") {
            _ = try Archive.save(reopenedSecond, edit: firstEdit) { _, destination, _ in
                try secondRender.write(to: destination)
                return true
            }
        }
        try check(try Data(contentsOf: photo) == secondRender, "Conflicting recipe leaves visible file byte-exact")

        let restored = try Archive.restore(reopenedSecond)
        try check(restored.edit == nil && restored.source == archivedPhoto, "Restore returns unedited record")
        try check(try Data(contentsOf: photo) == original, "Restore writes exact original bytes")
        try check(try Data(contentsOf: archivedPhoto) == original, "Restore retains the archive")
        try check(try FileManager.default.contentsOfDirectory(atPath: versions.path).count == 2, "Restore retains recipes")
        try check(try Archive.open(photo).edit == nil, "Reopen recognizes restored photo")

        let repeatSave = try Archive.save(restored, edit: firstEdit) { _, destination, _ in
            try firstRender.write(to: destination)
            return true
        }
        try check(repeatSave.edit == firstEdit, "An identical recipe is reusable")
        try check(try Data(contentsOf: firstRecipe) == firstRecipeBytes, "Reused recipe stays byte-exact")

        let collisionShoot = try directory("Collision", in: root)
        let collisionPhoto = try file("photo.jpg", data: original, in: collisionShoot)
        let collisionRecord = try Archive.open(collisionPhoto)
        let collisionOriginals = try directory(".originals", in: collisionShoot)
        let collision = try file("photo.jpg", data: secondRender, in: collisionOriginals)
        try expectFailure("Original path collision") {
            _ = try Archive.save(collisionRecord, edit: firstEdit) { _, destination, _ in
                try firstRender.write(to: destination)
                return true
            }
        }
        try check(try Data(contentsOf: collision) == secondRender, "Original collision stays byte-exact")
        try check(try Data(contentsOf: collisionPhoto) == original, "Original collision leaves visible data alone")

        let raceShoot = try directory("Concurrent Change", in: root)
        let racePhoto = try file("photo.jpg", data: original, in: raceShoot)
        let raceRecord = try Archive.open(racePhoto)
        try expectFailure("Change while rendering") {
            _ = try Archive.save(raceRecord, edit: firstEdit) { _, destination, _ in
                try firstRender.write(to: destination)
                try secondRender.write(to: racePhoto, options: .atomic)
                return true
            }
        }
        try check(try Data(contentsOf: racePhoto) == secondRender, "Concurrent replacement is preserved")
        try check(!FileManager.default.fileExists(atPath: raceShoot.appendingPathComponent(".originals/photo.jpg").path),
                  "Concurrent replacement isn't silently archived")

        let brokenShoot = try directory("Render Failures", in: root)
        let brokenPhoto = try file("photo.jpg", data: original, in: brokenShoot)
        let brokenRecord = try Archive.open(brokenPhoto)
        try expectFailure("Invalid output") {
            _ = try Archive.save(brokenRecord, edit: firstEdit) { _, destination, _ in
                try Data("not a JPEG".utf8).write(to: destination)
                return false
            }
        }
        try expectFailure("Renderer error") {
            _ = try Archive.save(brokenRecord, edit: firstEdit) { _, destination, _ in
                try firstRender.write(to: destination)
                throw FixtureError.failed("intentional renderer failure")
            }
        }
        try expectFailure("Output symlink") {
            _ = try Archive.save(brokenRecord, edit: firstEdit) { _, destination, _ in
                try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: photo)
                return true
            }
        }
        try check(try Data(contentsOf: brokenPhoto) == original, "Render failures leave visible file byte-exact")

        let symlinkShoot = try directory("Symlinks", in: root)
        let symlinkPhoto = try file("local.jpg", data: original, in: symlinkShoot)
        let alias = symlinkShoot.appendingPathComponent("alias.jpg")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: photo)
        try expectFailure("Photo symlink") { _ = try Archive.open(alias) }
        let shootAlias = root.appendingPathComponent("aliasDirectory", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: shootAlias, withDestinationURL: symlinkShoot)
        try expectFailure("Parent symlink") { _ = try Archive.open(shootAlias.appendingPathComponent("local.jpg")) }
        let symlinkRecord = try Archive.open(symlinkPhoto)
        try FileManager.default.createSymbolicLink(
            at: symlinkShoot.appendingPathComponent(".originals"),
            withDestinationURL: originals
        )
        try expectFailure("Archive directory symlink") {
            _ = try Archive.save(symlinkRecord, edit: firstEdit) { _, destination, _ in
                try firstRender.write(to: destination)
                return true
            }
        }
        try check(try Data(contentsOf: archivedPhoto) == original, "Symlinks leave archived original byte-exact")

        try testReviewNotes(in: root, original: original, firstRender: firstRender, secondRender: secondRender,
                            firstEdit: firstEdit, secondEdit: secondEdit)
        try testFormats(in: root, edit: firstEdit, otherEdit: secondEdit, wrongFormat: original)
        print("Archive tests passed")
    }

    private static func testFormats(in root: URL, edit: Edit, otherEdit: Edit, wrongFormat: Data) throws {
        let shoot = try directory("Mixed Formats", in: root)
        for (suffix, type) in [("PNG", UTType.png), ("tif", .tiff), ("bmp", .bmp)] {
            let original = try imageData(red: 240, green: 20, blue: 10, type: type)
            let edited = try imageData(red: 80, green: 20, blue: 120, type: type)
            let photo = try file("frame." + suffix, data: original, in: shoot)
            let untouched = try Archive.open(photo)
            try expectFailure("Prevent JPEG data under another extension") {
                _ = try Archive.save(untouched, edit: edit) { _, output, _ in
                    try wrongFormat.write(to: output)
                    return false
                }
            }
            try check(try Data(contentsOf: photo) == original, "Wrong output format cannot replace a photo")
            let saved = try Archive.save(untouched, edit: edit) { input, output, _ in
                try check(input.pathExtension == suffix && output.pathExtension == suffix, "Staging suffixes")
                try edited.write(to: output)
                return false
            }
            try check(try saved.outputURL == photo && Data(contentsOf: photo) == edited, "Same format in place")
            try check(try Archive.open(photo).edit == edit, "Reopen saved image")
            _ = try Archive.restore(saved)
            try check(try Data(contentsOf: photo) == original, "Exact format restore")
        }

        // A two-pixel-square, lossless WebP generated from the twelve bytes abcdefghijkl.
        let webp = Data(base64Encoded: "UklGRjgAAABXRUJQVlA4TCwAAAAvAUAAAB9AkG0b2nbTE2Tbhrad9ATZtqFtR/38x//bbLMNyAYoU4VZRP9jBw==")!
        let first = try imageData(red: 230, green: 60, blue: 0, type: .tiff)
        let second = try imageData(red: 30, green: 230, blue: 0, type: .tiff)
        let photo = try file("still.webp", data: webp, in: shoot)
        let companion = shoot.appendingPathComponent("still.webp.koma.tif")
        let clean = try Archive.open(photo)
        let initial = PreviewStamp(photo)
        try check(clean.outputURL == companion && clean.thumbnailURL == photo, "Predicted companion")
        let saved = try Archive.save(clean, edit: edit) { input, output, _ in
            try check(input.pathExtension == "webp" && output.pathExtension == "tif", "Companion staging")
            try first.write(to: output)
            return false
        }
        try check(try saved.source == photo && Data(contentsOf: photo) == webp, "Companion preserves its source")
        try check(try saved.thumbnailURL == companion && Data(contentsOf: companion) == first, "Saved TIFF")
        try check(PreviewStamp(photo) != initial && saved.sourceDigest == clean.sourceDigest, "Companion invalidates previews")
        try check(try Archive.open(photo).edit == edit, "Reopen companion via source")
        let note = ReviewNote(reason: "Remove the shadow.", pick: true)
        _ = try Archive.attachReview(note, to: saved)
        try check(try Archive.open(photo).review == note, "Companion review")
        let revised = try Archive.save(saved, edit: otherEdit) { input, output, _ in
            try check(try Data(contentsOf: input) == webp, "Re-edit renders from untouched source")
            try second.write(to: output)
            return false
        }
        try check(try Data(contentsOf: companion) == second && revised.edit == otherEdit, "Replace only the managed TIFF")
        try expectFailure("Stale companion") { _ = try Archive.restore(saved) }
        let restored = try Archive.restore(revised)
        try check(restored.edit == nil && restored.thumbnailURL == photo, "Restore clears companion recipe")
        try check(!FileManager.default.fileExists(atPath: companion.path), "Restore retires companion")
        let versions = shoot.appendingPathComponent(".originals/.iris/still.webp", isDirectory: true)
        let retired = try FileManager.default.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "tif" }
        try check(try retired.count == 1 && Data(contentsOf: retired[0]) == second, "Retired TIFF is recoverable")
        try check(try Data(contentsOf: photo) == webp, "Restore leaves source unchanged")

        let again = try Archive.save(restored, edit: edit) { _, output, _ in
            try first.write(to: output)
            return false
        }
        try wrongFormat.write(to: companion, options: .atomic)
        try expectFailure("Externally replaced companion") { _ = try Archive.restore(again) }
        try expectFailure("Unrelated existing companion") { _ = try Archive.open(photo) }
        try check(try Data(contentsOf: companion) == wrongFormat, "Unrelated companion is untouched")
        try FileManager.default.removeItem(at: companion)
        try expectFailure("Companion collision during render") {
            _ = try Archive.save(restored, edit: edit) { _, output, _ in
                try first.write(to: output)
                try FileManager.default.createSymbolicLink(at: companion, withDestinationURL: photo)
                return false
            }
        }
        try check(try Data(contentsOf: photo) == webp, "Companion symlink leaves the source unchanged")
    }

    private static func testReviewNotes(
        in root: URL, original: Data, firstRender: Data, secondRender: Data, firstEdit: Edit, secondEdit: Edit
    ) throws {
        let shoot = try directory("Review Notes", in: root)
        let photo = try file("photo.jpg", data: original, in: shoot)
        let untouched = try Archive.open(photo)
        let note = ReviewNote(reason: "The tighter frame keeps the rider clear of the bright edge.")
        let pick = ReviewNote(reason: "The wider crop leaves space in front of the rider.", pick: true)
        try check(untouched.review == nil, "Originals have no review note")
        try expectFailure("Attach a review to an unedited original") {
            _ = try Archive.attachReview(note, to: untouched)
        }

        let legacy = try Archive.save(untouched, edit: firstEdit) { _, destination, _ in
            try firstRender.write(to: destination)
            return true
        }
        try check(legacy.review == nil, "Existing recipes open without a review note")
        let versions = shoot.appendingPathComponent(".originals/.iris/photo.jpg", isDirectory: true)
        let recipe = try onlyRecipe(in: versions)
        let sidecar = recipe.deletingPathExtension().appendingPathExtension("review.json")
        let recipeBytes = try Data(contentsOf: recipe)
        let outsideReview = try file("outside.json", data: JSONEncoder().encode(pick), in: root)
        try FileManager.default.createSymbolicLink(at: sidecar, withDestinationURL: outsideReview)
        try check(try Archive.open(photo).review == nil, "A review symlink is ignored when opening edited crops")
        try expectFailure("Attach through a review symlink") { _ = try Archive.attachReview(note, to: legacy) }
        try check(try JSONDecoder().decode(ReviewNote.self, from: Data(contentsOf: outsideReview)) == pick,
                  "A review symlink leaves its target byte-exact")
        try FileManager.default.removeItem(at: sidecar)

        let oversized = ReviewNote(reason: String(repeating: "x", count: 64 * 1024))
        try expectFailure("Attach a review exceeding the encoded size limit") {
            _ = try Archive.attachReview(oversized, to: legacy)
        }
        try check(!FileManager.default.fileExists(atPath: sidecar.path), "Oversized reviews are never published")
        try JSONEncoder().encode(oversized).write(to: sidecar)
        try check(try Archive.open(photo).review == nil, "Oversized review sidecars are ignored")
        try Data("unreadable JSON".utf8).write(to: sidecar)
        let reopenedMalformed = try Archive.open(photo)
        try check(reopenedMalformed.review == nil && reopenedMalformed.edit == firstEdit,
                  "Malformed review sidecars do not hide the edit")
        try FileManager.default.removeItem(at: sidecar)

        let originalStamp = PreviewStamp(legacy.source)
        let visibleStamp = PreviewStamp(photo)
        let annotated = try Archive.attachReview(note, to: legacy)
        try check(annotated.review == note && annotated.review?.pick == false, "Attaching returns the saved note")
        try check(try Archive.open(photo).review == note, "Attached notes reopen with the saved edit")
        try check(try Archive.attachReview(note, to: legacy).review == note, "Identical attachment is safe to retry")
        try expectFailure("Attach a conflicting note to an annotated edit") {
            _ = try Archive.attachReview(pick, to: legacy)
        }
        try expectFailure("Save a conflicting note for the same rendered edit") {
            _ = try Archive.save(annotated, edit: firstEdit, review: pick) { _, destination, _ in
                try firstRender.write(to: destination)
                return true
            }
        }
        try check(try Archive.open(photo).review == note, "Conflicting review leaves the first note in place")
        try check(PreviewStamp(legacy.source) == originalStamp && PreviewStamp(photo) == visibleStamp,
                  "Attaching reviews never modifies either JPEG")
        try check(try Data(contentsOf: recipe) == recipeBytes, "Attaching reviews preserves the legacy recipe")

        try expectFailure("Save a new edit with an oversized review") {
            _ = try Archive.save(annotated, edit: secondEdit, review: oversized) { _, destination, _ in
                try secondRender.write(to: destination)
                return false
            }
        }
        try check(try Data(contentsOf: photo) == firstRender, "An oversized note leaves the visible edit in place")

        let otherEdit = try Archive.save(annotated, edit: secondEdit) { _, destination, _ in
            try secondRender.write(to: destination)
            return false
        }
        try check(otherEdit.review == nil, "A new edit without a note does not inherit the prior note")
        try expectFailure("Attach a review using a stale record") { _ = try Archive.attachReview(pick, to: annotated) }
        let restored = try Archive.restore(otherEdit)
        try check(restored.review == nil && Archive.open(photo).review == nil, "Restoring hides notes for saved edits")

        let savedPick = try Archive.save(restored, edit: secondEdit, review: pick) { _, destination, _ in
            try secondRender.write(to: destination)
            return false
        }
        try check(savedPick.review == pick && Archive.open(photo).review == pick, "Saving a favorite persists its note")
        let firstAgain = try Archive.save(savedPick, edit: firstEdit) { _, destination, _ in
            try firstRender.write(to: destination)
            return true
        }
        try check(firstAgain.review == note, "Returning to an exact saved version returns its own note")
    }

    private static func directory(_ name: String, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private static func file(_ name: String, data: Data, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private static func onlyRecipe(in directory: URL) throws -> URL {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        guard let url = files.first, files.count == 1, url.pathExtension == "json" else {
            throw FixtureError.failed("expected one archived recipe")
        }
        return url
    }

    private static func imageData(red: UInt8, green: UInt8, blue: UInt8, type: UTType = .jpeg) throws -> Data {
        let width = 16
        let height = 16
        let rgba = (0..<(width * height)).flatMap { _ in [red, green, blue, UInt8(255)] }
        let data = NSMutableData()
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: 4 * width, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw FixtureError.failed("create image fixture")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw FixtureError.failed("write image fixture")
        }
        return data as Data
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
        guard try condition() else { throw FixtureError.failed(description) }
    }

    private static func expectFailure(_ description: String, when operation: () throws -> Void) throws {
        do {
            try operation()
        } catch {
            return
        }
        throw FixtureError.failed("expected refusal for \(description)")
    }
}

private enum FixtureError: Error {
    case failed(String)
}
