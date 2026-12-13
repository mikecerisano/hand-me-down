import AVFoundation
import ImageIO
import Photos
import SwiftUI

/// What the photo drawer knows: the pictures and videos, their rendered images, and which have just arrived.
@MainActor @Observable final class ScrapbookModel {
    var storageError: String?
    private(set) var records: [PhotoRecord] = []
    /// Bigger renders for viewing one picture at a time.
    private(set) var large: [UUID: (key: String, image: CGImage)] = [:]
    @ObservationIgnored private var redraws: [String: Task<Void, Never>] = [:]

    /// The viewer can keep displaying the previous picture during development, but Share
    /// can only send the version matching the controls and paper now in hand.
    func shareImage(for record: PhotoRecord) -> CGImage? {
        guard let print = large[record.id], print.key == PrintCache.key(record) else { return nil }
        return print.image
    }
    enum LoadState { case loading, ready, unavailable }
    private(set) var loadState = LoadState.loading
    /// Small renders of one photo as each camera would have taken it, for choosing a look by eye.
    private(set) var lookPreviews: [UUID: [String: CGImage]] = [:]
    /// The edits each preview was drawn with, so a stale one is redrawn and swapped, never blanked first.
    private var previewStates: [UUID: [String: String]] = [:]
    /// The print in hand with nothing cropped off, so that pushing the picture about in its frame shows
    /// what really lies beyond the edge. One at a time, with what it was drawn from.
    private(set) var whole: (id: UUID, state: String, image: CGImage)?

    /// The print in hand as it will be with the light the sliders are at now: the real print, drawn smaller
    /// so it keeps up with the finger. Never a guess at it, which jumped when the real one arrived.
    private(set) var trying: (id: UUID, edits: Edits, image: CGImage)?
    private var wanted: (id: UUID, edits: Edits)?
    private var tryingBusy = false
    private var trialRevision = 0

    func tryOut(_ id: UUID, edits: Edits) {
        trialRevision &+= 1
        wanted = (id, edits)
        guard !tryingBusy else { return }
        tryingBusy = true
        Task {
            // Only ever the newest: whatever the finger passed through while one was being drawn is skipped.
            while let next = wanted {
                wanted = nil
                let revision = trialRevision
                guard var record = records.first(where: { $0.id == next.id }), !record.isVideo else { continue }
                let base = record
                record.edits = next.edits
                let url = await library.originalURL(for: record)
                if let image = await bench.render(record: record, originalAt: url, longEdge: 1000, from: 1000, keepDeveloped: true),
                   revision == trialRevision, stillShows(base) {
                    trying = (next.id, next.edits, image)
                }
            }
            tryingBusy = false
        }
    }
    func stopTrying() {
        trialRevision &+= 1
        wanted = nil
        trying = nil
    }

    /// The picture a camera's settings are tried on: the newest photo in the drawer, uncropped and unedited.
    var testPicture: PhotoRecord? {
        records.first { !$0.isVideo }
    }

    /// The test picture as a camera takes it with these settings, drawn as the rulers move. Only ever the newest.
    private(set) var tuning: (camera: String, edits: Edits, image: CGImage)?
    private var tuningWanted: (camera: String, edits: Edits)?
    private var tuningBusy = false
    private var tuningRevision = 0

    func tune(_ camera: String, edits: Edits) {
        tuningRevision &+= 1
        if tunedOn == testPicture?.id, let saved = tuned[camera], saved.edits == edits.light {
            tuningWanted = nil
            tuning = (camera, saved.edits, saved.image)
            return
        }
        tuningWanted = (camera, edits.light)
        guard !tuningBusy else { return }
        tuningBusy = true
        Task {
            while let next = tuningWanted {
                tuningWanted = nil
                let revision = tuningRevision
                guard let picture = testPicture else { continue }
                // A draft or a held comparison must never replace the bag's saved preview.
                if let image = await testPrint(from: picture, camera: next.camera, edits: next.edits),
                   revision == tuningRevision, testPicture?.id == picture.id {
                    tuning = (next.camera, next.edits, image)
                }
            }
            tuningBusy = false
        }
    }

    /// The test picture as each camera takes it with its own settings, drawn ahead when the bag is opened so
    /// that a camera tapped shows its picture at once. Kept only while the bag is open.
    private(set) var tuned: [String: (edits: Edits, image: CGImage)] = [:]
    private var tunedOn: UUID?

    func warmTuning(_ cameras: [CameraSpec]) async {
        guard let picture = testPicture else { return }
        if tunedOn != picture.id { tuned = [:]; tunedOn = picture.id }
        for camera in cameras {
            let edits = (CameraDefaults.shared.edits(for: camera.id) ?? Edits()).light
            if tuned[camera.id]?.edits == edits { continue }
            guard let image = await testPrint(from: picture, camera: camera.id, edits: edits),
                  !Task.isCancelled, tunedOn == picture.id else { return }
            tuned[camera.id] = (edits, image)
        }
    }

    func clearTuningDraft() {
        tuningRevision &+= 1
        tuningWanted = nil
        tuning = nil
    }

    func forgetTuning() { clearTuningDraft(); tuned = [:]; tunedOn = nil }

    /// A print as a camera would have taken it, with only that camera's light settings: no crop, no date.
    func testPrint(from picture: PhotoRecord, camera: String, edits: Edits) async -> CGImage? {
        guard !picture.isVideo, !Task.isCancelled else { return nil }
        var sample = picture
        sample.lookID = camera
        sample.edits = edits.light.isUntouched ? nil : edits.light
        sample.dateStampOn = false
        sample.finish = nil
        let url = await library.originalURL(for: picture)
        return await bench.render(record: sample, originalAt: url, longEdge: 1000, from: 1000, keepDeveloped: true)
    }

    func loadWhole(for record: PhotoRecord) async {
        guard !record.isVideo, let size = pictureSizes[record.id], size.width > 0, size.height > 0 else { return }
        var uncropped = record
        var edits = record.edits ?? Edits()
        let turned = edits.quarterTurns % 2 != 0
        // The picture's own shape, named outright: a camera with a shape of its own then leaves it alone.
        edits.aspect = turned ? Double(size.height / size.width) : Double(size.width / size.height)
        edits.zoom = 1; edits.centreX = 0.5; edits.centreY = 0.5
        uncropped.edits = edits
        // The date belongs to the corner of the finished crop; left on here it would wander through the frame.
        uncropped.dateStampOn = false
        let state = "\(record.lookID) \(edits)"
        if let whole, whole.id == record.id, whole.state == state { return }
        let url = await library.originalURL(for: record)
        guard let image = await thumbnailer.render(record: uncropped, originalAt: url, longEdge: 1800),
              !Task.isCancelled, stillShows(record) else { return }
        whole = (record.id, state, image)
    }
    /// Pictures taken since the drawer was last looked at. They arrive with a flourish.
    private(set) var fresh: Set<UUID> = []
    /// The one new picture that came in by itself, if that is what happened.
    private var lone: UUID?

    private(set) var tidyMoments: [TidyMoment] = []
    private(set) var tidyRejects: [UUID] = []

    /// Tidy analyses originals. Captions, numbering and visual edits leave the input unchanged.
    var tidyCandidates: [UUID] { records.compactMap { $0.canTidy ? $0.id : nil } }

    /// Runs only while the drawer is on screen. A cancelled pass can resume from its cache.
    func tidy() async {
        let engine = TidyEngine(directory: await library.tidyDirectory())
        let result = await engine.results(for: records, library: library)
        guard !Task.isCancelled else { return }
        let eligible = Set(tidyCandidates)
        tidyMoments = result.moments.compactMap { $0.eligible(in: eligible) }
        let inMoments = Set(tidyMoments.flatMap { $0.prints.map(\.id) })
        tidyRejects = result.rejects.filter { eligible.contains($0) && !inMoments.contains($0) }
    }

    let sharePrinter: PhotoStripPrinter
    private let library: PhotoLibrary
    private let defaults: UserDefaults
    private let renderer = LookRenderer()
    private let thumbnailer = Thumbnailer()
    /// What is being changed under a finger is drawn on its own, never behind a drawer full of prints waiting
    /// for their pictures: on a full drawer a ruler's picture, or a camera's in the bag, came seconds late.
    private let bench = Thumbnailer()
    private static let seenKey = "drawerLastSeen"

    init(library: PhotoLibrary, defaults: UserDefaults = .shelf) {
        sharePrinter = PhotoStripPrinter(library: library)
        self.library = library
        self.defaults = defaults
    }

    func reload() async {
        guard let all = try? await library.checkedRecords() else {
            loadState = .unavailable
            return
        }
        let lastSeen = defaults.object(forKey: Self.seenKey) as? Date
        // Anything newer than the last look is fresh. The very first time, nothing is: a full drawer should not all rain down.
        if lastSeen == nil, !all.isEmpty, all.count <= 12 {
            // The drawer's first ever opening, after the first few pictures: they arrive like any others.
            // (A drawer already full the first time, as after an update, does not all rain down.)
            lone = all.count == 1 ? all[0].id : nil
            fresh.formUnion(all.map(\.id))
        }
        if let lastSeen {
            let arrived = all.filter { $0.capturedAt > lastSeen }.map(\.id)
            // A lone arrival is decided here, when it arrives: exactly one new picture and none still landing.
            // Counting later would mistake the last of a batch, as the others settle, for a picture on its own.
            lone = fresh.isEmpty && arrived.count == 1 ? arrived[0] : (arrived.isEmpty ? lone : nil)
            fresh.formUnion(arrived)
        }
        records = all
        // A newly starred or kept print leaves Tidy immediately, even during a long rescan.
        if !tidyMoments.isEmpty || !tidyRejects.isEmpty {
            let eligible = Set(tidyCandidates)
            tidyMoments = tidyMoments.compactMap { $0.eligible(in: eligible) }
            tidyRejects.removeAll { !eligible.contains($0) }
        }
        if !all.isEmpty { defaults.set(true, forKey: "printsSeen") }
        loadState = .ready
        defaults.set(Date.now, forKey: Self.seenKey)
    }

    /// When exactly one picture is new, it gets a grander entrance: out of a slot, full size, on its own.
    var soloArrival: PhotoRecord? {
        guard let id = lone, fresh.contains(id), fresh.count == 1 else { return nil }
        return records.first { $0.id == id }
    }

    /// Called once a fresh picture has finished arriving, so it settles in with the rest.
    func settled(_ id: UUID) { fresh.remove(id) }

    /// On a memory warning keep only what the open print needs, including an active comparison.
    func releasePreviews(keeping visible: UUID?) {
        large = large.filter { $0.key == visible }
        asShot = asShot.filter { $0.key == visible }
        lookPreviews = lookPreviews.filter { $0.key == visible }
        previewStates = previewStates.filter { $0.key == visible }
        if whole?.id != visible { whole = nil }
        tuned.removeAll()
        Task { [bench] in await bench.discardDeveloped() }
    }

    /// Keeps the drawer current: a shot still saving when the phone opened appears as soon as it lands.
    func watch(afterLoading: @MainActor () async -> Void = {}) async {
        let changes = await library.changes()
        await reload()
        await afterLoading()
        for await _ in changes {
            guard !Task.isCancelled else { return }
            await reload()
        }
    }

    func url(for record: PhotoRecord) async -> URL { await library.originalURL(for: record) }

    /// Facts and captions can change while a render runs without changing its pixels.
    private func stillShows(_ record: PhotoRecord) -> Bool {
        guard let current = records.first(where: { $0.id == record.id }) else { return false }
        return current.edits == record.edits && current.lookID == record.lookID && current.dateStampOn == record.dateStampOn
    }

    func thumbnail(for record: PhotoRecord) async -> CGImage? {
        if let kept = await PrintCache.find(record) { return kept }
        let url = await library.originalURL(for: record)
        guard !Task.isCancelled,
              let drawn = await thumbnailer.render(record: record, originalAt: url, longEdge: 720),
              !Task.isCancelled, stillShows(record) else { return nil }
        PrintCache.keep(drawn, for: record)
        return drawn
    }

    /// The whole picture's size in pixels as it sits upright, before any turning or cropping.
    private(set) var pictureSizes: [UUID: CGSize] = [:]

    func loadPictureSize(for record: PhotoRecord) async {
        guard pictureSizes[record.id] == nil, !record.isVideo else { return }
        let url = await library.originalURL(for: record)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Double, height > 0 else { return }
        // Orientations 5 to 8 are stored on their side.
        let sideways = ((properties[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5
        pictureSizes[record.id] = sideways ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// Each photo as the phone saw it, with no camera's look and nothing fixed: the same picture PLAIN COPY saves.
    private(set) var asShot: [UUID: CGImage] = [:]

    func loadAsShot(for record: PhotoRecord) async {
        guard asShot[record.id] == nil, !record.isVideo else { return }
        let url = await library.originalURL(for: record)
        let renderer = renderer
        let drawn = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let original = try? renderer.develop(originalAt: url, longEdge: 1800) else { return nil }
            let scale = min(1, 1800 / max(original.extent.width, original.extent.height))
            let small = original.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return LookRenderer.context.createCGImage(small, from: small.extent)
        }.value
        guard !Task.isCancelled, records.contains(where: { $0.id == record.id }) else { return }
        asShot = [record.id: drawn].compactMapValues { $0 }
    }

    func loadLarge(for record: PhotoRecord) async {
        guard !record.isVideo, !Task.isCancelled, stillShows(record) else { return }
        // First loads belong to the page, so a fast swipe can still cancel them.
        guard let previous = large[record.id] else {
            await developLarge(record)
            return
        }
        let key = PrintCache.key(record)
        guard previous.key != key else { return }
        // The viewer and the editor can both ask for the same replacement. Keep
        // the old image visible until one shared render has finished.
        if let running = redraws[key] {
            await running.value
            return
        }
        let task = Task { await developLarge(record) }
        redraws[key] = task
        await task.value
        redraws[key] = nil
    }

    private func developLarge(_ record: PhotoRecord) async {
        guard !Task.isCancelled, stillShows(record) else { return }
        let url = await library.originalURL(for: record)
        let drawn = await thumbnailer.render(record: record, originalAt: url, longEdge: 1800)
        // Only the print in hand and its neighbours are kept at this size; a long look through the drawer must not fill the phone.
        guard !Task.isCancelled, stillShows(record) else { return }
        if large.count >= 5, large[record.id] == nil { large = [:] }
        large[record.id] = drawn.map { (PrintCache.key(record), $0) }
    }

    /// Changes a photo's look or edits, saves it, and has its pictures redrawn.
    func change(_ id: UUID, _ change: (inout PhotoRecord) -> Void) async {
        guard let index = records.firstIndex(where: { $0.id == id }), !records[index].isVideo else { return }
        var record = records[index]
        let before = record
        change(&record)
        if record.edits?.isUntouched == true { record.edits = nil }
        let revision = trialRevision
        // Kept here at once, so a second change made while this one is being saved starts from it and not from the old print.
        records[index] = record
        do {
            try await library.update(record, from: before)
        } catch {
            if revision == trialRevision { stopTrying() }
            storageError = "Couldn’t save the change to this print."
            await reload()
            return
        }
        // A change of paper alone leaves the picture as it is: nothing to redraw.
        if record.edits == before.edits, record.lookID == before.lookID, record.dateStampOn == before.dateStampOn {
            if record == before, revision == trialRevision { stopTrying() }
            await reload()
            return
        }
        if large[id] != nil { await loadLarge(for: record) }
        // The real print is here: the quick one steps aside, unless the sliders have moved on since.
        if revision == trialRevision, stillShows(record) { stopTrying() }
        // A crop or a change of light changes every look's preview; a change of look alone does not.
        // They stay on the mat until their replacements are drawn: blanking them made every one flicker grey.
        await reload()
    }

    /// Writes on a print. Works for videos too, and redraws nothing.
    func write(_ caption: String, on id: UUID) async {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = records[index]
        var record = before
        record.caption = trimmed.isEmpty ? nil : String(trimmed.prefix(60))
        guard before.caption != record.caption else { return }
        records[index] = record
        do {
            try await library.update(record, from: before)
        } catch {
            storageError = "Couldn’t save the caption on this print."
        }
        await reload()
    }

    /// Draws one photo as each of the cameras would have taken it, one at a time.
    func loadLookPreviews(for record: PhotoRecord) async {
        guard !record.isVideo else { return }
        let url = await library.originalURL(for: record)
        // A test print shows the whole picture: where it is trimmed, and how close, are left out. So moving
        // the picture about in its frame redraws none of them; only light and turning do.
        var plain = record.edits ?? Edits()
        plain.aspect = nil; plain.zoom = 1; plain.centreX = 0.5; plain.centreY = 0.5
        // A test print is this small, so each look is pushed a little: enough to tell ten of them apart by eye.
        plain.effect = max(plain.effect, 0.5)
        let state = String(describing: plain)
        if lookPreviews.count > 3 {
            lookPreviews = lookPreviews.filter { $0.key == record.id }
            previewStates = previewStates.filter { $0.key == record.id }
        }
        let first = lookPreviews[record.id] == nil
        var drawn: [String: CGImage] = [:]
        for camera in Self.looks(for: record) where previewStates[record.id]?[camera.id] != state {
            var asThisCamera = record
            asThisCamera.lookID = camera.id
            asThisCamera.edits = plain
            guard let image = await thumbnailer.render(record: asThisCamera, originalAt: url, longEdge: 240, from: 900) else { continue }
            // The picture has been changed again since this one was begun: leave it for the newer run.
            if Task.isCancelled { return }
            if first {
                // The first time there is nothing to replace, so each is shown as soon as it is ready.
                lookPreviews[record.id, default: [:]][camera.id] = image
                previewStates[record.id, default: [:]][camera.id] = state
            } else {
                drawn[camera.id] = image
            }
        }
        // Redrawn ones change together, in one soft fade, not one after another.
        guard !drawn.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            for (id, image) in drawn {
                lookPreviews[record.id, default: [:]][id] = image
                previewStates[record.id, default: [:]][id] = state
            }
        }
    }

    /// Prints a picture from somewhere else as the given camera would have taken it. It keeps the day it was
    /// really taken, where the file says, so it lands among that day's prints.
    @discardableResult func bringIn(_ data: Data, fileExtension: String, camera: String) async -> PhotoRecord? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let coordinate = PrintLocation.shared.authorized ? Self.coordinate(source) : nil
        let record = try? await library.add(original: data, fileExtension: fileExtension.lowercased(), capturedAt: Self.dateTaken(source) ?? .now,
                                            cameraID: camera, flashFired: false, dateStampOn: false,
                                            edits: CameraDefaults.shared.starting(camera, with: nil), coordinate: coordinate)
        if let record {
            Task(priority: .utility) { [library] in
                try? await library.numberPrint(record.id)
            }
        }
        await reload()
        return record
    }

    private static func coordinate(_ source: CGImageSource) -> (Double, Double)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] else { return nil }
        return PrintMemory.coordinate(gps)
    }

    private static func dateTaken(_ source: CGImageSource) -> Date? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let written = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return format.date(from: written)
    }

    /// Fills in the back when it is first turned over, without holding up the drawer.
    func remember(_ id: UUID) async {
        guard let record = records.first(where: { $0.id == id }), !record.isVideo,
              record.memoryComplete != true else { return }
        let url = await library.originalURL(for: record)
        guard !Task.isCancelled else { return }
        let input = PrintMemory.Input(record)
        let inspection = Task.detached(priority: .utility) { PrintMemory.inspect(url) }
        guard let found = await inspection.value, !Task.isCancelled else { return }
        var place = record.placeName
        #if DEBUG
        if let fake = UserDefaults.standard.string(forKey: "fakePlace"), !fake.isEmpty { place = fake }
        #endif
        var resolvedPlace = false
        if place == nil, let lat = record.latitude, let lon = record.longitude {
            place = await PrintMemory.place(latitude: lat, longitude: lon)
            resolvedPlace = place != nil
        }
        guard !Task.isCancelled else { return }
        let title = record.caption == nil ? await PrintMemory.phrase(place: place, day: PrintMemory.partOfDay(record.capturedAt), labels: found.labels) : nil
        // The title can also contain the place. Discard both if access was revoked while writing it.
        guard !Task.isCancelled, !resolvedPlace || PrintLocation.shared.authorized else { return }
        let savedPlace = place
        try? await library.addFacts(id) { current in
            guard current.memoryComplete != true, PrintMemory.Input(current) == input else { return }
            current.placeName = savedPlace
            current.peopleCount = found.faces
            if current.caption == nil { current.memoryTitle = title }
            current.memoryComplete = true
        }
        await reload()
    }

    /// The looks a print can be given: the cameras found so far, and always its own.
    static func looks(for record: PhotoRecord) -> [CameraSpec] {
        let found = Set(Finds.shared.cameras.map(\.id)).union([record.cameraID, record.lookID])
        return CameraCatalog.all.filter { found.contains($0.id) }
    }

    /// Changes the star without changing the original or any edits made in the meantime.
    @discardableResult func setStar(_ id: UUID, to starred: Bool) async -> Bool {
        await saveStars([id], to: starred)
    }

    /// Stars every picked print, unless they are all already starred.
    static func starChoice(_ records: [PhotoRecord]) -> Bool {
        !records.isEmpty && !records.allSatisfy { $0.starred == true }
    }

    func setStars(_ ids: Set<UUID>) async {
        let chosen = records.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let star = Self.starChoice(chosen)
        _ = await saveStars(ids, to: star)
    }

    private func saveStars(_ ids: Set<UUID>, to star: Bool) async -> Bool {
        do {
            try await library.setStars(ids, to: star)
            await reload()
            return true
        } catch {
            storageError = "Couldn’t save the star selection."
            return false
        }
    }

    /// Commit the decision before taking the suggestions off the desk.
    @discardableResult func resolveTidy(removing ids: Set<UUID> = [], keeping keepers: Set<UUID> = []) async -> Bool {
        do {
            let removed = try await library.resolveTidy(removing: ids, keeping: keepers)
            await didRemove(removed)
            return true
        } catch LibraryError.keeperUnavailable {
            storageError = "Couldn’t open the print you chose to keep. Nothing was removed."
        } catch {
            storageError = "Couldn’t save your Tidy choices. Nothing was removed."
        }
        return false
    }

    /// The next starred print when one is unstarred while looking through the starred pile.
    static func nextAfterUnstarring(_ id: UUID, in records: [PhotoRecord]) -> UUID? {
        nextAfterDeleting(id, in: records.filter { $0.starred == true })
    }

    /// The print after the deleted one, or the one before it at the end.
    static func nextAfterDeleting(_ id: UUID, in records: [PhotoRecord]) -> UUID? {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return nil }
        if index + 1 < records.count { return records[index + 1].id }
        return index > 0 ? records[index - 1].id : nil
    }

    @discardableResult func delete(_ record: PhotoRecord) async -> Bool {
        await delete([record.id])
    }

    @discardableResult func delete(_ ids: Set<UUID>) async -> Bool {
        do {
            let removed = try await library.delete(ids)
            await didRemove(removed)
            return true
        } catch {
            storageError = "Couldn’t remove the selected prints. They’re still in the drawer."
            return false
        }
    }

    private func didRemove(_ removed: Set<UUID>) async {
        for id in removed {
            large[id] = nil
            asShot[id] = nil
            pictureSizes[id] = nil
            lookPreviews[id] = nil
            previewStates[id] = nil
            if whole?.id == id { whole = nil }
            if trying?.id == id || wanted?.id == id { stopTrying() }
            if tunedOn == id { forgetTuning() }
            fresh.remove(id)
        }
        await reload()
    }

    /// Keep permission failures separate from missing originals and failed Photos writes.
    /// `plain` saves the picture as the phone saw it, with no camera's look and no fixes: the safe copy.
    func saveToPhotos(_ record: PhotoRecord, plain: Bool = false) async -> PhotoSaveResult {
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else { return .noAccess }
        let url = await library.originalURL(for: record)
        if record.isVideo {
            return await Self.addToPhotos(taken: record.capturedAt) { $0.addResource(with: .video, fileURL: url, options: nil) }
        }
        let renderer = renderer
        let data = await Task.detached(priority: .userInitiated) { () -> Data? in
            if plain {
                guard let original = try? renderer.develop(originalAt: url) else { return nil }
                // Imported originals can carry GPS and camera metadata. Export only the developed pixels.
                return LookRenderer.context.jpegRepresentation(of: original.settingProperties([:]),
                                                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [:])
            }
            return try? renderer.jpeg(of: record, originalAt: url)
        }.value
        guard let data else { return .unreadable }
        return await Self.addToPhotos(taken: record.capturedAt) { $0.addResource(with: .photo, data: data, options: nil) }
    }

    /// Photos runs the change on a queue of its own, so nothing here may belong to the main thread:
    /// a change written inside a main-thread method is checked for that as it runs, and stops the app.
    private nonisolated static func addToPhotos(taken: Date, _ fill: @escaping @Sendable (PHAssetCreationRequest) -> Void) async -> PhotoSaveResult {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = taken
                fill(request)
            }
            return .saved
        } catch {
            return .failed
        }
    }
}

enum PhotoSaveResult: Sendable {
    case saved, noAccess, unreadable, failed

    var message: String {
        switch self {
        case .saved: "Saved to Photos."
        case .noAccess: "Allow HandMeDown to add to Photos in Settings."
        case .unreadable: "Couldn’t open the original."
        case .failed: "Photos couldn’t save the copy. Try again."
        }
    }
}

/// Remember only successful saves for this selection. A retry skips those items.
struct PhotoSaveBatch {
    enum Kind { case prints, originals }
    let selection: Set<UUID>
    private(set) var kind: Kind = .prints
    private var prints: Set<UUID> = []
    private var originals: Set<UUID> = []
    private var attempted: Set<Kind> = []
    private(set) var failure: PhotoSaveResult?

    init(selection: Set<UUID>) { self.selection = selection }

    var saved: Set<UUID> { saved(for: kind) }
    var remaining: Set<UUID> { selection.subtracting(saved) }

    private func saved(for kind: Kind) -> Set<UUID> { kind == .prints ? prints : originals }

    func retryCount(for kind: Kind) -> Int? {
        attempted.contains(kind) ? selection.subtracting(saved(for: kind)).count : nil
    }

    mutating func begin(_ kind: Kind) {
        self.kind = kind
        attempted.insert(kind)
        failure = nil
    }

    mutating func record(_ result: PhotoSaveResult, for id: UUID, isVideo: Bool = false) {
        guard selection.contains(id) else { return }
        if result == .saved {
            // A movie has just one file. Saving both versions of the photos mustn't double it.
            if kind == .prints || isVideo { prints.insert(id) }
            if kind == .originals || isVideo { originals.insert(id) }
        } else {
            failure = result
        }
    }

    var message: String {
        let copies = kind == .originals ? (saved.count == 1 ? " original" : " originals") : ""
        if saved == selection { return "Saved \(saved.count)\(copies) to Photos." }
        let reason = failure?.message ?? "Try again."
        return "Saved \(saved.count) of \(selection.count). \(reason)"
    }
}

/// Decides whether a finger is scrolling, sweeping across prints, or still making a tap.
enum PrintSelectionGesture: Equatable {
    case scroll, select, tap

    static func decide(translation: CGSize, elapsed: TimeInterval) -> Self {
        let x = abs(translation.width), y = abs(translation.height)
        if y >= 10 && y >= x { return .scroll }
        if x >= 14 && x > y * 1.5 { return .select }
        if elapsed >= 0.4 && x >= 10 && x > y { return .select }
        return .tap
    }
}


/// The words for asking before something is deleted: a video is called a video, not a print.
enum DeleteWords {
    static func question(videos: Int, photos: Int) -> String {
        switch (videos, photos) {
        case (1, 0): "Delete this video?"
        case (0, 1), (0, 0): "Delete this print?"
        case (_, 0): "Delete \(videos) videos?"
        case (0, _): "Delete \(photos) prints?"
        default: "Delete \(photos + videos) prints and videos?"
        }
    }

    static func answer(videos: Int, photos: Int) -> String {
        switch (videos, photos) {
        case (1, 0): "Delete Video"
        case (0, 1), (0, 0): "Delete Print"
        case (_, 0): "Delete Videos"
        case (0, _): "Delete Prints"
        default: "Delete All"
        }
    }

    static func question(_ records: [PhotoRecord]) -> String { question(videos: records.filter(\.isVideo).count, photos: records.filter { !$0.isVideo }.count) }
    static func answer(_ records: [PhotoRecord]) -> String { answer(videos: records.filter(\.isVideo).count, photos: records.filter { !$0.isVideo }.count) }
}
