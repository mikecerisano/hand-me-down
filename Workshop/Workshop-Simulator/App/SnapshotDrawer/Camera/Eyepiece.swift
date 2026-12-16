import CoreGraphics

/// Where a body's feature around the phone's real camera hole goes.
enum Eyepiece {
    /// The real hole grown by a small margin, keeping its shape (a tall pill on the Duo), or a stand-in
    /// in the top-left corner on a screen with no hole. The margin leaves room for the camera-in-use
    /// indicator, which appears beside the lens. Each body builds something around this
    /// (a viewfinder, an earpiece, an eye) so the hole belongs to the camera.
    static func glassFrame(cutout: CGRect?, unit: CGFloat) -> CGRect {
        var hole = cutout ?? CGRect(x: unit * 6, y: unit * 5, width: unit * 8, height: unit * 13)
        // With the camera idle the phone reports only the round lens. Once the camera is running the hole
        // grows into a tall pill to hold the in-use light, mostly downward. Bodies are built once, so they
        // are always built for the grown shape (measured on a Duo: 35 x 62 points where the lens is 35 x 35).
        if cutout != nil, hole.height < hole.width * 1.3 {
            hole = CGRect(x: hole.minX, y: hole.minY - hole.width * 0.22, width: hole.width, height: hole.width * 1.78)
        }
        return hole.insetBy(dx: -unit * 1.4, dy: -unit * 1.4)
    }
}

/// The block a body builds round the camera hole: the black glass over the hole itself and, on cameras
/// that would have one, a small optical viewfinder window beside it. All in body units.
struct Finder {
    let hole: CGRect
    let window: CGRect?
    let housing: CGRect

    init(hole: CGRect, window wanted: Bool) {
        self.hole = hole
        let margin: CGFloat = 2
        if wanted {
            let frame = CGRect(x: hole.maxX + 2.2, y: hole.midY - 4.6, width: 12.4, height: 9.2)
            window = frame
            housing = hole.union(frame).insetBy(dx: -margin, dy: -margin)
        } else {
            window = nil
            housing = hole.insetBy(dx: -margin, dy: -margin)
        }
    }
}
