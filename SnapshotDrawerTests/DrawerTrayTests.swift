import Foundation
import SwiftUI
import Testing
@testable import SnapshotDrawer

/// The front of the drawer is one thing to learn, whether one print is held or many are picked.
@MainActor @Suite struct DrawerTrayTests {
    private func record(video: Bool = false, starred: Bool = false) -> PhotoRecord {
        let id = UUID()
        var record = PhotoRecord(id: id, capturedAt: .now, cameraID: "toy", lookID: "toy", flashFired: false,
                                 dateStampOn: false, originalFilename: "\(id).\(video ? "mov" : "heic")")
        record.starred = starred
        return record
    }

    private func plan(_ records: [PhotoRecord], held: Bool = false, batch: PhotoSaveBatch? = nil, busy: Bool = false, leaving: Bool = false) -> TrayPlan {
        TrayPlan(records, held: held, batch: batch, busy: busy, leaving: leaving)
    }

    @Test func onlyTheSparePlaceChangesBetweenOnePrintAndMany() {
        let one = plan([record()], held: true), many = plan([record(), record()])
        for place in TrayPlan.Place.allCases {
            #expect((one.title(place) == many.title(place)) == (place != .spare), "\(place)")
            #expect(one.works(place) && many.works(place))
        }
        #expect(TrayPlan.Place.allCases == [.star, .spare, .share, .save, .delete])
    }

    @Test func nothingWorksUntilSomethingIsPickedOrWhileSaving() {
        for place in TrayPlan.Place.allCases {
            #expect(!plan([]).works(place))
            #expect(!plan([record()], busy: true).works(place))
        }
        #expect(plan([]).summary == "Tap or sweep to pick")
        #expect(plan([record(), record()]).summary == "2 picked")
        #expect(plan([]).title(.star) == "STAR")
    }

    @Test func theStarComesOffOnlyWhenEveryOneHasIt() {
        #expect(plan([record(starred: true), record()]).title(.star) == "STAR")
        #expect(plan([record(starred: true)], held: true).title(.star) == "UNSTAR")
    }

    @Test func videosHaveNoUnfilteredCopyButTheirPlaceStays() {
        let clips = plan([record(video: true)])
        #expect(clips.title(.spare) == "NO FILTER" && !clips.works(.spare))
        #expect(clips.spokenValue(.spare) == "Only for photos" && clips.hint(.spare).isEmpty)
        let mixed = plan([record(video: true), record()])
        #expect(mixed.works(.spare) && mixed.spokenValue(.spare).isEmpty && !mixed.hint(.spare).isEmpty)
        #expect(plan([record(video: true)], held: true).works(.spare), "holding one can still start a selection")
        #expect(plan([record(video: true)], held: true).spoken(.share) == "Share video")
    }

    @Test func whatWasSavedIsSaidOnlyOfThosePrints() {
        let a = record(), b = record()
        var batch = PhotoSaveBatch(selection: [a.id, b.id])
        batch.begin(.prints)
        batch.record(.saved, for: a.id)
        batch.record(.failed, for: b.id)
        let partly = plan([a, b], batch: batch)
        #expect(partly.title(.save) == "RETRY 1" && partly.works(.save))
        #expect(partly.title(.spare) == "NO FILTER", "the other kind has not been tried")
        batch.record(.saved, for: b.id)
        let done = plan([a, b], batch: batch)
        #expect(done.title(.save) == "SAVED ✓" && !done.works(.save) && done.works(.spare) && done.works(.delete))
        #expect(done.spokenValue(.save) == "Saved")
        #expect(plan([a], batch: batch).title(.save) == "SAVE", "a different selection starts afresh")
    }

    @Test func aDrawerOpensAgainAsItWasWhenTheSaveBegan() {
        let id = UUID()
        var batch = PhotoSaveBatch(selection: [id])
        batch.begin(.prints)
        #expect(HeldSave.reopening(nil, held: id) == .nothing)
        #expect(HeldSave.reopening(batch, held: id) == .held(id), "still going, or it failed")
        #expect(HeldSave.reopening(batch, held: nil) == .picking([id]), "picked, though only one")
        #expect(HeldSave.reopening(batch, held: UUID()) == .picking([id]))
        batch.record(.saved, for: id)
        #expect(HeldSave.reopening(batch, held: id) == .nothing)
        #expect(HeldSave.reopening(batch, held: nil) == .nothing, "it finished while the drawer was closed")
    }

    /// Putting a print back, or picking others, must not lose the ones a save missed.
    @Test func aSaveThatFellShortIsKeptUntilItsPrintsAreSavedOrGone() {
        let a = record(), b = record(), other = record()
        var batch = PhotoSaveBatch(selection: [a.id, b.id])
        batch.begin(.prints)
        batch.record(.saved, for: a.id)
        batch.record(.unreadable, for: b.id)
        #expect(!batch.isSettled(in: [a, b, other]))
        #expect(batch.unsaved(in: [a, b, other]).map(\.id) == [b.id])
        #expect(batch.message(in: [a, b, other]) == batch.message)
        // Deleted while it waited: not a damaged photo, and nothing to try again.
        #expect(batch.isSettled(in: [a, other]))
        #expect(batch.unsaved(in: [a, other]).isEmpty)
        #expect(batch.message(in: [a, other]) == "Saved 1 to Photos.")
        batch.record(.saved, for: b.id)
        #expect(batch.isSettled(in: [a, b, other]))
        #expect(batch.message(in: [a, b, other]) == "Saved 2 to Photos.")
    }

    @Test func aSaveWhoseOnlyPrintHasGoneSaysNothing() {
        let a = record()
        var batch = PhotoSaveBatch(selection: [a.id])
        batch.begin(.prints)
        batch.record(.unreadable, for: a.id)
        #expect(batch.isSettled(in: []))
        #expect(batch.message(in: []) == nil)
    }

    @Test func aPrintOnItsWayToPhotosCannotBeDeleted() {
        #expect(!plan([record()], held: true, leaving: true).works(.delete))
        #expect(plan([record()], held: true, leaving: true).works(.star))
    }

    /// The labels under a lone new print must never be wider than the screen, or DELETE goes off its edge.
    @Test func theLabelsUnderANewPrintTakeTwoRowsBeforeTheyRunOffTheScreen() {
        let sizes: [(type: DynamicTypeSize, category: UIContentSizeCategory)] = [
            (.large, .large), (.xxxLarge, .extraExtraExtraLarge), (.accessibility1, .accessibilityMedium), (.accessibility2, .accessibilityLarge)]
        for size in sizes {
            let traits = UITraitCollection(preferredContentSizeCategory: size.category)
            let scale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 100, compatibleWith: traits) / 100
            let row = HStack(spacing: 16) {
                ForEach(["↓ DRAWER", "PAUSE", "DELETE"], id: \.self) { word in Button(word) {}.buttonStyle(LabelTape(size: 15)) }
            }
            .environment(\.dynamicTypeSize, size.type)
            let taken = UIHostingController(rootView: row).sizeThatFits(in: CGSize(width: 2000, height: 200)).width
            for width: CGFloat in [320, 375, 393, 440, 669, 951] where !SoloLabels.stack(width: width, scale: scale) {
                #expect(taken <= width, "\(size.type) on \(width)")
            }
        }
        #expect(!SoloLabels.stack(width: 375, scale: 1), "one row at the usual size")
        #expect(SoloLabels.stack(width: 393, scale: 2.35))
        #expect(!SoloLabels.stack(width: 951, scale: 3.1))
    }

    /// Pressing SELECT must not push the prints down.
    @Test func theHeadingIsAsTallWhilePickingAsBefore() {
        func height(picking: Bool, tidy: Bool, undoing: Bool = false, width: CGFloat, type: DynamicTypeSize) -> CGFloat {
            let heading = DrawerHeading(words: "20 pictures", picking: picking, hasTidy: tidy, undoing: undoing) {
                HStack(spacing: 10) {
                    if undoing { Button("UNDO DELETE") {}.buttonStyle(LabelTape(size: 12)) }
                    else if picking || tidy { Button(picking ? "PICK ALL" : "TIDY") {}.buttonStyle(LabelTape(size: 12)) }
                    Button(picking ? "DONE" : "SELECT") {}.buttonStyle(LabelTape(size: 12))
                }
            }
            .environment(\.dynamicTypeSize, type)
            return UIHostingController(rootView: heading).sizeThatFits(in: CGSize(width: width, height: 1000)).height
        }
        let types: [DynamicTypeSize] = [.large, .xxxLarge, .accessibility3]
        for width: CGFloat in [284, 339, 366, 404, 700] {
            for type in types {
                for tidy in [false, true] {
                    let before = height(picking: false, tidy: tidy, width: width, type: type)
                    let during = height(picking: true, tidy: tidy, width: width, type: type)
                    #expect(abs(before - during) < 0.5, "\(width) \(type) \(tidy)")
                    let undoing = height(picking: false, tidy: tidy, undoing: true, width: width, type: type)
                    #expect(abs(before - undoing) < 0.5, "undo: \(before) to \(undoing), \(width) \(type) \(tidy)")
                }
            }
        }
        // An ordinary upright phone keeps it all on one line.
        let ordinary = height(picking: true, tidy: false, width: 366, type: .large)
        #expect(ordinary < 50)
    }

    /// Five places fit across the narrowest phone, each big enough for a finger.
    @Test func theTrayFitsASmallPhoneAtOrdinaryAndLargeText() {
        let picked = [record(), record()]
        let limits: [(DynamicTypeSize, CGFloat)] = [(.large, 170), (.accessibility3, 330)]
        for (type, tallest) in limits {
            let tray = DrawerTray(records: picked, plan: plan(picked), message: nil, needsSettings: false, wide: false,
                                  printer: PhotoStripPrinter(library: PhotoLibrary(directory: tempDirectory()))) { _ in }
                .environment(\.dynamicTypeSize, type)
            let size = UIHostingController(rootView: tray).sizeThatFits(in: CGSize(width: 320, height: 1000))
            #expect(size.width <= 320.5, "\(type)")
            #expect(size.height < tallest, "\(type)")
        }
    }
}
