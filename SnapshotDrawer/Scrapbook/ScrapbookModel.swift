import AVFoundation
import ImageIO
import Photos
import SwiftUI

/// What the photo drawer knows: the pictures and videos, their rendered images, and which have just arrived.
@MainActor @Observable final class ScrapbookModel {
    private(set) var records: [PhotoRecord] = []
    private(set) var thumbnails: [UUID: CGImage] = [:]
    /// Bigger renders for viewing one picture at a time.
    private(set) var large: [UUID: CGImage] = [:]
    private(set) var loaded = false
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

    func tryOut(_ id: UUID, edits: Edits) {
        wanted = (id, edits)
        guard !tryingBusy else { return }
        tryingBusy = true
        Task {
            // Only ever the newest: whatever the finger passed through while one was being drawn is skipped.
            while let next = wanted {
                wanted = nil
                guard var record = records.first(where: { $0.id == next.id }), !record.isVideo else { continue }
                record.edits = next.edits
                let url = await library.originalURL(for: record)
                if let image = await bench.render(record: record, originalAt: url, longEdge: 1000, from: 1000, keepDeveloped: true) {
                    trying = (next.id, next.edits, image)
                }
            }
            tryingBusy = false
        }
    }
    func stopTrying() { wanted = nil; trying = nil }

    /// The picture a camera's settings are tried on: the newest photo in the drawer, uncropped and unedited.
    var testPicture: PhotoRecord? {
        records.filter { !$0.isVideo }.max { $0.capturedAt < $1.capturedAt }
    }

    /// The test picture as a camera takes it with these settings, drawn as the rulers move. Only ever the newest.
    private(set) var tuning: (camera: String, edits: Edits, image: CGImage)?
    private var tuningWanted: (camera: String, edits: Edits)?
    private var tuningBusy = false

    func tune(_ camera: String, edits: Edits) {
        tuningWanted = (camera, edits.light)
        guard !tuningBusy else { return }
        tuningBusy = true
        Task {
            while let next = tuningWanted {
                tuningWanted = nil
                guard let record = testPicture.map({ Self.taken(by: next.camera, from: $0, edits: next.edits) }) else { continue }
                let url = await library.originalURL(for: record)
                if let image = await bench.render(record: record, originalAt: url, longEdge: 1000, from: 1000, keepDeveloped: true) {
                    tuning = (next.camera, next.edits, image)
                    if tunedOn == record.id { tuned[next.camera] = (next.edits, image) }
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
        let url = await library.originalURL(for: picture)
        for camera in cameras {
            let edits = (CameraDefaults.shared.edits(for: camera.id) ?? Edits()).light
            if tuned[camera.id]?.edits == edits { continue }
            let record = Self.taken(by: camera.id, from: picture, edits: edits)
            guard let image = await bench.render(record: record, originalAt: url, longEdge: 1000, from: 1000, keepDeveloped: true),
                  !Task.isCancelled, tunedOn == picture.id else { return }
            tuned[camera.id] = (edits, image)
        }
    }

    /// A camera newly opened starts from its own picture, not from whatever the last one left on the bench.
    func startTuning() { tuning = nil }

    func forgetTuning() { tuning = nil; tuned = [:]; tunedOn = nil; tuningWanted = nil }

    /// A print as a camera would have taken it, with only that camera's light settings: no crop, no date.
    private static func taken(by camera: String, from record: PhotoRecord, edits: Edits) -> PhotoRecord {
        var out = record
        out.lookID = camera
        out.edits = edits.light.isUntouched ? nil : edits.light
        out.dateStampOn = false
        out.finish = nil
        return out
    }

    func loadWhole(for record: PhotoRecord) async {
        guard !record.isVideo, let size = pictureSizes[record.id] else { return }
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
        guard let image = await thumbnailer.render(record: uncropped, originalAt: url, longEdge: 1800), !Task.isCancelled else { return }
        whole = (record.id, state, image)
    }
    /// Pictures taken since the drawer was last looked at. They arrive with a flourish.
    private(set) var fresh: Set<UUID> = []
    /// The one new picture that came in by itself, if that is what happened.
    private var lone: UUID?

    private(set) var tidyMoments: [TidyMoment] = []
    private(set) var tidyRejects: [UUID] = []

    /// Runs only while the drawer is on screen. A cancelled pass can resume from its cache.
    func tidy() async {
        let engine = TidyEngine(directory: await library.tidyDirectory())
        let result = await engine.results(for: records, library: library)
        guard !Task.isCancelled else { return }
        let protected = Set(records.filter { $0.starred == true }.map(\.id))
        tidyMoments = result.moments.compactMap { moment in
            let prints = moment.prints.filter { !protected.contains($0.id) }
            return prints.count > 1 ? TidyMoment(prints: prints) : nil
        }
        let inMoments = Set(tidyMoments.flatMap { $0.prints.map(\.id) })
        tidyRejects = result.rejects.filter { !protected.contains($0) && !inMoments.contains($0) }
    }

    private let library: PhotoLibrary
    private let defaults: UserDefaults
    private let renderer = LookRenderer()
    private let thumbnailer = Thumbnailer()
    /// What is being changed under a finger is drawn on its own, never behind a drawer full of prints waiting
    /// for their pictures: on a full drawer a ruler's picture, or a camera's in the bag, came seconds late.
    private let bench = Thumbnailer()
    private static let seenKey = "drawerLastSeen"

    init(library: PhotoLibrary, defaults: UserDefaults = .shelf) {
        self.library = library
        self.defaults = defaults
    }

    func reload() async {
        let all = await library.all()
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
        // Prints already drawn are on the desk the moment the drawer opens, not a moment after.
        for record in all where thumbnails[record.id] == nil {
            if let kept = PrintCache.image(for: record) { thumbnails[record.id] = kept }
        }
        records = all
        if !all.isEmpty { defaults.set(true, forKey: "printsSeen") }
        loaded = true
        defaults.set(Date.now, forKey: Self.seenKey)
    }

    /// When exactly one picture is new, it gets a grander entrance: out of a slot, full size, on its own.
    var soloArrival: PhotoRecord? {
        guard let id = lone, fresh.contains(id), fresh.count == 1 else { return nil }
        return records.first { $0.id == id }
    }

    /// Called once a fresh picture has finished arriving, so it settles in with the rest.
    func settled(_ id: UUID) { fresh.remove(id) }

    /// Keeps the drawer current: a shot still saving when the phone opened appears as soon as it lands.
    func watch() async {
        for await _ in NotificationCenter.default.notifications(named: .photoLibraryChanged).map({ _ in () }) {
            await reload()
        }
    }

    func url(for record: PhotoRecord) async -> URL { await library.originalURL(for: record) }

    func loadThumbnail(for record: PhotoRecord) async {
        guard thumbnails[record.id] == nil else { return }
        // Kept from the last time the drawer was open, or the last time the app ran.
        if let kept = await PrintCache.find(record) { thumbnails[record.id] = kept; return }
        let url = await library.originalURL(for: record)
        guard let drawn = await thumbnailer.render(record: record, originalAt: url, longEdge: 720) else { return }
        thumbnails[record.id] = drawn
        PrintCache.keep(drawn, for: record)
    }

    /// The whole picture's size in pixels as it sits upright, before any turning or cropping.
    private(set) var pictureSizes: [UUID: CGSize] = [:]

    func loadPictureSize(for record: PhotoRecord) async {
        guard pictureSizes[record.id] == nil, !record.isVideo else { return }
        let url = await library.originalURL(for: record)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double, let height = properties[kCGImagePropertyPixelHeight] as? Double else { return }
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
            guard let original = try? renderer.develop(originalAt: url) else { return nil }
            let scale = min(1, 1800 / max(original.extent.width, original.extent.height))
            let small = original.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return LookRenderer.context.createCGImage(small, from: small.extent)
        }.value
        asShot = [record.id: drawn].compactMapValues { $0 }
    }

    func loadLarge(for record: PhotoRecord) async {
        guard large[record.id] == nil, !record.isVideo else { return }
        let url = await library.originalURL(for: record)
        let drawn = await thumbnailer.render(record: record, originalAt: url, longEdge: 1800)
        // Only the print in hand and its neighbours are kept at this size; a long look through the drawer must not fill the phone.
        if large.count > 4 { large = large.filter { $0.key == record.id } }
        large[record.id] = drawn
    }

    /// Changes a photo's look or edits, saves it, and has its pictures redrawn.
    func change(_ id: UUID, _ change: (inout PhotoRecord) -> Void) async {
        guard let index = records.firstIndex(where: { $0.id == id }), !records[index].isVideo else { return }
        var record = records[index]
        let before = record
        change(&record)
        if record.edits?.isUntouched == true { record.edits = nil }
        // Kept here at once, so a second change made while this one is being saved starts from it and not from the old print.
        records[index] = record
        try? await library.update(record)
        // A change of paper alone leaves the picture as it is: nothing to redraw.
        if record.edits == before.edits, record.lookID == before.lookID {
            await reload()
            return
        }
        // The big picture in hand is redrawn here and swapped in, never cleared and left for the view to ask
        // for again: the view asked while this change was still being saved, and was told it had one already.
        if large[id] != nil {
            let url = await library.originalURL(for: record)
            let fresh = await thumbnailer.render(record: record, originalAt: url, longEdge: 1800)
            // Only if nothing has changed it again in the meantime: a later change draws its own.
            if let now = records.first(where: { $0.id == id }), now.edits == record.edits, now.lookID == record.lookID { large[id] = fresh }
        }
        // The real print is here: the quick one steps aside, unless the sliders have moved on since.
        if trying?.id == id, wanted == nil { trying = nil }
        // A crop or a change of light changes every look's preview; a change of look alone does not.
        // They stay on the mat until their replacements are drawn: blanking them made every one flicker grey.
        await reload()
        // The small picture is redrawn here and swapped in when ready. Clearing it and waiting for the view
        // to ask again left a grey blank, because a view already on screen never asks twice.
        let url = await library.originalURL(for: record)
        if let fresh = await thumbnailer.render(record: record, originalAt: url, longEdge: 720) {
            thumbnails[id] = fresh
            PrintCache.keep(fresh, for: record)
        }
    }

    /// Writes on a print. Works for videos too, and redraws nothing.
    func write(_ caption: String, on id: UUID) async {
        guard var record = records.first(where: { $0.id == id }) else { return }
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        record.caption = trimmed.isEmpty ? nil : String(trimmed.prefix(60))
        if record.caption == nil && record.memoryTitle == nil { record.memoryComplete = nil }
        try? await library.update(record)
        if record.caption == nil && record.memoryTitle == nil {
            try? await library.addFacts(id) { $0.memoryComplete = nil }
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
        let record = try? await library.add(original: data, fileExtension: fileExtension.lowercased(), capturedAt: Self.dateTaken(source) ?? .now,
                                            cameraID: camera, flashFired: false, dateStampOn: false,
                                            edits: CameraDefaults.shared.starting(camera, with: nil))
        if let record {
            let coordinate = Self.coordinate(source)
            Task(priority: .utility) { [library] in
                try? await library.numberPrint(record.id)
                if let coordinate { try? await library.addFacts(record.id) { $0.latitude = coordinate.0; $0.longitude = coordinate.1; $0.memoryComplete = nil } }
            }
        }
        await reload()
        return record
    }

    private static func coordinate(_ source: CGImageSource) -> (Double, Double)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
              let lat = gps[kCGImagePropertyGPSLatitude] as? Double,
              let lon = gps[kCGImagePropertyGPSLongitude] as? Double else { return nil }
        let south = (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S"
        let west = (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W"
        return (south ? -lat : lat, west ? -lon : lon)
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
        let found = await Task.detached(priority: .utility) { PrintMemory.inspect(url) }.value
        var place = record.placeName
        #if DEBUG
        if let fake = UserDefaults.standard.string(forKey: "fakePlace"), !fake.isEmpty { place = fake }
        #endif
        if place == nil, let lat = record.latitude, let lon = record.longitude {
            place = await PrintMemory.place(latitude: lat, longitude: lon)
        }
        let title = record.caption == nil ? await PrintMemory.phrase(place: place, day: PrintMemory.partOfDay(record.capturedAt), labels: found.labels) : nil
        let savedPlace = place
        try? await library.addFacts(id) { current in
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
    func setStar(_ id: UUID, to starred: Bool) async {
        try? await library.addFacts(id) { $0.starred = starred }
        await reload()
    }

    /// Stars every picked print, unless they are all already starred.
    static func starChoice(_ records: [PhotoRecord]) -> Bool {
        !records.isEmpty && !records.allSatisfy { $0.starred == true }
    }

    func setStars(_ ids: Set<UUID>) async {
        let chosen = records.filter { ids.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let star = Self.starChoice(chosen)
        for record in chosen { try? await library.addFacts(record.id) { $0.starred = star } }
        await reload()
    }

    /// Tidy never removes a starred print, even if its suggestions have become stale.
    func deleteFromTidy(_ ids: [UUID]) async {
        for id in ids {
            guard let record = records.first(where: { $0.id == id }), record.starred != true else { continue }
            await delete(record)
        }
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

    func delete(_ record: PhotoRecord) async {
        try? await library.delete(record.id)
        thumbnails[record.id] = nil
        large[record.id] = nil
        fresh.remove(record.id)
        await reload()
    }

    /// Exports the finished picture or video. Returns false if Photos access is refused or the save fails.
    /// `plain` saves the picture as the phone saw it, with no camera's look and no fixes: the safe copy.
    func saveToPhotos(_ record: PhotoRecord, plain: Bool = false) async -> Bool {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) != .denied else { return false }
        let url = await library.originalURL(for: record)
        if record.isVideo {
            return await Self.addToPhotos(taken: record.capturedAt) { $0.addResource(with: .video, fileURL: url, options: nil) }
        }
        let renderer = renderer
        let data = await Task.detached(priority: .userInitiated) { () -> Data? in
            if plain {
                guard let original = try? renderer.develop(originalAt: url) else { return nil }
                return LookRenderer.context.jpegRepresentation(of: original, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [:])
            }
            guard let image = try? renderer.finished(originalAt: url, look: LookRegistry.look(id: record.lookID),
                                                     request: record.renderRequest, edits: record.edits) else { return nil }
            return LookRenderer.context.jpegRepresentation(of: CIImage(cgImage: image),
                                                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                           options: [:])
        }.value
        guard let data else { return false }
        return await Self.addToPhotos(taken: record.capturedAt) { $0.addResource(with: .photo, data: data, options: nil) }
    }

    /// Photos runs the change on a queue of its own, so nothing here may belong to the main thread:
    /// a change written inside a main-thread method is checked for that as it runs, and stops the app.
    private nonisolated static func addToPhotos(taken: Date, _ fill: @escaping @Sendable (PHAssetCreationRequest) -> Void) async -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = taken
                fill(request)
            }
            return true
        } catch {
            return false
        }
    }
}

/// Renders thumbnails one at a time, off the main thread, so opening a full drawer stays responsive.
private actor Thumbnailer {
    private let renderer = LookRenderer()

    /// `from` is the size the look is laid on at before the picture is brought down to `longEdge`. A look's
    /// grain and blur are a certain size on the picture: laid straight onto a small one they came out coarse
    /// and harsh, and the same print looked like a different photograph small and large.
    /// The original last developed for the sliders, kept so each step of a drag only has to relight it.
    private var developedKept: (url: URL, edge: CGFloat, image: CGImage)?

    func render(record: PhotoRecord, originalAt url: URL, longEdge: CGFloat, from: CGFloat = 1800, keepDeveloped: Bool = false) async -> CGImage? {
        if !record.isVideo, longEdge < from {
            guard let big = await render(record: record, originalAt: url, longEdge: from) else { return nil }
            let small = LookRenderer.resize(CIImage(cgImage: big), longEdge: longEdge)
            return LookRenderer.context.createCGImage(small, from: small.extent.integral)
        }
        if record.isVideo {
            // A video already wears its look: show its first frame.
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: longEdge, height: longEdge)
            return try? await generator.image(at: .zero).image
        }
        // A cropped photo is developed larger, so the part that is kept still has detail.
        let needed = longEdge * CGFloat(record.edits?.zoom ?? 1) * (record.edits?.aspect == nil ? 1 : 1.4)
        let developed: CIImage
        if keepDeveloped, let kept = developedKept, kept.url == url, kept.edge == needed {
            developed = CIImage(cgImage: kept.image)
        } else {
            guard let fresh = try? renderer.develop(originalAt: url, longEdge: needed) else { return nil }
            developed = fresh
            if keepDeveloped, let image = LookRenderer.context.createCGImage(fresh, from: fresh.extent.integral) {
                developedKept = (url, needed, image)
            }
        }
        let original = LookRenderer.apply(record.edits, to: developed)
        let look = LookRegistry.look(id: record.lookID)
        let longest = max(original.extent.width, original.extent.height)
        let fit = longEdge / longest
        let picture = renderer.preview(frame: original, look: look,
                                       lcdSize: CGSize(width: original.extent.width * fit, height: original.extent.height * fit),
                                       request: record.renderRequest, live: false)
        return LookRenderer.context.createCGImage(picture, from: picture.extent.integral)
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
