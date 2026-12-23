import Foundation

/// Native-only slots. Neither a recipe name nor its creator chooses a path.
struct WorkshopDrafts {
    let root: URL
    struct Entry: Identifiable, Sendable {
        let id: UUID
        let data: Data
        let date: Date
        /// The camera this draft started as. Only a hint for the bag, so a draft without one is still whole.
        let openedFrom: Data?
    }
    private func url(_ slot: UUID) -> URL {root.appending(path:slot.uuidString+".json")}
    // Not .json, so it is never read as a draft of its own.
    private func originURL(_ slot: UUID) -> URL {root.appending(path:slot.uuidString+".from")}
    private func origin(_ slot: UUID) -> Data? {
        let path=originURL(slot)
        guard let values=try? path.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),
              values.isRegularFile==true,let count=values.fileSize,count>0,count<=8192 else {return nil}
        return try? Data(contentsOf:path)
    }
    func store(_ bytes: Data, in slot: UUID, openedFrom: Data? = nil) throws {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try bytes.write(to:url(slot),options:.atomic)
        guard origin(slot) != openedFrom else {return}
        // A stale hint could point at the wrong camera. None at all is safe.
        try? FileManager.default.removeItem(at:originURL(slot))
        try? openedFrom?.write(to:originURL(slot),options:.atomic)
    }
    func remove(_ slot: UUID, matching expected: Data) throws {
        let path=url(slot)
        guard FileManager.default.fileExists(atPath:path.path) else {return}
        guard try Data(contentsOf:path)==expected else {throw CocoaError(.fileWriteFileExists)}
        try FileManager.default.removeItem(at:path)
        try? FileManager.default.removeItem(at:originURL(slot))
    }
    func entries() throws -> [Entry] {
        let fm=FileManager.default
        guard fm.fileExists(atPath:root.path) else {return []}
        let keys:Set<URLResourceKey>=[.contentModificationDateKey,.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]
        let files=try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:Array(keys))
        return files.compactMap { file -> Entry? in
            guard file.pathExtension=="json",
                  let slot=UUID(uuidString:file.deletingPathExtension().lastPathComponent),
                  let values=try? file.resourceValues(forKeys:keys),
                  values.isSymbolicLink != true,values.isRegularFile==true,
                  let count=values.fileSize,count>0,count<=8192,
                  let data=try? Data(contentsOf:file) else {return nil}
            return Entry(id:slot,data:data,date:values.contentModificationDate ?? .distantPast,openedFrom:origin(slot))
        }.sorted{$0.date > $1.date}
    }
}
