import Foundation

/// Native-only slots. Neither a recipe name nor its creator chooses a path.
struct WorkshopDrafts {
    let root: URL
    struct Entry: Identifiable, Sendable {
        let id: UUID
        let data: Data
        let date: Date
    }
    private func url(_ slot: UUID) -> URL {root.appending(path:slot.uuidString+".json")}
    func store(_ bytes: Data, in slot: UUID) throws {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try bytes.write(to:url(slot),options:.atomic)
    }
    func remove(_ slot: UUID, matching expected: Data) throws {
        let path=url(slot)
        guard FileManager.default.fileExists(atPath:path.path) else {return}
        guard try Data(contentsOf:path)==expected else {throw CocoaError(.fileWriteFileExists)}
        try FileManager.default.removeItem(at:path)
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
            return Entry(id:slot,data:data,date:values.contentModificationDate ?? .distantPast)
        }.sorted{$0.date > $1.date}
    }
}
