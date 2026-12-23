import CoreGraphics
import Foundation

/// One steady move of the lens while a zoom button is held, from where it was toward one end of its travel.
struct ZoomGlide {
    enum Way { case closer, wider }

    static let range: ClosedRange<CGFloat> = 1...4
    /// What one tap moves the lens.
    static let step: CGFloat = 0.5
    /// A press let go sooner than this was a tap.
    static let tap: Duration = .milliseconds(200)

    let start: CGFloat
    let way: Way
    /// How often the picture doubles in size each second. Slower while filming, as a camcorder's motor is.
    let rate: Double
    /// The far end of this lens's travel. Some stop short of the usual range.
    let reach: CGFloat
    let began: ContinuousClock.Instant

    init(from start: CGFloat, way: Way, filming: Bool, reach: CGFloat = ZoomGlide.range.upperBound,
         began: ContinuousClock.Instant = .now) {
        self.start = start
        self.way = way
        self.rate = filming ? 0.6 : 1
        self.reach = reach
        self.began = began
    }

    /// How fast the lens covers a single tap's worth.
    static func stepRate(filming: Bool) -> Double { filming ? 1.5 : 3 }

    static func clamp(_ zoom: CGFloat, to reach: CGFloat = ZoomGlide.range.upperBound) -> CGFloat {
        max(range.lowerBound, min(reach, zoom))
    }

    static func step(from zoom: CGFloat, _ way: Way, reach: CGFloat = ZoomGlide.range.upperBound) -> CGFloat {
        clamp(zoom + (way == .closer ? step : -step), to: reach)
    }

    /// A lens that comes to rest a hair short of either end is at that end. At the wide end that also keeps
    /// the sensor's own unprocessed picture, which is only to be had with no zoom at all.
    static func rest(_ zoom: CGFloat, reach: CGFloat = ZoomGlide.range.upperBound) -> CGFloat {
        if zoom < range.lowerBound + 0.03 { return range.lowerBound }
        if zoom > reach - 0.03 { return reach }
        return zoom
    }

    var end: CGFloat { way == .closer ? reach : Self.range.lowerBound }
    /// False once the lens is against its stop.
    var hasRoom: Bool { !isAtEnd(start) }
    func isAtEnd(_ zoom: CGFloat) -> Bool { abs(zoom - end) < 0.01 }

    private func seconds(until now: ContinuousClock.Instant) -> Double {
        max(0, began.duration(to: now) / Duration.seconds(1))
    }

    /// Where the lens has got to. It grows by the same share each moment, which is what looks even to the eye.
    func position(at now: ContinuousClock.Instant) -> CGFloat {
        Self.clamp(start * CGFloat(pow(2, (way == .closer ? rate : -rate) * seconds(until: now))), to: reach)
    }

    func isTap(at now: ContinuousClock.Instant) -> Bool { began.duration(to: now) < Self.tap }

    /// The screen shows tenths, so nothing need be told of a smaller change.
    static func showsAlike(_ a: CGFloat, _ b: CGFloat) -> Bool { (a * 10).rounded() == (b * 10).rounded() }
}

/// Tells the tap a button reports as it is let go from one that came with no press at all, as VoiceOver's
/// does. The first has already been dealt with.
struct HeldTouch {
    private var isDown = false
    private var unanswered = false
    private var lifted: ContinuousClock.Instant?

    mutating func down() {
        isDown = true
        unanswered = true
    }

    mutating func up(at now: ContinuousClock.Instant = .now) {
        isDown = false
        lifted = now
    }

    /// Whether this tap belongs to a press already seen. Each press answers for one tap only.
    mutating func answers(at now: ContinuousClock.Instant = .now) -> Bool {
        guard unanswered else { return false }
        unanswered = false
        if isDown { return true }
        return lifted.map { $0.duration(to: now) < .milliseconds(200) } ?? false
    }
}
