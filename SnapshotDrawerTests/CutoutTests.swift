import CoreGraphics
import Testing
@testable import SnapshotDrawer

@Suite struct CutoutTests {
    /// On the real phone the hole is a tall pill, roughly 35 by 62 points, not a circle.
    private let pill = CGRect(x: 30, y: 23, width: 35, height: 62)

    @Test func theBlackGlassHugsTheRealHoleInsteadOfBecomingABigCircle() {
        let glass = Eyepiece.glassFrame(cutout: pill, unit: 4.66)
        #expect(abs(glass.midX - pill.midX) < 0.01 && abs(glass.midY - pill.midY) < 0.01)
        #expect(glass.contains(pill))
        // A margin all round for the camera-in-use indicator, but the shape stays a pill.
        #expect(glass.width >= pill.width + 2 * 4.66 && glass.width <= pill.width + 4 * 4.66)
        #expect(glass.height > glass.width * 1.3)
    }

    @Test func aWideHoleIsStillFullyCovered() {
        let hole = CGRect(x: 20, y: 30, width: 60, height: 36)
        #expect(Eyepiece.glassFrame(cutout: hole, unit: 4).contains(hole))
    }

    @Test func withNoCutoutTheFeatureSitsInTheTopLeftCorner() {
        let glass = Eyepiece.glassFrame(cutout: nil, unit: 5)
        #expect(glass.midX < 5 * 20 && glass.midY < 5 * 20)
        #expect(glass.minX > 0 && glass.minY > 0)
    }

    @Test func theViewfinderWindowSitsBesideTheHoleInsideItsHousing() {
        let hole = CGRect(x: 5, y: 4, width: 10, height: 15)
        let finder = Finder(hole: hole, window: true)
        let window = try! #require(finder.window)
        #expect(window.minX > hole.maxX)
        #expect(finder.housing.contains(hole) && finder.housing.contains(window))
        #expect(Finder(hole: hole, window: false).window == nil)
        #expect(Finder(hole: hole, window: false).housing.maxX < finder.housing.maxX)
    }
}
