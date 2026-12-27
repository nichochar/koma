import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Fast invalidation for decoded previews. Saves always use the full, locked
// fingerprint checks below, including fresh SHA-256 digests.
struct PreviewStamp: Equatable {
    private let identity: FileIdentity
    private let seconds: Int
    private let nanos: Int

    init?(_ url: URL) {
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var value = stat()
        guard fstat(fd, &value) == 0, value.st_mode & S_IFMT == S_IFREG else { return nil }
        identity = FileIdentity(value)
        seconds = value.st_ctimespec.tv_sec
        nanos = value.st_ctimespec.tv_nsec
    }
}

struct PhotoRecord {
    let url: URL
    let source: URL
    let edit: Edit?
    let review: ReviewNote?
    let lossless: Bool
    var sourceDigest: String { (original ?? visible).digest }

    fileprivate let visible: Fingerprint
    fileprivate let original: Fingerprint?
}

enum ArchiveError: LocalizedError {
    case unsafe(URL)
    case changed(URL)
    case collision(URL)
    case unrecognized(URL)
    case invalidJPEG(URL)
    case noSavedEdit(URL)
    case reviewTooLarge(URL)
    case recovery(URL)
    case system(String, URL, Int32)

    var errorDescription: String? {
        switch self {
        case .unsafe(let url):
            return "Koma requires a regular JPEG and real directories. Check \(url.path)."
        case .changed(let url):
            return "\(url.lastPathComponent) changed on disk. Reopen the photo before editing."
        case .collision(let url):
            return "Koma found conflicting archive data at \(url.path)."
        case .unrecognized(let url):
            return "Koma can't match \(url.lastPathComponent) to its archived original or a saved edit."
        case .invalidJPEG(let url):
            return "The renderer didn't produce a readable JPEG for \(url.lastPathComponent)."
        case .noSavedEdit(let url):
            return "\(url.lastPathComponent) has no saved edit to annotate."
        case .reviewTooLarge(let url):
            return "The review note for \(url.lastPathComponent) is too large to archive."
        case .recovery(let url):
            return "Koma couldn't confirm the replacement. Check the visible photo and the recovery file at \(url.path)."
        case .system(let operation, let url, let code):
            return "\(operation) failed for \(url.path). \(String(cString: strerror(code)))."
        }
    }
}

enum Archive {
    private static let metadataLimit = 64 * 1024

    static func open(_ url: URL) throws -> PhotoRecord {
        try inspect(Location(url), locked: LOCK_SH)
    }

    // Only promote a speculative document directly if it is still an
    // untouched camera file. Edited photos also need a fresh recipe check.
    static func canPromote(_ record: PhotoRecord, since stamp: PreviewStamp) -> Bool {
        guard record.original == nil, PreviewStamp(record.url) == stamp else { return false }
        do {
            let location = try Location(record.url)
            try location.shoot.lock(LOCK_SH | LOCK_NB)
            guard let originals = try location.shoot.directory(".originals") else { return true }
            guard try originals.status(location.name) == nil else { return false }
            return try originals.directory(".iris")?.status(location.name) == nil
        } catch { return false }
    }

    /// A read-only hint for deciding which thumbnails need an exact edit check.
    static func mayHaveEdit(_ url: URL) -> Bool {
        guard let location = try? Location(url),
              let originals = try? location.shoot.directory(".originals"),
              let recipes = try? originals.directory(".iris") else { return false }
        return (try? recipes.directory(location.name)) != nil
    }

    static func save(
        _ record: PhotoRecord,
        edit: Edit,
        review: ReviewNote? = nil,
        render: (URL, URL, Edit) throws -> Bool
    ) throws -> PhotoRecord {
        let location = try Location(record.url)
        try location.shoot.lock(LOCK_EX)
        try verify(record, at: location)

        let originals = try location.shoot.ensureDirectory(".originals")
        let recipes = try originals.ensureDirectory(".iris")
        let stage = try Stage(parent: recipes)
        let baseline = record.original ?? record.visible
        let baselineParent = record.original == nil ? location.shoot : originals

        try stage.copy(from: baselineParent, name: location.name, expected: baseline, to: Stage.source)
        try location.shoot.verifyPath()
        try stage.folder.verifyPath()

        let lossless = try render(
            stage.folder.url.appendingPathComponent(Stage.source),
            stage.folder.url.appendingPathComponent(Stage.output),
            edit
        )
        try stage.folder.verifyPath()
        try verify(record, at: location)

        let rendered = try stage.validateRender(for: record.url, mode: record.visible.mode)
        if record.original == nil {
            let stagedOriginal = try stage.folder.read(Stage.source)
            guard stagedOriginal.digest == baseline.digest else {
                throw ArchiveError.changed(record.url)
            }
            try stage.folder.publish(Stage.source, in: originals, as: location.name)
        }
        let archived = try originals.read(location.name)
        guard archived.digest == baseline.digest,
              record.original.map({ $0 == archived }) ?? true else {
            throw ArchiveError.changed(originals.url.appendingPathComponent(location.name))
        }
        if rendered.digest == baseline.digest {
            if record.visible.digest != baseline.digest {
                try stage.replaceVisible(at: location, expected: record.visible, replacement: rendered)
            }
            return try inspect(location)
        }

        let versions = try recipes.ensureDirectory(location.name)
        let recipe = Recipe(original: baseline.digest, edit: edit, lossless: lossless)
        let recipeName = rendered.digest + ".json"
        if try versions.status(recipeName) == nil {
            try stage.folder.write(Stage.recipe, data: JSONEncoder().encode(recipe), mode: 0o600)
            try stage.folder.publish(Stage.recipe, in: versions, as: recipeName)
        } else if try readMetadata(Recipe.self, named: recipeName, in: versions) != recipe {
            throw ArchiveError.collision(versions.url.appendingPathComponent(recipeName))
        }
        if let review {
            try publishReview(review, digest: rendered.digest, in: versions, stage: stage, photo: location.url)
        }

        try versions.verifyPath()
        if rendered.digest != record.visible.digest {
            try stage.replaceVisible(at: location, expected: record.visible, replacement: rendered)
        }
        return try inspect(location)
    }

    static func attachReview(_ review: ReviewNote, to record: PhotoRecord) throws -> PhotoRecord {
        let location = try Location(record.url)
        try location.shoot.lock(LOCK_EX)
        try verify(record, at: location)
        guard record.edit != nil else { throw ArchiveError.noSavedEdit(location.url) }
        guard let originals = try location.shoot.directory(".originals"),
              let recipes = try originals.directory(".iris"),
              let versions = try recipes.directory(location.name) else {
            throw ArchiveError.changed(location.url)
        }

        let stage = try Stage(parent: recipes)
        try publishReview(review, digest: record.visible.digest, in: versions, stage: stage, photo: location.url)
        return try verify(record, at: location)
    }

    static func restore(_ record: PhotoRecord) throws -> PhotoRecord {
        let location = try Location(record.url)
        try location.shoot.lock(LOCK_EX)
        try verify(record, at: location)
        guard let expected = record.original, record.visible.digest != expected.digest else {
            return try inspect(location)
        }
        guard let originals = try location.shoot.directory(".originals"),
              let recipes = try originals.directory(".iris") else {
            throw ArchiveError.changed(location.url)
        }

        let stage = try Stage(parent: recipes)
        try stage.copy(from: originals, name: location.name, expected: expected, to: Stage.output)
        let restored = try stage.folder.read(Stage.output)
        try verify(record, at: location)
        try stage.replaceVisible(at: location, expected: record.visible, replacement: restored)
        return try inspect(location)
    }

    private static func inspect(_ location: Location, locked: Int32? = nil) throws -> PhotoRecord {
        if let locked { try location.shoot.lock(locked) }
        let visible = try location.shoot.read(location.name)
        let originals = try location.shoot.directory(".originals")
        let versions = try originals?.directory(".iris")?.directory(location.name)
        guard let originals, try originals.status(location.name) != nil else {
            guard versions == nil else { throw ArchiveError.unrecognized(location.url) }
            return PhotoRecord(url: location.url, source: location.url, edit: nil, review: nil, lossless: true,
                               visible: visible, original: nil)
        }

        let original = try originals.read(location.name)
        let source = originals.url.appendingPathComponent(location.name)
        if visible.digest == original.digest {
            return PhotoRecord(url: location.url, source: source, edit: nil, review: nil, lossless: true,
                               visible: visible, original: original)
        }

        let recipeName = visible.digest + ".json"
        guard let versions, try versions.status(recipeName) != nil else {
            throw ArchiveError.unrecognized(location.url)
        }
        let recipe = try readMetadata(Recipe.self, named: recipeName, in: versions)
        guard recipe.original == original.digest else {
            throw ArchiveError.collision(source)
        }
        // Reviews are optional. The recipe is enough to reopen the edit.
        let review = try? readMetadata(ReviewNote.self, named: reviewName(for: visible.digest), in: versions)
        return PhotoRecord(url: location.url, source: source, edit: recipe.edit, review: review,
                           lossless: recipe.lossless, visible: visible, original: original)
    }

    private static func reviewName(for digest: String) -> String {
        digest + ".review.json"
    }

    private static func publishReview(
        _ review: ReviewNote,
        digest: String,
        in versions: Directory,
        stage: Stage,
        photo: URL
    ) throws {
        let name = reviewName(for: digest)
        if try versions.status(name) != nil {
            guard try readMetadata(ReviewNote.self, named: name, in: versions) == review else {
                throw ArchiveError.collision(versions.url.appendingPathComponent(name))
            }
            return
        }

        guard review.reason.utf8.count <= metadataLimit else { throw ArchiveError.reviewTooLarge(photo) }
        let data = try JSONEncoder().encode(review)
        guard data.count <= metadataLimit else { throw ArchiveError.reviewTooLarge(photo) }
        try stage.folder.write(Stage.review, data: data, mode: 0o600)
        try stage.folder.publish(Stage.review, in: versions, as: name)
    }

    private static func readMetadata<Value: Decodable>(
        _ type: Value.Type,
        named name: String,
        in directory: Directory
    ) throws -> Value {
        var data = Data()
        _ = try directory.read(name) { chunk in
            guard data.count + chunk.count <= metadataLimit else {
                throw ArchiveError.collision(directory.url.appendingPathComponent(name))
            }
            data.append(chunk)
        }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw ArchiveError.collision(directory.url.appendingPathComponent(name))
        }
    }

    @discardableResult
    private static func verify(_ record: PhotoRecord, at location: Location) throws -> PhotoRecord {
        let actual = try inspect(location)
        guard actual.visible == record.visible, actual.original == record.original,
              actual.edit == record.edit, actual.lossless == record.lossless else {
            throw ArchiveError.changed(location.url)
        }
        return actual
    }
}

private struct Recipe: Codable, Equatable {
    let original: String
    let edit: Edit
    let lossless: Bool
}

private struct FileIdentity: Equatable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let mode: mode_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int

    init(_ status: stat) {
        device = status.st_dev
        inode = status.st_ino
        size = status.st_size
        mode = status.st_mode
        modifiedSeconds = status.st_mtimespec.tv_sec
        modifiedNanoseconds = status.st_mtimespec.tv_nsec
    }
}

fileprivate struct Fingerprint: Equatable {
    let identity: FileIdentity
    let digest: String

    var mode: mode_t { identity.mode & 0o777 }
}

private struct Location {
    let url: URL
    let shoot: Directory
    let name: String

    init(_ url: URL) throws {
        guard url.isFileURL, url.path.hasPrefix("/"),
              ["jpeg", "jpg"].contains(url.pathExtension.lowercased()),
              !url.pathComponents.contains(where: { [".originals", "..", "."].contains($0.lowercased()) }),
              !url.path.contains("\0") else {
            throw ArchiveError.unsafe(url)
        }
        shoot = try Directory(url.deletingLastPathComponent())
        name = url.lastPathComponent
        self.url = url
    }
}

private final class Directory {
    let url: URL
    let fd: Int32

    init(_ url: URL) throws {
        let fd = Darwin.open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw ArchiveError.system("Open directory", url, errno) }
        self.url = url
        self.fd = fd
    }

    private init(url: URL, fd: Int32) {
        self.url = url
        self.fd = fd
    }

    deinit { _ = close(fd) }

    func lock(_ operation: Int32) throws {
        while flock(fd, operation) != 0 {
            if errno != EINTR { throw ArchiveError.system("Lock folder", url, errno) }
        }
    }

    func verifyPath() throws {
        let current = try Directory(url)
        let expectedStatus = try descriptorStatus(fd, url: url)
        let actualStatus = try descriptorStatus(current.fd, url: url)
        guard expectedStatus.st_dev == actualStatus.st_dev,
              expectedStatus.st_ino == actualStatus.st_ino else {
            throw ArchiveError.changed(url)
        }
    }

    func directory(_ name: String) throws -> Directory? {
        let child = url.appendingPathComponent(name, isDirectory: true)
        let childFD = openat(fd, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        if childFD < 0 {
            let code = errno
            if code == ENOENT { return nil }
            throw ArchiveError.system("Open directory", child, code)
        }
        let directory = Directory(url: child, fd: childFD)
        try requireExactName(childFD, url: child)
        let parentDevice = try descriptorStatus(fd, url: url).st_dev
        guard try descriptorStatus(childFD, url: child).st_dev == parentDevice else {
            throw ArchiveError.unsafe(child)
        }
        return directory
    }

    func ensureDirectory(_ name: String) throws -> Directory {
        let result = mkdirat(fd, name, 0o700)
        if result != 0, errno != EEXIST {
            throw ArchiveError.system("Create directory", url.appendingPathComponent(name), errno)
        }
        guard let child = try directory(name) else {
            throw ArchiveError.changed(url.appendingPathComponent(name))
        }
        if result == 0 { try syncDirectory() }
        return child
    }

    func status(_ name: String) throws -> stat? {
        var value = stat()
        if fstatat(fd, name, &value, AT_SYMLINK_NOFOLLOW) == 0 { return value }
        let code = errno
        if code == ENOENT { return nil }
        throw ArchiveError.system("Inspect file", url.appendingPathComponent(name), code)
    }

    func file(_ name: String, flags: Int32, mode: mode_t = 0) throws -> FileHandle {
        let path = url.appendingPathComponent(name)
        let fileFD = openat(fd, name, flags | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, mode)
        guard fileFD >= 0 else { throw ArchiveError.system("Open file", path, errno) }
        let handle = FileHandle(fileDescriptor: fileFD, closeOnDealloc: true)
        let file = try descriptorStatus(fileFD, url: path)
        let parent = try descriptorStatus(fd, url: url)
        guard file.st_mode & S_IFMT == S_IFREG, file.st_dev == parent.st_dev else {
            throw ArchiveError.unsafe(path)
        }
        try requireExactName(fileFD, url: path)
        return handle
    }

    func read(_ name: String, consume: (Data) throws -> Void = { _ in }) throws -> Fingerprint {
        let path = url.appendingPathComponent(name)
        let reader = try file(name, flags: O_RDONLY)
        let before = try descriptorStatus(reader.fileDescriptor, url: path)
        var digest = SHA256()
        var size: off_t = 0
        while let chunk = try reader.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            digest.update(data: chunk)
            size += off_t(chunk.count)
            try consume(chunk)
        }
        guard let after = try status(name),
              FileIdentity(before) == FileIdentity(after), size == before.st_size,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else {
            throw ArchiveError.changed(path)
        }
        return Fingerprint(identity: FileIdentity(after), digest: digest.finalize().map {
            String(format: "%02x", $0)
        }.joined())
    }

    func write(_ name: String, data: Data, mode: mode_t) throws {
        let writer = try file(name, flags: O_WRONLY | O_CREAT | O_EXCL, mode: mode)
        try writer.write(contentsOf: data)
        try writer.synchronize()
    }

    func publish(_ name: String, in target: Directory, as targetName: String) throws {
        try verifyPath()
        try target.verifyPath()
        let path = target.url.appendingPathComponent(targetName)
        guard linkat(fd, name, target.fd, targetName, 0) == 0 else {
            let code = errno
            if code == EEXIST { throw ArchiveError.collision(path) }
            throw ArchiveError.system("Publish file", path, code)
        }
        try target.syncDirectory()
    }

    func syncDirectory() throws {
        guard fsync(fd) == 0 else { throw ArchiveError.system("Sync directory", url, errno) }
    }
}

private final class Stage {
    static let source = "._source.jpg"
    static let output = "._output.jpg"
    static let recipe = "._recipe.json"
    static let review = "._review.json"

    let parent: Directory
    let folder: Directory
    let name: String
    private var preserve = false

    init(parent: Directory) throws {
        let name = ".stage-" + UUID().uuidString
        guard mkdirat(parent.fd, name, 0o700) == 0 else {
            throw ArchiveError.system("Create staging directory", parent.url.appendingPathComponent(name), errno)
        }
        guard let folder = try parent.directory(name) else {
            throw ArchiveError.changed(parent.url.appendingPathComponent(name))
        }
        self.parent = parent
        self.folder = folder
        self.name = name
    }

    deinit {
        if !preserve {
            for entry in [Self.source, Self.output, Self.recipe, Self.review] {
                _ = unlinkat(folder.fd, entry, 0)
            }
            _ = unlinkat(parent.fd, name, AT_REMOVEDIR)
        }
    }

    func copy(from parent: Directory, name: String, expected: Fingerprint, to target: String) throws {
        let writer = try folder.file(target, flags: O_WRONLY | O_CREAT | O_EXCL, mode: 0o600)
        let actual = try parent.read(name) { try writer.write(contentsOf: $0) }
        guard actual == expected else {
            throw ArchiveError.changed(parent.url.appendingPathComponent(name))
        }
        try setMode(expected.mode, for: writer, url: folder.url.appendingPathComponent(target))
        try writer.synchronize()
    }

    func validateRender(for visible: URL, mode: mode_t) throws -> Fingerprint {
        let path = folder.url.appendingPathComponent(Self.output)
        let output = try folder.file(Self.output, flags: O_RDONLY)
        let status = try descriptorStatus(output.fileDescriptor, url: path)
        guard status.st_nlink == 1 else { throw ArchiveError.unsafe(path) }
        let data = try output.readToEnd() ?? Data()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              type as String == UTType.jpeg.identifier,
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil else {
            throw ArchiveError.invalidJPEG(visible)
        }
        try setMode(mode, for: output, url: path)
        try output.synchronize()
        let rendered = try folder.read(Self.output)
        guard rendered.digest == SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() else {
            throw ArchiveError.changed(path)
        }
        return rendered
    }

    func replaceVisible(at location: Location, expected: Fingerprint, replacement: Fingerprint) throws {
        try location.shoot.verifyPath()
        try folder.verifyPath()
        try folder.syncDirectory()
        try parent.syncDirectory()
        guard try location.shoot.read(location.name) == expected else {
            throw ArchiveError.changed(location.url)
        }
        guard try folder.read(Self.output) == replacement else {
            throw ArchiveError.changed(folder.url.appendingPathComponent(Self.output))
        }
        try swap(with: location)

        // A cooperating editor holds the shoot lock. The swap also keeps an old
        // inode available if a different process races between the check and swap.
        let displacedPath = folder.url.appendingPathComponent(Self.output)
        preserve = true
        do {
            let displaced = try? folder.read(Self.output)
            guard try location.shoot.read(location.name) == replacement else {
                throw ArchiveError.recovery(displacedPath)
            }
            if displaced != expected {
                try swap(with: location)
                try location.shoot.syncDirectory()
                try folder.syncDirectory()
                preserve = false
                throw ArchiveError.changed(location.url)
            }
            try location.shoot.syncDirectory()
            try folder.syncDirectory()
            preserve = false
        } catch ArchiveError.changed {
            if !preserve { throw ArchiveError.changed(location.url) }
            throw ArchiveError.recovery(displacedPath)
        } catch {
            throw ArchiveError.recovery(displacedPath)
        }
    }

    private func swap(with location: Location) throws {
        guard renameatx_np(folder.fd, Self.output, location.shoot.fd, location.name, UInt32(RENAME_SWAP)) == 0 else {
            throw ArchiveError.system("Replace JPEG atomically", location.url, errno)
        }
    }
}

private func descriptorStatus(_ fd: Int32, url: URL) throws -> stat {
    var status = stat()
    guard fstat(fd, &status) == 0 else { throw ArchiveError.system("Inspect file", url, errno) }
    return status
}

private func requireExactName(_ fd: Int32, url: URL) throws {
    var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    guard fcntl(fd, F_GETPATH, &path) == 0 else {
        throw ArchiveError.system("Check file name", url, errno)
    }
    let actualName = String(cString: path).split(separator: "/").last
    guard actualName == url.lastPathComponent[...] else {
        throw ArchiveError.collision(url)
    }
}

private func setMode(_ mode: mode_t, for handle: FileHandle, url: URL) throws {
    guard fchmod(handle.fileDescriptor, mode) == 0 else {
        throw ArchiveError.system("Set file permissions", url, errno)
    }
}
