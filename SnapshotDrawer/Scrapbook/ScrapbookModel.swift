import AVFoundation
import ImageIO
import Photos
import SwiftUI

/// Drawer filters follow the camera that captured each original, even if
/// the print has been re-edited or its camera has left the bag.
struct DrawerCameraFilter: Identifiable, Equatable {
    let id: String
    let name: String
    let label: String
    let count: Int

    static func make(from records: [PhotoRecord]) -> [Self] {
        var counts: [String:Int] = [:]
        var names: [String:String] = [:]
        var handmade: [String] = []
        for record in records {
            let id = record.cameraID
            counts[id, default: 0] += 1
            // A valid recipe can come from any print of the same revision.
            if id.hasPrefix("workshop."), names[id] == nil, let recipe = record.handmade {
                names[id] = recipe.name.trimmingCharacters(in: .whitespacesAndNewlines)
                handmade.append(id)
            }
        }
        let builtIn = CameraCatalog.all.compactMap { camera -> Self? in
            guard let count = counts[camera.id] else { return nil }
            let short = camera.name.split(separator: " ").first.map(String.init) ?? camera.name
            return Self(id: camera.id, name: camera.name, label: short.uppercased(), count: count)
        }
        var reserved = Set(builtIn.map(\.label) + ["ALL", "STARRED"])
        var duplicates = Set<String>()
        for name in names.values where !reserved.insert(name.uppercased()).inserted {
            duplicates.insert(name.uppercased())
        }
        return builtIn + handmade.compactMap { id in
            guard var name = names[id], let count = counts[id] else { return nil }
            if duplicates.contains(name.uppercased()) {
                // Start with the same short ID shown in Workshop's Saved list.
                let revision = id.dropFirst("workshop.".count)
                for length in 6...revision.count {
                    let candidate = name + " · " + revision.prefix(length)
                    if reserved.insert(candidate.uppercased()).inserted {
                        name = candidate
                        break
                    }
                }
            }
            return Self(id: id, name: name, label: name.uppercased(), count: count)
        }
    }
}

/// One immutable view of the drawer for layout, filtering and selection.
final class DrawerLayout {
    struct Key: Equatable {
        let camera: String?
        let starred: Bool
        let calendar: Calendar
        let today: Date
    }

    let key: Key
    let days: [(day: Date, title: String, records: [PhotoRecord])]
    let order: [UUID]
    let positions: [UUID: Int]
    let starCount: Int
    let videoCount: Int
    let visible: [PhotoRecord]

    init(records: [PhotoRecord], key: Key) {
        self.key = key
        let calendar = key.calendar
        let yesterday = calendar.date(byAdding: .day, value: -1, to: key.today)
        starCount = records.count { $0.starred == true }
        videoCount = records.count { $0.isVideo }
        let shown = records.filter { (key.camera == nil || $0.cameraID == key.camera) && (!key.starred || $0.starred == true) }
        let grouped = Dictionary(grouping: shown) { calendar.startOfDay(for: $0.capturedAt) }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()
            .locale(calendar.locale ?? .current)
        style.timeZone = calendar.timeZone
        style.calendar = calendar
        days = grouped.keys.sorted(by: >).map { day in
            let title = day == key.today ? "TODAY" : day == yesterday ? "YESTERDAY" : day.formatted(style).uppercased()
            return (day, title, grouped[day] ?? [])
        }
        visible = days.flatMap(\.records)
        order = visible.map(\.id)
        positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
    }
}

/// The prints the viewer is going through, in order. Worked out once and kept until the drawer changes, because
/// the viewer asks on every frame of a push. The same pile is the same object.
final class PrintPile: Sendable {
    let records: [PhotoRecord]
    let positions: [UUID: Int]

    init(_ records: [PhotoRecord]) {
        self.records = records
        positions = Dictionary(records.enumerated().map { ($0.element.id, $0.offset) }) { first, _ in first }
    }

    func record(_ id: UUID) -> PhotoRecord? { positions[id].map { records[$0] } }
}

/// What the photo drawer knows: the pictures and videos, their rendered images, and which have just arrived.
@MainActor @Observable final class ScrapbookModel {
    var storageError: String?
    /// The picture as the print shows it, the picture as the phone saw it, or the whole print on its paper.
    enum CopyKind { case finished, original, paper }
    private(set) var saving: [UUID: CopyKind] = [:]
    private(set) var records: [PhotoRecord] = [] {
        didSet {
            cachedLayout = nil
            cachedPile = nil
        }
    }
    @ObservationIgnored private var cachedPile: (camera: String?, starred: Bool, pile: PrintPile)?

    func pile(camera: String?, starred: Bool) -> PrintPile {
        // Read even when the pile is kept, so that the viewer hears of every change.
        let snapshot = records
        if let cachedPile, cachedPile.camera == camera, cachedPile.starred == starred { return cachedPile.pile }
        let everything = camera == nil && !starred
        let pile = PrintPile(everything ? snapshot : snapshot.filter {
            (camera == nil || $0.cameraID == camera) && (!starred || $0.starred == true)
        })
        cachedPile = (camera, starred, pile)
        return pile
    }

    @ObservationIgnored private var cachedLayout: DrawerLayout?

    func layout(camera: String?, starred: Bool, calendar: Calendar, now: Date) -> DrawerLayout {
        // Read even on a cache hit so SwiftUI observes edits, including same-ID replacements.
        let snapshot = records
        let key = DrawerLayout.Key(camera: camera, starred: starred, calendar: calendar, today: calendar.startOfDay(for: now))
        if let cachedLayout, cachedLayout.key == key { return cachedLayout }
        let layout = DrawerLayout(records: snapshot, key: key)
        cachedLayout = layout
        return layout
    }
    private(set) var cameraFilters: [DrawerCameraFilter] = []

    /// The print the viewer is showing, and after it closes, the one it showed last. The drawer goes back to it.
    var lastViewed: PhotoRecord.ID?

    /// What can be undone at the bench, print by print, for as long as the drawer is open.
    private(set) var histories: [UUID: EditHistory] = [:]

    /// Bigger renders for viewing one picture at a time.
    private(set) var large: [UUID: (key: String, image: CGImage)] = [:]
    /// Those prints, the longest unseen first.
    @ObservationIgnored private var recent: [UUID] = []
    private static let largeKept = 5
    /// Nothing is drawn ahead for a while after the phone has said it is short of memory.
    @ObservationIgnored private var shortOfMemoryUntil: ContinuousClock.Instant?
    @ObservationIgnored var memoryRest = Duration.seconds(60)
    private var hasRoomToPrepare: Bool { shortOfMemoryUntil.map { ContinuousClock.now >= $0 } ?? true }
    @ObservationIgnored private var redraws: [String: Task<Void, Never>] = [:]
    /// Prints being drawn large for the first time, and who is waiting for each.
    private struct FirstRender {
        let id = UUID()
        let task: Task<Void, Never>
        var waiting: Set<UUID> = []
    }
    @ObservationIgnored private var firsts: [String: FirstRender] = [:]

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
    private var whole: (source: CropSource, image: CGImage)?

    /// The print in hand as it will be with the light the sliders are at now: the real print, drawn smaller
    /// so it keeps up with the finger. Never a guess at it, which jumped when the real one arrived.
    private(set) var trying: (id: UUID, edits: Edits, image: CGImage)?
    private var wanted: (id: UUID, edits: Edits)?
    private var tryingBusy = false
    private var trialRevision = 0
    private var trialSession = 0

    func tryOut(_ id: UUID, edits: Edits) {
        trialRevision &+= 1
        wanted = (id, edits)
        guard !tryingBusy else { return }
        tryingBusy = true
        Task {
            // Only ever the newest: whatever the finger passed through while one was being drawn is skipped.
            while let next = wanted {
                wanted = nil
                let session = trialSession
                guard var record = records.first(where: { $0.id == next.id }), !record.isVideo else { continue }
                let base = record
                record.edits = next.edits
                let url = await library.originalURL(for: record)
                if let image = await bench.render(record: record, originalAt: url, longEdge: 1000, from: 1000, keepDeveloped: true),
                   session == trialSession, wanted == nil || wanted?.id == next.id, stillShows(base) {
                    // Show progress during continuous dragging. The next pass
                    // draws the newest position, skipping intermediate requests.
                    trying = (next.id, next.edits, image)
                }
            }
            tryingBusy = false
        }
    }
    func stopTrying() {
        trialSession &+= 1
        trialRevision &+= 1
        wanted = nil
        trying = nil
    }

    /// The picture a camera's settings are tried on: the newest photo in the drawer, uncropped and unedited.
    var testPicture: PhotoRecord? {
        records.first { !$0.isVideo }
    }

    /// Recovery can restore flash and exposure details without changing the
    /// photo's identity. Captions and drawer edits don't affect a bag sample.
    struct SampleSource: Equatable {
        let id: UUID
        let flash: Bool
        let fill: Bool

        init(_ record: PhotoRecord) {
            id = record.id
            flash = record.flashFired
            fill = record.shouldBalanceBacklight
        }
    }

    var sampleSource: SampleSource? { testPicture.map(SampleSource.init) }

    /// The test picture as a camera takes it with these settings, drawn as the rulers move. Only ever the newest.
    private var tuning: (source: SampleSource, camera: String, image: CGImage)?
    private(set) var unavailablePreview: String?
    private var tuningWanted: (sample: PhotoRecord, key: String)?
    @ObservationIgnored private var tuningTask: Task<Void, Never>?
    private var tuningRevision = 0
    // Develop only cameras someone opens. Keep recent comparisons and
    // returns to a camera fast, with the same budget for three or twenty.
    @ObservationIgnored private var tuned = ThumbnailMemory(byteLimit: 12 * 1024 * 1024)
    private var tunedOn: SampleSource?

    func tune(_ camera: String, edits: Edits, comparisonChanged: Bool = false) {
        // Keep the last picture visible but reject an in-flight comparison
        // once the finger lifts, even if the new draft needs a fresh render.
        if comparisonChanged { tuningRevision &+= 1 }
        unavailablePreview = nil
        guard let picture = testPicture else { forgetTuning(); return }
        let source = SampleSource(picture)
        if tunedOn != source {
            tuned = ThumbnailMemory(byteLimit: tuned.byteLimit)
            tunedOn = source
        }
        let sample = Self.testRecord(from: picture, camera: camera, edits: edits)
        let key = PrintCache.key(sample)
        if let cached = tuned.image(for: key) {
            tuningRevision &+= 1
            tuningWanted = nil
            tuning = (source, camera, cached)
            return
        }
        tuningWanted = (sample, key)
        guard tuningTask == nil else { return }
        tuningTask = Task {
            while !Task.isCancelled, let next = tuningWanted {
                tuningWanted = nil
                let revision = tuningRevision
                let source = SampleSource(next.sample)
                let id = next.sample.lookID
                let image = await drawTestPrint(next.sample)
                guard !Task.isCancelled, revision == tuningRevision, sampleSource == source,
                      tuningWanted == nil || tuningWanted?.sample.lookID == id else { continue }
                if let image {
                    // In-between positions during a drag can be displayed
                    // without evicting the last settled comparison.
                    if tuningWanted == nil, tunedOn == source { tuned.keep(image, for: next.key) }
                    tuning = (source, id, image)
                } else if tuningWanted == nil {
                    tuning = nil
                    unavailablePreview = id
                }
            }
            // A dismissed tuner can already have a replacement.
            if !Task.isCancelled { tuningTask = nil }
        }
    }

    func tuningImage(for camera: String) -> CGImage? {
        guard let tuning, tuning.source == sampleSource, tuning.camera == camera else { return nil }
        return tuning.image
    }

    func clearTuningDraft() {
        tuningRevision &+= 1
        tuningTask?.cancel()
        tuningTask = nil
        tuningWanted = nil
        tuning = nil
        unavailablePreview = nil
    }

    func forgetTuning() {
        clearTuningDraft()
        tuned = ThumbnailMemory(byteLimit: tuned.byteLimit)
        tunedOn = nil
        Task { [bench] in await bench.discardDeveloped() }
    }

    /// A print as a camera would have taken it, with only that camera's light settings: no crop, no date.
    func testPrint(from picture: PhotoRecord, camera: String, edits: Edits) async -> CGImage? {
        guard !picture.isVideo, !Task.isCancelled else { return nil }
        return await drawTestPrint(Self.testRecord(from: picture, camera: camera, edits: edits))
    }

    private static func testRecord(from picture: PhotoRecord, camera: String, edits: Edits) -> PhotoRecord {
        var sample = picture
        sample.lookID = camera
        sample.edits = edits.light.isUntouched ? nil : edits.light
        sample.dateStampOn = false
        sample.finish = nil
        return sample
    }

    private func drawTestPrint(_ sample: PhotoRecord) async -> CGImage? {
        let url = await library.originalURL(for: sample)
        return await bench.render(record: sample, originalAt: url, longEdge: 1000, from: 1000, keepDeveloped: true)
    }

    /// A pan can reuse the previous full frame. A turn or a new look cannot.
    /// Compare values directly here because this runs while a finger moves.
    private struct CropSource: Equatable {
        let original: SampleSource
        let look: String
        let light: Edits
        let turns: Int

        init(_ record: PhotoRecord) {
            original = SampleSource(record)
            look = record.lookID
            light = record.edits?.light ?? Edits()
            turns = record.edits?.quarterTurns ?? 0
        }
    }

    func wholeImage(for record: PhotoRecord) -> CGImage? {
        guard let whole, whole.source == CropSource(record) else { return nil }
        return whole.image
    }

    func loadWhole(for record: PhotoRecord) async {
        guard !record.isVideo, let size = pictureSizes[record.id], size.width > 0, size.height > 0 else { return }
        let source = CropSource(record)
        guard whole?.source != source else { return }
        var uncropped = record
        var edits = record.edits ?? Edits()
        edits.showFullFrame(of: size)
        uncropped.edits = edits
        // The date belongs to the corner of the finished crop; left on here it would wander through the frame.
        uncropped.dateStampOn = false
        let url = await library.originalURL(for: record)
        guard let image = await thumbnailer.render(record: uncropped, originalAt: url, longEdge: 1800),
              !Task.isCancelled, stillShows(record) else { return }
        whole = (source, image)
    }
    /// Pictures taken since the drawer was last looked at. They arrive with a flourish.
    private(set) var fresh: Set<UUID> = []
    /// The one new picture that came in by itself, if that is what happened.
    private var lone: UUID?

    private(set) var tidyMoments: [TidyMoment] = []
    private(set) var tidyRejects: [UUID] = []
    private(set) var tidyFaults: [UUID: TidyFault] = [:]

    /// Tidy analyses originals. Captions, numbering and visual edits leave the input unchanged.
    struct TidyCandidate: Equatable {
        let id: UUID
        let capturedAt: Date
    }
    var tidyCandidates: [TidyCandidate] {
        records.compactMap { $0.canTidy ? TidyCandidate(id: $0.id, capturedAt: $0.capturedAt) : nil }
    }

    /// Runs only while the drawer is on screen. A cancelled pass can resume from its cache.
    func tidy() async {
        let candidates = tidyCandidates
        let snapshot = records
        let engine = TidyEngine(directory: await library.tidyDirectory())
        let result = await engine.results(for: snapshot, library: library)
        guard !Task.isCancelled, candidates == tidyCandidates else { return }
        let eligible = Set(candidates.map(\.id))
        tidyMoments = result.moments.compactMap { $0.eligible(in: eligible) }
        let inMoments = Set(tidyMoments.flatMap { $0.prints.map(\.id) })
        tidyFaults = result.faults
        tidyRejects = result.rejects.filter { eligible.contains($0) && !inMoments.contains($0) }
    }

    let sharePrinter: PhotoStripPrinter
    let library: PhotoLibrary
    private let defaults: UserDefaults
    private let renderer = LookRenderer()
    private let thumbnailer = Thumbnailer()
    /// What is being changed under a finger is drawn on its own, never behind a drawer full of prints waiting
    /// for their pictures: on a full drawer a ruler's picture, or a camera's in the bag, came seconds late.
    private let bench = Thumbnailer()
    private static let seenKey = "drawerLastSeen"

    /// Pictures on their way in from Photos. The app keeps these, so they carry on when the drawer closes.
    let imports: DrawerImports

    init(library: PhotoLibrary, defaults: UserDefaults = .shelf, imports: DrawerImports = DrawerImports()) {
        self.imports = imports
        sharePrinter = PhotoStripPrinter(library: library)
        self.library = library
        self.defaults = defaults
    }

    func reload() async {
        guard let (all, asOf) = try? await library.drawerSnapshot() else {
            loadState = .unavailable
            return
        }
        // One that was taken away before it had arrived is not still on its way.
        fresh.formIntersection(all.map(\.id))
        let lastSeen = defaults.object(forKey: Self.seenKey) as? Date
        // Anything newer than the last look is fresh. The very first time, nothing is: a full drawer should not all rain down.
        if lastSeen == nil, !all.isEmpty, all.count <= 12 {
            // The drawer's first ever opening, after the first few pictures: they arrive like any others.
            // (A drawer already full the first time, as after an update, does not all rain down.)
            lone = all.count == 1 ? all[0].id : nil
            fresh.formUnion(all.map(\.id))
        }
        if let lastSeen {
            let arrived = all.filter {
                let arrival = $0.arrivedAt ?? $0.capturedAt
                return arrival > lastSeen && arrival <= asOf
            }.map(\.id)
            // A lone arrival is decided here, when it arrives: exactly one new picture and none still landing.
            // Counting later would mistake the last of a batch, as the others settle, for a picture on its own.
            // Several pictures brought in together are never alone, though they land one at a time.
            let alone = fresh.isEmpty && arrived.count == 1 && !imports.cameWithOthers(arrived[0])
            lone = alone ? arrived[0] : (arrived.isEmpty ? lone : nil)
            fresh.formUnion(arrived)
        }
        records = all
        cameraFilters = DrawerCameraFilter.make(from: all)
        // A newly starred or kept print leaves Tidy immediately, even during a long rescan.
        if !tidyMoments.isEmpty || !tidyRejects.isEmpty {
            let eligible = Set(tidyCandidates.map(\.id))
            tidyMoments = tidyMoments.compactMap { $0.eligible(in: eligible) }
            tidyRejects.removeAll { !eligible.contains($0) }
        }
        if !all.isEmpty { defaults.set(true, forKey: "printsSeen") }
        loadState = .ready
        defaults.set(asOf, forKey: Self.seenKey)
    }

    /// When exactly one picture is new, it gets a grander entrance: out of a slot, full size, on its own.
    var soloArrival: PhotoRecord? {
        guard let id = lone, fresh.contains(id), fresh.count == 1 else { return nil }
        return records.first { $0.id == id }
    }

    /// Called once a fresh picture has finished arriving, so it settles in with the rest.
    func settled(_ id: UUID) { fresh.remove(id) }

    /// Prints already in the drawer drop onto the desk as new ones do, each when it comes into view.
    func deal(_ ids: Set<UUID>) { fresh.formUnion(ids.intersection(records.map(\.id))) }

    /// Whether to bring up keeping a second copy of the drawer. Never while prints are still arriving, and
    /// not for one or two, unless there is a backup from another phone to bring back.
    enum ProtectionOffer: Equatable { case wait, onlyToRestore, now }
    var protectionOffer: ProtectionOffer {
        guard loadState == .ready, fresh.isEmpty, imports.printing == nil, imports.news == nil else { return .wait }
        return records.count >= 5 ? .now : .onlyToRestore
    }

    /// On a memory warning keep only what the open print needs, including an active comparison.
    func releasePreviews(keeping visible: UUID?) {
        shortOfMemoryUntil = ContinuousClock.now + memoryRest
        large = large.filter { $0.key == visible }
        recent.removeAll { $0 != visible }
        if comparison?.key.original.id != visible { comparison = nil }
        sharp = nil
        lookPreviews = lookPreviews.filter { $0.key == visible }
        previewStates = previewStates.filter { $0.key == visible }
        if whole?.source.original.id != visible { whole = nil }
        tuned = ThumbnailMemory(byteLimit: tuned.byteLimit)
        tunedOn = nil
        Task { [bench, thumbnailer] in
            await bench.discardDeveloped()
            await thumbnailer.discardDeveloped()
        }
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
        return current.edits == record.edits && current.lookID == record.lookID
            && current.flashFired == record.flashFired && current.dateStampOn == record.dateStampOn
            && current.shouldBalanceBacklight == record.shouldBalanceBacklight
            && (!record.dateStampOn || current.capturedAt == record.capturedAt)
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

    /// The print in hand as the phone saw it, with no camera's look and its light as it was, in the same crop
    /// as the print, so that only the treatment changes when the two are compared.
    private var comparison: (key: ComparisonKey, image: CGImage)?
    /// The print last asked about. An earlier one may take longer to draw, and must not take its place.
    @ObservationIgnored private var comparisonWanted: UUID?

    private struct ComparisonKey: Equatable {
        let original: SampleSource
        let look: String
        let framing: Edits
        /// Width over height of the print, whose camera may have trimmed it further.
        let shape: Double

        init?(_ record: PhotoRecord, print: CGImage?) {
            guard let print, print.height > 0 else { return nil }
            original = SampleSource(record)
            look = record.lookID
            framing = (record.edits ?? Edits()).framing
            shape = Double(print.width) / Double(print.height)
        }
    }

    func asShot(for record: PhotoRecord) -> CGImage? {
        guard let comparison, comparison.key == ComparisonKey(record, print: shareImage(for: record)) else { return nil }
        return comparison.image
    }

    func loadAsShot(for record: PhotoRecord) async {
        guard !record.isVideo else { return }
        comparisonWanted = record.id
        // The finished print says what shape to match.
        await loadLarge(for: record)
        guard !Task.isCancelled, comparisonWanted == record.id, let key = ComparisonKey(record, print: shareImage(for: record)), comparison?.key != key else { return }
        let url = await library.originalURL(for: record)
        let renderer = renderer
        let drawn = await Task.detached(priority: .userInitiated) {
            try? renderer.asShot(record, originalAt: url, shape: key.shape, longEdge: 1800)
        }.value
        guard !Task.isCancelled, comparisonWanted == record.id, let drawn, stillShows(record) else { return }
        comparison = (key, drawn)
    }

    /// The one print being looked at closely, at the size it would be saved.
    private var sharp: (key: String, image: CGImage)?

    func sharpImage(for record: PhotoRecord) -> CGImage? {
        guard let sharp, sharp.key == PrintCache.key(record) else { return nil }
        return sharp.image
    }

    func loadSharp(for record: PhotoRecord) async {
        let key = PrintCache.key(record)
        guard !record.isVideo, sharp?.key != key else { return }
        let url = await library.originalURL(for: record)
        guard !Task.isCancelled else { return }
        let renderer = renderer
        let drawn = await Task.detached(priority: .userInitiated) { try? renderer.print(of: record, originalAt: url) }.value
        guard !Task.isCancelled, let drawn, stillShows(record) else { return }
        sharp = (key, drawn)
    }

    func dropSharp() { sharp = nil }

    /// The photos to have ready: the next one the way the person is going, then the one behind.
    static func neighbours(of id: UUID, heading: Int, in records: [PhotoRecord]) -> [PhotoRecord] {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return [] }
        let way = heading < 0 ? -1 : 1
        return [index + way, index - way].filter { records.indices.contains($0) }.map { records[$0] }.filter { !$0.isVideo }
    }

    /// Draws the prints either side while the one in hand is being looked at. Cancelled when it is put down.
    func prepare(around id: UUID, heading: Int, in records: [PhotoRecord]) async {
        for record in Self.neighbours(of: id, heading: heading, in: records) {
            guard hasRoomToPrepare, !Task.isCancelled else { return }
            await loadLarge(for: record)
        }
    }

    private func seen(_ id: UUID) {
        recent.removeAll { $0 == id }
        recent.append(id)
    }

    func loadLarge(for record: PhotoRecord) async {
        guard !record.isVideo, !Task.isCancelled, stillShows(record) else { return }
        if large[record.id] != nil { seen(record.id) }
        guard let previous = large[record.id] else {
            await loadFirst(record)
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

    /// A print being got ready when it is swiped to goes on being drawn, and the page waits for that. One that
    /// nobody wants any more is stopped, so a fast swipe still leaves nothing behind it.
    private func loadFirst(_ record: PhotoRecord) async {
        let key = PrintCache.key(record), me = UUID()
        if firsts[key] == nil {
            firsts[key] = FirstRender(task: Task {
                await developLarge(record)
                // One stopped early has been taken off the list already, and another may have its place.
                if !Task.isCancelled { firsts[key] = nil }
            })
        }
        firsts[key]?.waiting.insert(me)
        guard let task = firsts[key]?.task else { return }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor in await self.stopWaiting(me, for: key) }
        }
    }

    private func stopWaiting(_ who: UUID, for key: String) async {
        guard let render = firsts[key], render.waiting.contains(who) else { return }
        firsts[key]?.waiting.remove(who)
        // The page just turned to may be about to ask for this very print.
        try? await Task.sleep(for: .milliseconds(60))
        guard let now = firsts[key], now.id == render.id, now.waiting.isEmpty else { return }
        firsts[key] = nil
        now.task.cancel()
    }

    /// Which first drawing of a print is under way, if one is.
    func firstRender(of record: PhotoRecord) -> UUID? { firsts[PrintCache.key(record)]?.id }

    private func developLarge(_ record: PhotoRecord) async {
        guard !Task.isCancelled, stillShows(record) else { return }
        let url = await library.originalURL(for: record)
        let drawn = await thumbnailer.render(record: record, originalAt: url, longEdge: 1800)
        // Only the print in hand and its neighbours are kept at this size; a long look through the drawer must not fill the phone.
        guard !Task.isCancelled, stillShows(record) else { return }
        large[record.id] = drawn.map { (PrintCache.key(record), $0) }
        guard drawn != nil else { return }
        seen(record.id)
        while recent.count > Self.largeKept, let oldest = recent.first(where: { $0 != lastViewed }) {
            recent.removeAll { $0 == oldest }
            large[oldest] = nil
        }
    }

    /// Takes back the last thing done to this print at the bench.
    func undo(_ id: UUID) async { await retrace(id, "Undid") { $0.undo(from: $1) } }
    /// Does again what was just undone.
    func redo(_ id: UUID) async { await retrace(id, "Redid") { $0.redo(from: $1) } }

    private func retrace(_ id: UUID, _ word: String, _ move: (inout EditHistory, PrintSettings) -> EditHistory.Step?) async {
        guard let record = records.first(where: { $0.id == id }), let before = histories[id] else { return }
        var history = before
        let step = move(&history, PrintSettings(record))
        histories[id] = history
        guard let step else { return }
        stopTrying()
        guard await change(id, { step.settings.apply(to: &$0) }) else {
            histories[id] = before
            return
        }
        UIAccessibility.post(notification: .announcement, argument: "\(word) \(step.name)")
    }

    /// Changes a photo's look or edits, saves it, and has its pictures redrawn. A change with a name can be undone.
    @discardableResult func change(_ id: UUID, as name: String? = nil, _ change: (inout PhotoRecord) -> Void) async -> Bool {
        guard let index = records.firstIndex(where: { $0.id == id }), !records[index].isVideo else { return false }
        var record = records[index]
        let before = record
        change(&record)
        if record.edits?.isUntouched == true { record.edits = nil }
        var step: EditHistory.Step?
        let earlier = histories[id]
        if let name, PrintSettings(record) != PrintSettings(before) {
            let made = EditHistory.Step(name: name, settings: PrintSettings(before))
            histories[id, default: EditHistory()].add(made)
            step = made
        }
        let revision = trialRevision
        // Kept here at once, so a second change made while this one is being saved starts from it and not from the old print.
        records[index] = record
        do {
            try await library.update(record, from: before)
        } catch {
            if revision == trialRevision { stopTrying() }
            if let step { histories[id]?.forget(step.id, restoring: earlier) }
            storageError = "Couldn’t save the change to this print."
            await reload()
            return false
        }
        // A change of paper alone leaves the picture as it is: nothing to redraw.
        if record.edits == before.edits, record.lookID == before.lookID, record.dateStampOn == before.dateStampOn {
            if record == before, revision == trialRevision { stopTrying() }
            await reload()
            return true
        }
        if large[id] != nil { await loadLarge(for: record) }
        // The real print is here: the quick one steps aside, unless the sliders have moved on since.
        if revision == trialRevision, stillShows(record) { stopTrying() }
        // A crop or a change of light changes every look's preview; a change of look alone does not.
        // They stay on the mat until their replacements are drawn: blanking them made every one flicker grey.
        await reload()
        return true
    }

    /// Writes on a print. Works for videos too, and redraws nothing.
    func write(_ caption: String, on id: UUID) async {
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        await changeCaption(on: id) { $0.caption = trimmed.isEmpty ? nil : String(trimmed.prefix(60)) }
    }

    func toggleCaption(on id: UUID) async {
        await changeCaption(on: id) { $0.captionHidden = $0.showsCaption }
    }

    private func changeCaption(on id: UUID, _ change: (inout PhotoRecord) -> Void) async {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let before = records[index]
        var record = before
        change(&record)
        guard before != record else { return }
        records[index] = record
        do {
            try await library.update(record, from: before)
        } catch {
            storageError = "Couldn’t save the caption on this print."
        }
        await reload()
    }

    /// Draws one photo as each of the cameras would have taken it, one at a time.
    func loadLookPreviews(for record: PhotoRecord, choices: LookChoices = LookChoices()) async {
        guard !record.isVideo, !Task.isCancelled else { return }
        let url = await library.originalURL(for: record)
        // A test print shows the whole picture: where it is trimmed, and how close, are left out. So moving
        // the picture about in its frame redraws none of them; only light and turning do.
        var plain = record.edits ?? Edits()
        plain.aspect = nil; plain.zoom = 1; plain.centreX = 0.5; plain.centreY = 0.5
        if lookPreviews.count > 3 {
            lookPreviews = lookPreviews.filter { $0.key == record.id }
            previewStates = previewStates.filter { $0.key == record.id }
        }
        var drawn: [String: (CGImage, String)] = [:]
        for camera in Self.looks(for: record, choices: choices) {
            guard !Task.isCancelled else { return }
            var asThisCamera = record
            asThisCamera.lookID = camera.id
            // Use the same ruler position as tapping this sample. A disabled
            // flare, for example, says nothing about the grain of another film.
            plain.effect = choices.effect(for: camera.id, on: record)
            asThisCamera.edits = plain
            let state = PrintCache.key(asThisCamera)
            guard previewStates[record.id]?[camera.id] != state else { continue }
            guard let image = await thumbnailer.render(record: asThisCamera, originalAt: url,
                                                       longEdge: 240, from: 900, keepDeveloped: true) else { continue }
            // The picture has been changed again since this one was begun: leave it for the newer run.
            guard !Task.isCancelled, stillShows(record) else { return }
            if lookPreviews[record.id]?[camera.id] == nil {
                // Fill empty slots immediately, even after an interrupted first pass.
                lookPreviews[record.id, default: [:]][camera.id] = image
                previewStates[record.id, default: [:]][camera.id] = state
            } else {
                drawn[camera.id] = (image, state)
            }
        }
        // Redrawn ones change together, in one soft fade, not one after another.
        guard !drawn.isEmpty, !Task.isCancelled, stillShows(record) else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            for (id, (image, state)) in drawn {
                lookPreviews[record.id, default: [:]][id] = image
                previewStates[record.id, default: [:]][id] = state
            }
        }
    }

    struct ImportCamera: Sendable {
        let id: String
        let edits: Edits?

        let workshopData: Data?
        @MainActor init(_ id: String, settings: CameraDefaults = .shared, workshopData: Data? = nil) {
            self.workshopData = workshopData
            self.id = id
            edits = settings.starting(id, with: nil)
        }
    }

    /// Prints a picture from somewhere else as the given camera would have taken it. It keeps the day it was
    /// really taken, where the file says, so it lands among that day's prints.
    @discardableResult func bringIn(_ data: Data, fileExtension: String, camera: ImportCamera) async -> PhotoRecord? {
        let record = await Self.add(data, fileExtension: fileExtension, camera: camera, to: library)
        if record != nil { await reload() }
        return record
    }

    fileprivate static func add(_ data: Data, fileExtension: String, camera: ImportCamera, to library: PhotoLibrary) async -> PhotoRecord? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let coordinate = PrintLocation.shared.authorized ? Self.coordinate(source) : nil
        let record = try? await library.add(original: data, fileExtension: fileExtension.lowercased(), capturedAt: Self.dateTaken(source) ?? .now,
                                            cameraID: camera.id, flashFired: false, dateStampOn: false,
                                            edits: camera.edits, coordinate: coordinate, workshopData: camera.workshopData, imported: true)
        if let record {
            Task(priority: .utility) {
                try? await library.numberPrint(record.id)
            }
        }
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
    func remember(_ id: UUID, lookup: @MainActor (Double, Double) async -> String? = PrintMemory.place) async {
        guard let record = records.first(where: { $0.id == id }), !record.isVideo, !Task.isCancelled else { return }
        let input = PrintMemory.Input(record)
        if record.memoryComplete == true {
            // Vision and the title may already be done, including on older
            // prints flipped while location access was off. Retry just the name.
            guard record.placeName == nil, let lat = record.latitude, let lon = record.longitude,
                  let place = await lookup(lat, lon), !Task.isCancelled else { return }
            try? await library.addFacts(id) { current in
                guard current.placeName == nil, PrintMemory.Input(current) == input else { return }
                current.placeName = place
            }
            await reload()
            return
        }
        let url = await library.originalURL(for: record)
        guard !Task.isCancelled else { return }
        let inspection = Task.detached(priority: .utility) { PrintMemory.inspect(url) }
        guard let found = await inspection.value, !Task.isCancelled else { return }
        var place = record.placeName
        #if DEBUG
        if let fake = UserDefaults.standard.string(forKey: "fakePlace"), !fake.isEmpty { place = fake }
        #endif
        var resolvedPlace = false
        if place == nil, let lat = record.latitude, let lon = record.longitude {
            place = await lookup(lat, lon)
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

    /// The looks a print can be given: the cameras in the bag, in their order there, and always the print's
    /// own, first, where that camera is not in the bag.
    static func looks(for record: PhotoRecord, choices: LookChoices = LookChoices(),
                      bag: [CameraSpec] = Finds.shared.carried) -> [CameraSpec] {
        // A handmade camera's recipe is on its own prints, and no other print can wear it.
        let carried = bag.filter { $0.workshopRevision == nil }
        let own = Set([record.cameraID, record.lookID, choices.startingLook(on: record)].compactMap { $0 })
        let standard = CameraCatalog.all.filter { own.contains($0.id) && !carried.contains($0) } + carried
        if let custom = record.handmadeSpec {return [custom] + standard}
        return standard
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
        } catch LibraryError.exportInProgress {
            storageError = "Wait for Photos to finish saving before tidying. Nothing was removed."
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
        } catch LibraryError.exportInProgress {
            storageError = "Wait for Photos to finish saving before deleting. Nothing was removed."
            return false
        } catch {
            storageError = "Couldn’t remove the selected prints. They’re still in the drawer."
            return false
        }
    }

    private func didRemove(_ removed: Set<UUID>) async {
        for id in removed {
            large[id] = nil
            recent.removeAll { $0 == id }
            histories[id] = nil
            if comparison?.key.original.id == id { comparison = nil }
            if sharp?.key.hasPrefix(id.uuidString) == true { sharp = nil }
            if lastViewed == id { lastViewed = nil }
            pictureSizes[id] = nil
            lookPreviews[id] = nil
            previewStates[id] = nil
            if whole?.source.original.id == id { whole = nil }
            if trying?.id == id || wanted?.id == id { stopTrying() }
            if tunedOn?.id == id || tuning?.source.id == id { forgetTuning() }
            fresh.remove(id)
        }
        if !removed.isEmpty {
            // These wait for whatever is being drawn. The viewer, turning to the next print, must not.
            Task { [bench, thumbnailer] in
                await thumbnailer.discardDeveloped()
                await bench.discardDeveloped()
            }
        }
        await reload()
        offerToPutBack(removed)
    }

    /// The prints just deleted, for as long as PUT BACK is on offer.
    struct PutBackOffer: Equatable {
        let changes: [DrawerChange]
        /// On their way back now, which takes a while for a drawer full.
        var working = false
        var label: String { label(short: false) }
        /// An upright phone has no room for the number after both words.
        func label(short: Bool) -> String {
            if working { return short ? "UNDOING…" : "PUTTING BACK…" }
            return changes.count == 1 ? "UNDO DELETE" : short ? "UNDO \(changes.count)" : "UNDO DELETE \(changes.count)"
        }
        var spoken: String { working ? "Putting back" : changes.count == 1 ? "Undo delete" : "Undo delete, \(changes.count) prints" }
    }
    private(set) var putBackOffer: PutBackOffer?
    @ObservationIgnored var putBackTime = Duration.seconds(8)

    /// Looking up what can come back reads every receipt in Recently Deleted. The viewer is waiting to turn
    /// to the next print, so a delete never waits for this.
    @ObservationIgnored private(set) var offering: Task<Void, Never>?

    private func offerToPutBack(_ removed: Set<UUID>) {
        guard !removed.isEmpty else { return }
        offering?.cancel()
        offering = Task { await findPutBack(removed) }
    }

    private func findPutBack(_ removed: Set<UUID>) async {
        // Only what Recently Deleted really holds: a print whose original had already gone cannot come back.
        let kept = (try? await library.recentlyDeleted()) ?? []
        // Only the latest delete is on offer.
        guard !Task.isCancelled else { return }
        let changes = kept.filter { removed.contains($0.id) }.map(\.change)
        guard !changes.isEmpty else { putBackOffer = nil; return }
        let offer = PutBackOffer(changes: changes)
        putBackOffer = offer
        UIAccessibility.post(notification: .announcement, argument: "Deleted. You can put it back.")
        // Finding a button by ear takes longer than seeing it.
        let time = UIAccessibility.isVoiceOverRunning ? max(putBackTime, .seconds(30)) : putBackTime
        Task { [weak self] in
            try? await Task.sleep(for: time)
            if self?.putBackOffer == offer { self?.putBackOffer = nil }
        }
    }

    /// Another print is being opened. The offer would lie on that one as if it were about it.
    func dropPutBackOffer() {
        guard putBackOffer?.working != true else { return }
        offering?.cancel()
        putBackOffer = nil
    }

    /// Undoes the last delete. The prints come back from Recently Deleted with their writing, edits and stars.
    @discardableResult func putBackDeleted() async -> Bool {
        guard var offer = putBackOffer, !offer.working else { return false }
        offer.working = true
        let working = offer
        putBackOffer = working
        // Something else may have been deleted, and be on offer, by the time these are back.
        defer { if putBackOffer == working { putBackOffer = nil } }
        let ids = Set(offer.changes.map(\.id))
        // They drop back among the others. A lone one does not come out of the slot a second time.
        if let lone, ids.contains(lone) { self.lone = nil }
        fresh.formUnion(ids)
        do {
            try await library.resolveDeleted(offer.changes, permanently: false)
            await reload()
            return true
        } catch {
            await reload()
            fresh.formIntersection(records.map(\.id))
            storageError = "Couldn’t put that back. Look in Recently Deleted, under MORE."
            return false
        }
    }

    /// Keep permission failures separate from missing originals and failed Photos writes.
    /// `plain` saves the picture as the phone saw it, with no camera's look and no fixes: the safe copy.
    func saveToPhotos(_ record: PhotoRecord, plain: Bool = false) async -> PhotoSaveResult {
        await saveToPhotos(record, as: plain ? .original : .finished)
    }

    func saveToPhotos(_ record: PhotoRecord, as kind: CopyKind) async -> PhotoSaveResult {
        guard saving[record.id] == nil else { return .busy }
        saving[record.id] = kind
        defer { saving[record.id] = nil }
        do {
            return try await library.withExport(of: record.id) { [renderer] url in
                await Self.copyToPhotos(record, as: kind, url: url, renderer: renderer)
            }
        } catch LibraryError.exportInProgress {
            return .busy
        } catch {
            return .unreadable
        }
    }

    private nonisolated static func copyToPhotos(_ record: PhotoRecord, as kind: CopyKind, url: URL, renderer: LookRenderer) async -> PhotoSaveResult {
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else { return .noAccess }
        if record.isVideo {
            return await Self.addToPhotos(taken: record.capturedAt) { $0.addResource(with: .video, fileURL: url, options: nil) }
        }
        let data: Data?
        if kind == .paper {
            let picture = await Task.detached(priority: .userInitiated) { try? renderer.print(of: record, originalAt: url) }.value
            guard let picture else { return .unreadable }
            data = await PaperCopy.jpeg(of: record, picture: picture)
        } else {
            data = await Task.detached(priority: .userInitiated) { () -> Data? in
                if kind == .original {
                    guard let original = try? renderer.develop(originalAt: url) else { return nil }
                    // Imported originals can carry GPS and camera metadata. Export only the developed pixels.
                    return LookRenderer.context.jpegRepresentation(of: original.settingProperties([:]),
                                                                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [:])
                }
                return try? renderer.jpeg(of: record, originalAt: url)
            }.value
        }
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
    case saved, noAccess, unreadable, failed, busy

    var message: String {
        switch self {
        case .saved: "Saved to Photos."
        case .busy: "This item is already being saved to Photos."
        case .noAccess: "HandMeDown can’t add to Photos yet. Turn it on in Settings, then try again."
        case .unreadable: "Couldn’t open the original."
        case .failed: "Photos couldn’t save the copy. Try again."
        }
    }
}

/// A fold removes the drawer, but must not cancel a Photos write or forget its receipt.
@MainActor @Observable final class DrawerExports {
    let imports = DrawerImports()
    private(set) var batch: PhotoSaveBatch?
    private(set) var progress: String?
    /// Asked to stop, and finishing the one in hand.
    private(set) var stopping = false

    /// Ends the batch after the one in hand, whose copy cannot be called back. The rest can be saved with RETRY.
    func stop() {
        guard progress != nil, !stopping else { return }
        stopping = true
        progress = "Stopping…"
    }

    func clearIfFinished() {
        if progress == nil { batch = nil }
    }

    func drawerClosed() {
        // A partial save needs its retry list even if the user folds just after
        // completion. A successful, finished batch needn't reopen selection mode.
        if batch?.hasUnfinishedCopies == false { clearIfFinished() }
    }

    func start(_ chosen: [PhotoRecord], kind: PhotoSaveBatch.Kind,
               save: @escaping @MainActor (PhotoRecord, Bool) async -> PhotoSaveResult) {
        guard progress == nil, !chosen.isEmpty else { return }
        let ids = Set(chosen.map(\.id))
        var current = batch.flatMap { $0.selection == ids ? $0 : nil } ?? PhotoSaveBatch(selection: ids)
        current.begin(kind)
        let remaining = current.remaining
        let pending = chosen.filter { remaining.contains($0.id) }
        batch = current
        guard !pending.isEmpty else { return }
        let action = kind == .originals ? "Saving unfiltered copies" : "Saving"
        progress = "\(action) 1 of \(pending.count)…"
        Task {
            for (index, record) in pending.enumerated() {
                if stopping {
                    current.stop()
                    break
                }
                progress = "\(action) \(index + 1) of \(pending.count)…"
                let result = await save(record, kind == .originals)
                current.record(result, for: record.id, isVideo: record.isVideo)
                if result == .noAccess { break }
            }
            batch = current
            progress = nil
            stopping = false
            UIAccessibility.post(notification: .announcement, argument: current.message)
        }
    }
}

/// Pictures being brought in from Photos. Closing the drawer to take a picture must not stop them, lose
/// count of them, or hide that some never came.
@MainActor @Observable final class DrawerImports {
    /// How far the batch has got.
    struct Printing: Equatable {
        let number: Int
        let count: Int
        var message: String { count == 1 ? "Printing your picture…" : "Printing \(number) of \(count)…" }
    }
    private(set) var printing: Printing?

    /// What became of a batch.
    struct BroughtIn: Equatable {
        let count: Int
        var prints: Set<UUID> = []
        /// Batches before this one whose misses nobody has seen. Only their numbers: their prints have landed already.
        var earlierCount = 0
        var earlierMissed = 0
        var missed: Int { count - prints.count }

        /// Said, never passed over. A picture still in iCloud with no signal is the usual reason, not the only one.
        var trouble: String? {
            let lost = missed + earlierMissed, all = count + earlierCount
            return switch (lost, all) {
            case (0, _): nil
            case (_, 1): "Couldn’t get that picture. If it’s in iCloud, check your connection and try again."
            case (all, _): "Couldn’t get those pictures. If they’re in iCloud, check your connection and try again."
            default: "\(lost) of \(all) didn’t make it. If they’re in iCloud, check your connection and try those again."
            }
        }
    }
    /// A finished batch the drawer has not yet shown. It waits here if the drawer is closed.
    private(set) var news: BroughtIn?
    @ObservationIgnored private var last: BroughtIn?
    /// Whether the news has been in view long enough to notice. Kept apart from it, as it changes nothing on screen.
    @ObservationIgnored private var seen = false

    func newsSeen() { seen = true }
    func newsRead() { news = nil }

    /// Several pictures brought in together land one at a time, but none of them came alone.
    func cameWithOthers(_ id: UUID) -> Bool {
        if let printing { return printing.count > 1 }
        guard let last, last.count > 1 else { return false }
        return last.prints.contains(id)
    }

    /// Prints any number of pictures, holding only one of them in memory at a time.
    func start(count: Int, camera: ScrapbookModel.ImportCamera, library: PhotoLibrary,
               load: @escaping @MainActor (Int) async -> (data: Data, fileExtension: String)?) {
        guard printing == nil, count > 0 else { return }
        // Misses nobody has seen are told with this batch's. Once seen, they may be the very ones being tried again.
        let untold = seen || news?.trouble == nil ? nil : news
        news = nil
        seen = false
        printing = Printing(number: 1, count: count)
        Task {
            var batch = BroughtIn(count: count)
            if let untold {
                batch.earlierCount = untold.count + untold.earlierCount
                batch.earlierMissed = untold.missed + untold.earlierMissed
            }
            for index in 0..<count {
                printing = Printing(number: index + 1, count: count)
                // An open drawer hears of each print from the library. A closed one must not count them as seen.
                guard let picture = await load(index),
                      let print = await ScrapbookModel.add(picture.data, fileExtension: picture.fileExtension,
                                                           camera: camera, to: library) else { continue }
                batch.prints.insert(print.id)
            }
            last = batch
            news = batch
            printing = nil
            let printed = batch.prints.count
            UIAccessibility.post(notification: .announcement,
                                 argument: batch.trouble ?? "\(printed) picture\(printed == 1 ? "" : "s") printed")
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
    private var videos: Set<UUID> = []
    private var attempted: Set<Kind> = []
    private(set) var failure: PhotoSaveResult?
    private var stopped = false

    init(selection: Set<UUID>) { self.selection = selection }

    var saved: Set<UUID> { saved(for: kind) }
    var remaining: Set<UUID> { selection.subtracting(saved) }
    var hasUnfinishedCopies: Bool { attempted.contains { saved(for: $0) != selection } }

    private func saved(for kind: Kind) -> Set<UUID> { kind == .prints ? prints : originals }

    func retryCount(for kind: Kind) -> Int? {
        attempted.contains(kind) ? selection.subtracting(saved(for: kind)).count : nil
    }

    mutating func begin(_ kind: Kind) {
        self.kind = kind
        attempted.insert(kind)
        failure = nil
        stopped = false
    }

    mutating func stop() { stopped = true }

    mutating func record(_ result: PhotoSaveResult, for id: UUID, isVideo: Bool = false) {
        guard selection.contains(id) else { return }
        if result == .saved {
            // A movie has just one file. Saving both versions of the photos mustn't double it.
            if isVideo { videos.insert(id) }
            if kind == .prints || isVideo { prints.insert(id) }
            if kind == .originals || isVideo { originals.insert(id) }
        } else {
            failure = result
        }
    }

    var message: String {
        let copies = kind == .originals && videos.isEmpty ? (saved.count == 1 ? " unfiltered JPEG" : " unfiltered JPEGs") : ""
        if saved == selection { return "Saved \(saved.count)\(copies) to Photos." }
        if stopped { return "Stopped. Saved \(saved.count) of \(selection.count)." + (failure.map { " " + $0.message } ?? "") }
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

    /// Where to find it again, said under the question.
    static func recovery(count: Int) -> String {
        "Changed your mind later? Find \(count == 1 ? "it" : "them") in Recently Deleted, under MORE, for 30 days."
    }

    static func question(_ records: [PhotoRecord]) -> String { question(videos: records.filter(\.isVideo).count, photos: records.filter { !$0.isVideo }.count) }
    static func answer(_ records: [PhotoRecord]) -> String { answer(videos: records.filter(\.isVideo).count, photos: records.filter { !$0.isVideo }.count) }
}

/// What VoiceOver says about a print lying in the drawer.
enum PrintWords {
    static func label(_ record: PhotoRecord) -> String {
        let when = record.capturedAt.formatted(date: .abbreviated, time: .shortened)
        let camera = record.handmade.map { " with \($0.name)" }
            ?? CameraCatalog.all.first { $0.id == record.cameraID }.map { " with the \($0.name)" } ?? ""
        let taken = "\(record.isVideo ? "Video" : "Photo") taken \(when)\(camera)"
        guard record.showsCaption, let caption = record.caption else { return taken }
        return "\(caption). \(taken)"
    }

    static func value(_ record: PhotoRecord) -> String {
        var parts = record.starred == true ? ["Starred"] : []
        if record.isVideo, let duration = record.duration, duration > 0, let seconds = Int(exactly: duration.rounded()) {
            parts.append(Duration.seconds(max(1, seconds)).formatted(.units(allowed: [.minutes, .seconds], width: .wide)))
        }
        return parts.joined(separator: ", ")
    }
}
