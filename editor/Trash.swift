import AppKit
import Darwin

// Resolve only a unique, same-stem camera pair. Ignore the decoder availability
// mask: even a Mac that cannot render this camera's RAW must account for it.
struct PhotoTrash {
    struct Entry: Equatable {
        let url: URL
        let stamp: PreviewStamp
        let relative: String
        init(_ file: URL, root: URL) throws {
            guard let snapshot = PreviewStamp(file), file.path.hasPrefix(root.path + "/") else {
                throw ArchiveError.unsafe(file)
            }
            url = file
            stamp = snapshot
            relative = String(file.path.dropFirst(root.path.count + 1))
        }
    }

    let root: URL
    let record: PhotoRecord
    let entries: [Entry]
    private static func codec(_ url: URL) -> PhotoFormat? {
        var path = url.path
        return path.withUTF8 { raw in
            PhotoFormat(rawValue: iris_format_for_path(raw.baseAddress!, raw.count, UInt64.max))
        }
    }

    init(_ photo: PhotoRecord) throws {
        record = photo
        let file = photo.url
        let dir = file.deletingLastPathComponent()
        let format = Self.codec(file)
        let parent = format == .raw && dir.lastPathComponent.lowercased() == "raw"
            ? dir.deletingLastPathComponent() : dir
        root = parent
        guard !file.pathComponents.contains(where: { $0.lowercased() == "dcim" }) else {
            throw CommandError("Import the shoot to your Mac before moving photos to Trash.")
        }
        var group = [file]
        if format == .jpeg || format == .raw {
            let fm = FileManager.default
            let list = try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            var candidates = list
            for folder in list where folder.lastPathComponent.lowercased() == "raw" {
                let attrs = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard attrs.isSymbolicLink != true else { throw ArchiveError.unsafe(folder) }
                if attrs.isDirectory == true {
                    candidates += try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                }
            }
            let stem = file.deletingPathExtension().lastPathComponent
            let siblings = candidates.filter {
                $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(stem) == .orderedSame
            }
            let raws = siblings.filter { Self.codec($0) == .raw }
            let jpgs = siblings.filter { Self.codec($0) == .jpeg }
            guard raws.count <= 1, jpgs.count <= 1, (raws + jpgs).contains(file) else {
                throw CommandError("More than one possible camera pair. Check the filenames in Finder.")
            }
            group = [file] + (raws + jpgs).filter { $0 != file }
        }
        // Never orphan a rendered TIFF without telling the person what moves.
        for url in group where Self.codec(url)?.isCompanion == true {
            let rendered = url.appendingPathExtension("koma.tif")
            if FileManager.default.fileExists(atPath: rendered.path) {
                guard Archive.mayHaveEdit(url), try Archive.open(url).edit != nil else {
                    throw ArchiveError.collision(rendered)
                }
                group.append(rendered)
            }
        }
        entries = try group.map { try Entry($0, root: parent) }
    }

    // Stage the complete set on the same volume. There is only one Trash
    // operation, with no permanent-delete fallback. A failure rolls back
    // each rename without ever overwriting a newer file at the old path.
    func move(using trash: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) throws {
        guard try PhotoTrash(record).entries == entries else { throw ArchiveError.changed(record.url) }
        try Archive.withVerifiedPhoto(record) {
            let fm = FileManager.default
            let stem = String(record.url.deletingPathExtension().lastPathComponent.prefix(48))
            let folder = root.appendingPathComponent("Koma – " + stem + " – " + UUID().uuidString.prefix(8))
            try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            var moved = [(URL, URL)]()
            var dirs = [folder]
            func renameExclusive(_ a: URL, _ b: URL) throws {
                guard renamex_np(a.path, b.path, UInt32(RENAME_EXCL)) == 0 else {
                    throw ArchiveError.system("Move to Trash", a, errno)
                }
            }
            do {
                for item in entries {
                    let to = folder.appendingPathComponent(item.relative)
                    let dir = to.deletingLastPathComponent()
                    if dir.path != folder.path && !dirs.contains(dir) {
                        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
                        dirs.append(dir)
                    }
                    guard PreviewStamp(item.url) == item.stamp else { throw ArchiveError.changed(item.url) }
                    try renameExclusive(item.url, to)
                    moved.append((item.url, to))
                }
                try trash(folder)
            } catch {
                var recovered = true
                for (old, staged) in moved.reversed() {
                    do { try renameExclusive(staged, old) } catch { recovered = false }
                }
                for dir in dirs.reversed() { _ = rmdir(dir.path) } // Only empty staging folders.
                guard recovered else { throw ArchiveError.recovery(folder) }
                throw error
            }
        }
    }
}

extension Editor {
    func confirmTrash() {
        guard comparing, !saving, drag == nil, let doc = draft, let window, window.attachedSheet == nil else { return }
        do {
            let plan = try PhotoTrash(doc.record)
            let count = plan.entries.count
            let alert = NSAlert()
            alert.messageText = count == 1 ? "Move this photo to Trash?" : "Move these \(count) files to Trash?"
            let list = plan.entries.map(\.relative).joined(separator: "\n")
            alert.informativeText = list + "\n\nThe files will be together in one folder in the Trash. Unsaved versions of this photo will close. Archived originals stay in place."
            let cancel = alert.addButton(withTitle: "Cancel")
            let remove = alert.addButton(withTitle: "Move to Trash")
            remove.hasDestructiveAction = true
            cancel.keyEquivalent = "\u{1b}"
            alert.beginSheetModal(for: window) { [weak self] choice in
                guard let self, choice == .alertSecondButtonReturn, self.draft === doc else { return }
                self.moveToTrash(plan)
            }
            // AppKit clears Return from destructive buttons when it lays out
            // the sheet. Bind it afterwards so culling stays keyboard-only.
            remove.keyEquivalent = "\r"
            alert.window.defaultButtonCell = remove.cell as? NSButtonCell
        } catch { show(error) }
    }

    private func moveToTrash(_ plan: PhotoTrash) {
        guard !saving, current == plan.record.url else { return }
        saving = true
        needsDisplay = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try plan.move() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.saving = false
                self.needsDisplay = true
                switch result {
                case .success: self.didTrash(Set(plan.entries.map(\.url)))
                case .failure(let error): self.show(error)
                }
            }
        }
    }
}
