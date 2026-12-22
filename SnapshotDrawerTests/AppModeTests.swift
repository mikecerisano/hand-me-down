import Testing
@testable import SnapshotDrawer

// On a Duo the hinge decides, whichever way the phone is turned.
@Test func closedIsCamera()        { #expect(appMode(for: .closed, sideways: false) == .camera) }
@Test func partlyOpenIsScrapbook() { #expect(appMode(for: .partiallyOpen, sideways: true) == .scrapbook) }
@Test func fullyOpenIsScrapbook()  { #expect(appMode(for: .fullyOpen, sideways: true) == .scrapbook) }

// The old rule for a phone with no hinge, kept for reference: the app now gives such a phone two labels instead.
@Test func aPlainPhoneHeldSidewaysIsACamera() { #expect(appMode(for: .absent, sideways: true) == .camera) }
@Test func aPlainPhoneHeldUprightIsTheDrawer() { #expect(appMode(for: .absent, sideways: false) == .scrapbook) }

@Test func lockedDrawerOnlyRequestsOncePerUnfold() {
    var drawer = LockScreenDrawer()
    drawer.observe(.absent)
    #expect(!drawer.inside && !drawer.pending)
    drawer.observe(.fullyOpen)
    #expect(drawer.inside && !drawer.pending)
    drawer.observe(.closed)
    drawer.observe(.absent)
    drawer.observe(.partiallyOpen)
    #expect(drawer.inside && drawer.pending)
    drawer.observe(.fullyOpen)
    let first = drawer.consumeRequest()
    #expect(first)
    drawer.observe(.fullyOpen)
    let duplicate = drawer.consumeRequest()
    #expect(!duplicate)
    drawer.observe(.closed)
    drawer.observe(.fullyOpen)
    drawer.observe(.closed)
    #expect(!drawer.inside && !drawer.pending)
}
