import Testing
@testable import SnapshotDrawer

/// The phone is held in landscape with Camera Control at the top right, so "screen right" is the device's -y axis.
/// Lean is measured against a resting pose, because people hold a camera tipped back, not bolt upright.
@Suite struct TiltTests {
    private let upright = (x: -1.0, y: 0.0, z: 0.0)
    private let tippedBack = (x: -0.7, y: 0.0, z: -0.7)

    @Test func atRestInAnyPoseTheLightStaysPut() {
        for pose in [upright, tippedBack] {
            let lean = Tilt.lean(gravity: pose, rest: pose, yaw: 0)
            #expect(abs(lean.x) < 0.001 && abs(lean.y) < 0.001)
        }
    }

    /// Found on a real phone: held tipped back, the old mapping sat pinned at its limit and nothing appeared to move.
    @Test func smallMovementsFromATippedBackPoseStillRegister() {
        let alittleFurtherBack = Tilt.lean(gravity: (x: -0.62, y: 0.0, z: -0.78), rest: tippedBack, yaw: 0)
        let alittleMoreUpright = Tilt.lean(gravity: (x: -0.78, y: 0.0, z: -0.62), rest: tippedBack, yaw: 0)
        #expect(alittleFurtherBack.y < -0.15 && alittleFurtherBack.y > -0.9)
        #expect(alittleMoreUpright.y > 0.15 && alittleMoreUpright.y < 0.9)
    }

    @Test func rollingTheRightEdgeDownLeansTheLightRight() {
        #expect(Tilt.lean(gravity: (x: -0.68, y: -0.15, z: -0.7), rest: tippedBack, yaw: 0).x > 0.2)
        #expect(Tilt.lean(gravity: (x: -0.68, y: 0.15, z: -0.7), rest: tippedBack, yaw: 0).x < -0.2)
    }

    @Test func turningThePhoneSideToSideAlsoMovesTheLight() {
        #expect(Tilt.lean(gravity: tippedBack, rest: tippedBack, yaw: 0.5).x > 0.3)
    }

    @Test func theLeanNeverExceedsOne() {
        let lean = Tilt.lean(gravity: (x: 0, y: -5, z: 5), rest: upright, yaw: 9)
        #expect(lean.x == 1 && lean.y == 1)
    }

    @Test func theRestingPoseDriftsTowardWhereThePhoneIsHeld() {
        var rest = (y: 0.0, z: 0.0)
        for _ in 0..<600 { rest = Tilt.settle(rest: rest, toward: (y: 0.2, z: -0.7)) }   // ten seconds at 60 Hz
        #expect(abs(rest.y - 0.2) < 0.02 && abs(rest.z + 0.7) < 0.02)
        // But not at once: a quick tilt must not be swallowed.
        let quick = Tilt.settle(rest: (y: 0.0, z: 0.0), toward: (y: 0.2, z: -0.7))
        #expect(abs(quick.z) < 0.02)
    }
}
