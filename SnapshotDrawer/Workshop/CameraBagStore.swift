import Foundation

struct CameraBagStore: Sendable {
    enum Failure: Error { case corrupt }
    let folder: URL

    func contents() throws -> String {
        var rows = [[String:Any]]()
        var skipped = 0
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path) {
            let files = try fm.contentsOfDirectory(at:folder, includingPropertiesForKeys:[.contentModificationDateKey],
                                                   options:[.skipsHiddenFiles])
            let dated = files.filter { $0.pathExtension == "json" }.map { url in
                (url, (try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast)
            }
            for (url,_) in dated.sorted(by: { $0.1 > $1.1 }) {
                do {
                    let revision = try verified(url)
                    rows.append(["id":revision.id, "recipe":try JSONSerialization.jsonObject(with:revision.data)])
                } catch { skipped += 1 }
            }
        }
        return String(decoding:try JSONSerialization.data(withJSONObject:["rows": rows, "skipped": skipped]),as:UTF8.self)
    }

    private func verified(_ url:URL) throws -> RecipeRevision {
        let attributes = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              let size = attributes.fileSize, size <= 8192 else { throw Failure.corrupt }
        let revision = try RecipeRevision(Data(contentsOf:url))
        guard url.lastPathComponent == revision.id + ".json" else { throw Failure.corrupt }
        return revision
    }

    /// Puts a camera in the bag, and says whether it was missing. The name is the hash of what belongs in the
    /// file, so a damaged copy is simply written again.
    private func keep(_ revision: RecipeRevision) throws -> Bool {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(revision.id + ".json")
        if (try? verified(file)) != nil { return false }
        try revision.data.write(to: file, options: .atomic)
        return true
    }

    /// Takes a camera's file away, damaged or not. Never a folder and all that is in it.
    private func discard(_ file: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return }
        guard try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true else { throw Failure.corrupt }
        try fm.removeItem(at: file)
    }

    /// Saves a changed camera over the one it came from. The new file is written first, so nothing that
    /// goes wrong can lose both, and it keeps the old one's date, which is its place in the bag.
    private func replace(_ old: String, with revision: RecipeRevision) throws {
        guard old.wholeMatch(of: /[0-9a-f]{64}/) != nil else { throw ProofError.invalidRecipe }
        let fm = FileManager.default
        let file = folder.appendingPathComponent(revision.id + ".json")
        let previous = folder.appendingPathComponent(old + ".json")
        let isNew = try keep(revision)
        guard old != revision.id, fm.fileExists(atPath: previous.path) else { return }
        if isNew, let date = try? previous.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
            try? fm.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        do { try discard(previous) } catch {
            // The old one would not go. Undo the new one, so "couldn't save" is true and trying again starts afresh.
            if isNew { try? fm.removeItem(at: file) }
            throw error
        }
    }

    func apply(_ action:String, input:Data, replacing old: String? = nil) throws -> String {
        let revision = try RecipeRevision(input)
        let file = folder.appendingPathComponent(revision.id + ".json")
        switch action {
        case "add":
            _ = try keep(revision)
        case "replace":
            guard let old else { throw ProofError.invalidRecipe }
            try replace(old, with: revision)
        case "remove":
            try discard(file)
        default: throw ProofError.unknownAction
        }
        return try contents()
    }
}
