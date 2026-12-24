import CoreGraphics
import Foundation

/// Everything stored about one photo apart from the original file itself.
/// The finished picture is always rendered from the original plus these settings.
struct PhotoRecord: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let capturedAt: Date
    let cameraID: String
    var lookID: String
    let flashFired: Bool
    var dateStampOn: Bool
    private(set) var originalFilename: String

    func restored(filename: String, arrived: Date? = nil) -> Self {
        var copy = self
        copy.originalFilename = filename
        copy.arrivedAt = arrived
        return copy
    }
    /// A recording can start before the drawer opens and finish saving afterwards.
    /// The original capture date still controls sorting, captions and exports.
    var arrivedAt: Date? = nil
    /// When someone last wrote on this print, starred it or changed its picture. Two devices can both
    /// back up a print, and the one that really changed it has the details worth restoring.
    var editedAt: Date? = nil
    /// Seconds from GMT where it was taken, so a date back goes on printing that day after a flight.
    /// Nil for older prints and pictures from Photos, which are stamped with the day it is here.
    var captureZone: Int? = nil
    /// Validated camera settings retained independently of the bag.
    var workshopData: Data? = nil
    /// Length in seconds for a video; nil for a photo.
    var duration: Double? = nil
    /// Fixes made in the drawer. Nil means untouched. The original file is never changed.
    var edits: Edits? = nil
    /// Automatic framing (such as a vertical cinema gate) belongs to the shot.
    /// Older prints have no saved baseline and keep the previous reset behaviour.
    var captureAspect: Double? = nil
    var captureDateStamp: Bool? = nil

    var initialFraming: Edits {
        var framing = Edits()
        framing.aspect = captureAspect
        return framing
    }

    var canResetPrint: Bool {
        (edits ?? Edits()) != initialFraming || lookID != cameraID || finish != nil ||
            (captureDateStamp ?? dateStampOn) != dateStampOn
    }

    /// Something written on the print by hand.
    var caption: String? = nil
    /// Hide both the handwritten caption and the automatic camera/date line.
    /// Absence keeps the appearance of prints made before this option.
    var captionHidden: Bool? = nil
    var showsCaption: Bool { captionHidden != true }
    /// Which of its camera's papers the print is on, by name. Nil is the camera's own, fresh from the packet.
    var finish: String? = nil
    /// Which fall of marks (fold, ring, tape) the paper has. Changed each time a paper is chosen, so that
    /// choosing Worn again wears it differently. Nil for prints from before this was kept.
    var finishSeed: UInt8? = nil

    /// A star added in the drawer. Older prints have no value here.
    var starred: Bool? = nil

    /// A print deliberately kept during a tidy is never suggested again.
    var tidyKept: Bool? = nil

    /// Facts kept on the back of the print, when they are known.
    var printNumber: Int? = nil
    var numberPending: Bool? = nil
    var latitude: Double? = nil
    var longitude: Double? = nil
    var placeName: String? = nil
    var memoryTitle: String? = nil
    var peopleCount: Int? = nil
    var memoryComplete: Bool? = nil
    /// Earlier prints keep their original exposure when reprinted.
    var balanceBacklight: Bool? = nil
    var finderLight: FinderLight? = nil
    /// The film engine it was taken for. Nil for earlier prints, which keep the look they were made with.
    var film: Int? = nil

    /// Always later than the last change, even if the clock has gone back.
    mutating func markEdited(at now: Date = .now) {
        editedAt = max(now, (editedAt ?? .distantPast).addingTimeInterval(0.001))
    }

    /// The date to print on the picture. Reading it in the calendar here gives the day it was where the
    /// picture was taken.
    func stampDate(in calendar: Calendar = .current) -> Date {
        guard let captureZone, captureZone != calendar.timeZone.secondsFromGMT(for: capturedAt),
              let zone = TimeZone(secondsFromGMT: captureZone) else { return capturedAt }
        var there = calendar
        there.timeZone = zone
        var day = there.dateComponents([.era, .year, .month, .day], from: capturedAt)
        // Midday is the same day whatever the clocks do.
        day.hour = 12
        return calendar.date(from: day) ?? capturedAt
    }

    /// When it was taken, by the clock where it was taken, so the words on the paper agree with the stamp.
    func taken(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        var style = Date.FormatStyle(date: date, time: time)
        if let captureZone, let zone = TimeZone(secondsFromGMT: captureZone) { style.timeZone = zone }
        return capturedAt.formatted(style)
    }

    // The original survives an index rebuild even when its recorded length is lost.
    var isVideo: Bool { duration != nil || originalFilename.lowercased().hasSuffix(".mov") }

    var canTidy: Bool { !isVideo && starred != true && tidyKept != true }

    var shouldBalanceBacklight: Bool { balanceBacklight == true && !flashFired }
}

extension PhotoRecord {
    /// Apply only the controls that moved since the gesture began. A delayed crop
    /// should leave a more recent light adjustment alone, and vice versa.
    mutating func applyEdits(_ next: Edits?, from previous: PhotoRecord, choosing newLook: String? = nil) {
        guard id == previous.id else { return }
        let before = previous.edits ?? Edits()
        let after = next ?? Edits()
        var current = edits ?? Edits()
        if before.brightness != after.brightness { current.brightness = after.brightness }
        if before.contrast != after.contrast { current.contrast = after.contrast }
        if before.shadows != after.shadows { current.shadows = after.shadows }
        if before.highlights != after.highlights { current.highlights = after.highlights }
        if before.warmth != after.warmth { current.warmth = after.warmth }
        // A look switch carries the selected ruler position, even when both
        // drafts were at zero. A late drag from a different ruler cannot
        // become, for example, red leaves instead of lifted shadows.
        if let newLook, newLook != previous.lookID {
            // A reset from the bare original may reach the library just after
            // the Lock Screen import has restored the camera's real identity.
            let target = newLook == "unknown" && previous.cameraID == "unknown" ? cameraID : newLook
            if LookRuler(target) != LookRuler(lookID) || before.effect != after.effect {
                current.effect = after.effect
            }
            lookID = target
        } else if before.effect != after.effect, LookRuler(lookID) == LookRuler(previous.lookID) {
            current.effect = after.effect
        }
        if before.aspect != after.aspect { current.aspect = after.aspect }
        if before.quarterTurns != after.quarterTurns { current.quarterTurns = after.quarterTurns }
        if before.straighten != after.straighten { current.straighten = after.straighten }
        // Zoom and the centre describe a single crop window.
        if before.zoom != after.zoom || before.centreX != after.centreX || before.centreY != after.centreY {
            current.zoom = after.zoom
            current.centreX = after.centreX
            current.centreY = after.centreY
        }
        edits = current.isUntouched ? nil : current
    }

    /// How this photo is rendered. The noise pattern comes from the id, so it never changes between renders.
    var renderRequest: RenderRequest {
        let bytes = id.uuid
        let seed = [bytes.0, bytes.1, bytes.2, bytes.3, bytes.4, bytes.5, bytes.6, bytes.7]
            .reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        var request = RenderRequest(flashFired: flashFired, dateStamp: dateStampOn ? stampDate() : nil, seed: seed, effect: edits?.effect ?? 0)
        // A shape chosen at the bench wins over the camera's own: without this the Popprint stayed square
        // on screen whatever was picked, though the saved picture obeyed.
        request.keepsShape = edits?.aspect != nil
        request.balanceBacklight = shouldBalanceBacklight
        request.finderLight = finderLight
        request.film = film
        return request
    }
}

/// Fixes to a photo: turning, cropping and light. All relative, so they can be undone or changed at any time.
struct Edits: Codable, Equatable, Sendable {
    /// Each from -1 to 1; zero leaves the picture alone.
    var brightness = 0.0
    var contrast = 0.0
    var shadows = 0.0
    var highlights = 0.0
    var warmth = 0.0
    /// Clockwise quarter turns, 0 to 3.
    var quarterTurns = 0
    /// Clockwise degrees remaining after the nearest quarter turn.
    var straighten = 0.0
    /// Width over height of the crop, or nil to keep the picture's own shape.
    var aspect: Double?
    /// 1 keeps as much as the shape allows; 2 keeps half the width and height.
    var zoom = 1.0
    /// Where the crop is centred, as fractions of the (turned) picture.
    var centreX = 0.5
    var centreY = 0.5
    /// Position on the applied look's ruler, from -1 to 1. Zero is the factory setting.
    var effect = 0.0

    init() {}

    /// One damaged control must not cost the rest of a print's settings, or the
    /// other cameras in a saved bag. Ignore that value and keep the others in range.
    init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        func value(_ key: CodingKeys, in range: ClosedRange<Double> = -1...1, fallback: Double = 0) -> Double {
            guard let number = try? c.decode(Double.self, forKey: key), number.isFinite else { return fallback }
            return min(range.upperBound, max(range.lowerBound, number))
        }
        brightness = value(.brightness)
        contrast = value(.contrast)
        shadows = value(.shadows)
        highlights = value(.highlights)
        warmth = value(.warmth)
        let turns = (try? c.decode(Int.self, forKey: .quarterTurns)) ?? 0
        quarterTurns = (turns % 4 + 4) % 4
        straighten = value(.straighten, in: -45...45)
        aspect = (try? c.decode(Double.self, forKey: .aspect)).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        zoom = value(.zoom, in: 1...4, fallback: 1)
        centreX = value(.centreX, in: 0...1, fallback: 0.5)
        centreY = value(.centreY, in: 0...1, fallback: 0.5)
        effect = value(.effect)
    }

    var isUntouched: Bool { self == Edits() }

    /// The turn and the crop alone, with the light and the look's ruler at rest.
    var framing: Edits {
        var out = Edits()
        out.quarterTurns = quarterTurns
        out.straighten = straighten
        out.aspect = aspect
        out.zoom = zoom
        out.centreX = centreX
        out.centreY = centreY
        return out
    }

    /// The crop after the fingers have pinched and dragged the picture on the print. `shown` is the size the
    /// cropped picture is drawn at; `picture` is the whole (turned) picture. Dragging the picture one way
    /// brings in what lay the other way, and nothing can be pushed past the picture's edge.
    func gestured(pinch: Double, drag: CGSize, shown: CGSize, picture: CGSize) -> Edits {
        guard shown.width > 0, shown.height > 0, picture.width > 0, picture.height > 0 else { return self }
        let before = cropRect(in: picture)
        var after = self
        after.zoom = min(4, max(1, zoom * pinch))
        // The size the crop will be, so its centre can be kept where it may legally go.
        let size = after.cropRect(in: picture).size
        let midX = Double(before.midX) - Double(drag.width / shown.width) * Double(size.width)
        let midY = Double(before.midY) - Double(drag.height / shown.height) * Double(size.height)
        let halfW = Double(size.width) / 2, halfH = Double(size.height) / 2
        after.centreX = min(max(midX, halfW), Double(picture.width) - halfW) / Double(picture.width)
        after.centreY = min(max(midY, halfH), Double(picture.height) - halfH) / Double(picture.height)
        return after
    }

    /// True if the crop is smaller than the picture, so that dragging it has somewhere to go.
    func hasRoomToMove(in picture: CGSize) -> Bool {
        let rect = cropRect(in: picture)
        return rect.width < picture.width - 1 || rect.height < picture.height - 1
    }

    /// True if the crop is this shape, lying down or stood on end.
    func isShaped(_ shape: Double) -> Bool {
        guard let aspect, aspect > 0, shape > 0 else { return false }
        return abs(max(aspect, 1 / aspect) - max(shape, 1 / shape)) < 0.0001
    }

    /// The way up a shape lands when it is picked: the picture's own way first,
    /// then on its other side each time the same shape is picked again.
    func nextAspect(_ shape: Double, picture: CGSize?) -> Double {
        let long = max(shape, 1 / shape)
        let upright: Bool
        if isShaped(shape), let aspect {
            upright = aspect > 1
        } else if let picture {
            let turned = !quarterTurns.isMultiple(of: 2)
            upright = turned ? picture.width > picture.height : picture.height > picture.width
        } else {
            upright = false
        }
        return upright ? 1 / long : long
    }

    /// A restored original turns with the photo. Keep deliberate crops
    /// such as a landscape strip fixed while rotating the source inside.
    mutating func turn(originalSize: CGSize?) {
        var whole = self
        if let originalSize { whole.showFullFrame(of: originalSize) }
        let wasWhole = whole == self
        quarterTurns = (quarterTurns + 1) % 4
        (centreX, centreY) = (1 - centreY, centreX)
        if wasWhole, let originalSize { showFullFrame(of: originalSize) }
    }

    /// Restore the camera frame without losing light adjustments or deliberate turns.
    mutating func restoreFrame(aspect original: Double?) {
        aspect = original.map { quarterTurns.isMultiple(of: 2) ? $0 : 1 / $0 }
        zoom = 1
        straighten = 0
        centreX = 0.5
        centreY = 0.5
    }

    /// An explicit aspect bypasses the camera's own crop when reprinting.
    /// Preserve the chosen look, rotation and light settings.
    mutating func showFullFrame(of size: CGSize) {
        guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1 else { return }
        restoreFrame(aspect: Double(size.width / size.height))
    }

    /// A twist turns the selected piece of the picture, including its centre.
    /// Keep exact quarter turns lossless and leave only fine levelling to the renderer.
    mutating func twist(by degrees: Double) {
        guard degrees.isFinite, degrees != 0 else { return }
        let angle = straighten + degrees.truncatingRemainder(dividingBy: 360)
        let turns = Int((angle / 90).rounded())
        straighten = angle - Double(turns) * 90
        for _ in 0..<((turns % 4 + 4) % 4) {
            quarterTurns = (quarterTurns + 1) % 4
            (centreX, centreY) = (1 - centreY, centreX)
        }
        if !turns.isMultiple(of: 2), let aspect { self.aspect = 1 / aspect }
    }

    /// How far to enlarge a rotated rectangle to keep its corners filled.
    static func fillScale(degrees: Double, aspect: Double) -> Double {
        guard degrees != 0, aspect > 0 else { return 1 }
        let radians = degrees * .pi / 180
        return abs(cos(radians)) + abs(sin(radians)) * max(aspect, 1 / aspect)
    }

    /// The part of a (turned) picture of this size that the crop keeps.
    func cropRect(in size: CGSize) -> CGRect {
        guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1 else { return .zero }
        let shape = aspect.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? Double(size.width / size.height)
        var width = Double(size.width), height = width / shape
        if height > Double(size.height) { height = Double(size.height); width = height * shape }
        width /= max(1, zoom); height /= max(1, zoom)
        let x = min(max(centreX * Double(size.width) - width / 2, 0), Double(size.width) - width)
        let y = min(max(centreY * Double(size.height) - height / 2, 0), Double(size.height) - height)
        // Rounding a half-pixel origin and width up together could put a column outside the image.
        let pixelsWide = min(floor(size.width), max(1, width.rounded()))
        let pixelsHigh = min(floor(size.height), max(1, height.rounded()))
        return CGRect(x: min(x.rounded(), floor(size.width) - pixelsWide),
                      y: min(y.rounded(), floor(size.height) - pixelsHigh),
                      width: pixelsWide, height: pixelsHigh)
    }
}

/// One small change to a crop, for anybody who does not pinch, drag and twist it.
enum CropStep: CaseIterable, Sendable {
    case closer, wider, left, right, up, down, tiltLeft, tiltRight

    var name: String {
        switch self {
        case .closer: "Crop closer"
        case .wider: "Crop wider"
        case .left: "Show more on the left"
        case .right: "Show more on the right"
        case .up: "Show more at the top"
        case .down: "Show more at the bottom"
        case .tiltLeft: "Tilt left one degree"
        case .tiltRight: "Tilt right one degree"
        }
    }
}

extension Edits {
    /// The crop after one step, held to the picture's edges as the fingers' own crop is.
    func stepped(_ step: CropStep, in picture: CGSize) -> Edits {
        func gesture(pinch: Double = 1, x: Double = 0, y: Double = 0) -> Edits {
            // The picture moves the other way from the view of it.
            gestured(pinch: pinch, drag: CGSize(width: -x, height: -y), shown: CGSize(width: 1, height: 1), picture: picture)
        }
        func tilted(_ degrees: Double) -> Edits {
            var after = self
            after.twist(by: degrees)
            return after
        }
        return switch step {
        case .closer: gesture(pinch: 1.25)
        case .wider: gesture(pinch: 0.8)
        case .left: gesture(x: -0.1)
        case .right: gesture(x: 0.1)
        case .up: gesture(y: -0.1)
        case .down: gesture(y: 0.1)
        case .tiltLeft: tilted(-1)
        case .tiltRight: tilted(1)
        }
    }

    /// The crop in words, to be read aloud after a step.
    func cropWords(in picture: CGSize) -> String {
        var words = ["Zoom \(zoom.formatted(.number.precision(.fractionLength(0...1))))"]
        let rect = cropRect(in: picture)
        if picture.width > 0, picture.height > 0 {
            let x = rect.midX / picture.width, y = rect.midY / picture.height
            if x < 0.48 { words.append("left of centre") } else if x > 0.52 { words.append("right of centre") }
            if y < 0.48 { words.append("above centre") } else if y > 0.52 { words.append("below centre") }
        }
        if straighten != 0 {
            words.append("tilted \(abs(straighten).formatted(.number.precision(.fractionLength(0...1))))° \(straighten < 0 ? "left" : "right")")
        }
        return words.joined(separator: ", ")
    }
}
