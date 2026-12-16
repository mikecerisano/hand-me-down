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

    func apply(_ action:String, input:Data) throws -> String {
        let revision = try RecipeRevision(input)
        let file = folder.appendingPathComponent(revision.id + ".json")
        let fm = FileManager.default
        switch action {
        case "add":
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            if fm.fileExists(atPath:file.path) { _ = try verified(file) }
            else { try revision.data.write(to:file, options:.atomic) }
        case "remove":
            if fm.fileExists(atPath:file.path) {
                _ = try verified(file)
                try fm.removeItem(at:file)
            }
        default: throw ProofError.unknownAction
        }
        return try contents()
    }
}
