import CoreGraphics

/// A print held nearer the eye: how much bigger it is, and how far it has been slid about. It is only a way
/// of looking. Nothing here is ever saved.
struct Closer: Equatable {
    static let most: CGFloat = 5
    /// Past this the picture is drawn again with everything it has.
    static let sharpFrom: CGFloat = 1.5

    private(set) var scale: CGFloat = 1
    private(set) var offset = CGSize.zero

    var isClose: Bool { scale > 1.001 }
    var wantsDetail: Bool { scale > Self.sharpFrom }

    /// Whether the whole screen is what moves the print: while it is close, and until the fingers that brought
    /// it back have lifted. Taken away sooner, their gesture would never end.
    static func needsHands(_ closer: Closer, _ hold: CloserHold?) -> Bool { closer.isClose || hold != nil }

    /// Where a print lies once it is enlarged and slid.
    func frame(of print: CGRect) -> CGRect {
        let size = CGSize(width: print.width * scale, height: print.height * scale)
        return CGRect(x: print.midX + offset.width - size.width / 2, y: print.midY + offset.height - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// Bigger or smaller by an amount, with the spot under the fingers staying under them. `spot` is measured
    /// from the middle of the print before it was enlarged. Below its own size the print gives a little.
    func pinched(by amount: CGFloat, at spot: CGSize) -> Closer {
        guard amount.isFinite, amount > 0 else { return self }
        var next = self
        let wanted = scale * amount
        next.scale = wanted < 1 ? max(0.85, 1 - (1 - wanted) * 0.4) : min(Self.most, wanted)
        let grown = next.scale / scale
        next.offset = CGSize(width: spot.width - grown * (spot.width - offset.width),
                             height: spot.height - grown * (spot.height - offset.height))
        return next
    }

    func slid(by push: CGSize, print: CGSize, room: CGSize) -> Closer {
        var next = self
        next.offset = CGSize(width: offset.width + push.width, height: offset.height + push.height)
        return next.held(print: print, room: room)
    }

    /// Where it comes to rest when the fingers lift: never smaller than itself, and never slid out of sight.
    func rested(print: CGSize, room: CGSize) -> Closer {
        scale < 1.08 ? Closer() : held(print: print, room: room)
    }

    /// Two taps go in to the spot tapped, or come all the way back.
    func tapped(at spot: CGSize, print: CGSize, room: CGSize) -> Closer {
        isClose ? Closer() : pinched(by: 2.5, at: spot).held(print: print, room: room)
    }

    private func held(print: CGSize, room: CGSize) -> Closer {
        // A little past each edge, since the print does not lie quite in the middle of the screen.
        func limit(_ print: CGFloat, _ room: CGFloat) -> CGFloat { max(0, (print * scale - room) / 2 + 60) }
        var next = self
        let x = limit(print.width, room.width), y = limit(print.height, room.height)
        next.offset = CGSize(width: min(x, max(-x, offset.width)), height: min(y, max(-y, offset.height)))
        return next
    }
}

/// Fingers on a print being looked at closely: two that pinch, one that slides it, or both at once. When either
/// lets go the other carries on from there without a jump.
struct CloserHold: Equatable {
    private var base: Closer
    private var spot = CGSize.zero
    private var magnification: CGFloat = 1, magnificationFrom: CGFloat = 1
    private var push = CGSize.zero, pushFrom = CGSize.zero
    private(set) var pinching = false
    private(set) var sliding = false

    init(_ closer: Closer) { base = closer }

    var idle: Bool { !pinching && !sliding }

    mutating func pinch(_ amount: CGFloat, at spot: CGSize) {
        pinching = true
        self.spot = spot
        magnification = amount
    }

    mutating func slide(_ translation: CGSize) {
        sliding = true
        push = translation
    }

    mutating func endPinch(_ now: Closer) { pinching = false; rebase(now) }
    mutating func endSlide(_ now: Closer) { sliding = false; rebase(now) }

    func closer(print: CGSize, room: CGSize) -> Closer {
        var next = base
        if pinching { next = next.pinched(by: magnification / magnificationFrom, at: spot) }
        guard sliding else { return next }
        return next.slid(by: CGSize(width: push.width - pushFrom.width, height: push.height - pushFrom.height), print: print, room: room)
    }

    private mutating func rebase(_ now: Closer) {
        base = now
        magnificationFrom = pinching ? magnification : 1
        pushFrom = sliding ? push : .zero
    }
}
