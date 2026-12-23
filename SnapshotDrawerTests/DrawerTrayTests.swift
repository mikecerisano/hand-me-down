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

    private func bar(_ width: CGFloat, type: DynamicTypeSize = .large, change: (inout DrawerBar) -> Void = { _ in }) -> CGSize {
        // An iPhone or iPad below 600 points across; a Duo or an iPad above.
        var bar = DrawerBar(wide: width >= 600, hasBack: true, showing: .init(cameras: ["toy", "tough"])) { _ in }
        change(&bar)
        return UIHostingController(rootView: bar.environment(\.dynamicTypeSize, type)).sizeThatFits(in: CGSize(width: width, height: 1000))
    }

    /// Pressing SELECT, deleting something or choosing a camera must not push the prints down.
    @Test func theBarIsAsTallWhateverIsGoingOn() {
        let undo = ScrapbookModel.PutBackOffer(changes: [])
        // The screen less the margin at each side.
        for width: CGFloat in [347, 362, 374, 412, 641, 798, 915] {
            for type: DynamicTypeSize in [.large, .xxxLarge, .accessibility3] {
                let still = bar(width, type: type)
                #expect(still.width <= width + 0.5, "\(width) \(type)")
                for (name, changed) in [("picking", bar(width, type: type) { $0.selecting = true }),
                                        ("undoing", bar(width, type: type) { $0.undo = undo }),
                                        ("one camera", bar(width, type: type) { $0.showing?.camera = "toy" }),
                                        ("picking and undoing", bar(width, type: type) { $0.selecting = true; $0.undo = undo }),
                                        ("tidy", bar(width, type: type) { $0.hasTidy = true })] {
                    #expect(abs(changed.height - still.height) < 0.5, "\(name) \(width) \(type): \(still.height) to \(changed.height)")
                    #expect(changed.width <= width + 0.5, "\(name) \(width) \(type)")
                }
            }
            #expect(bar(width).height < 50, "one row at the usual text size, \(width)")
        }
        // An iPad upright with everything showing at once.
        #expect(bar(798) { $0.roomy = true; $0.showing?.camera = "toy"; $0.undo = undo }.height < 50)
        #expect(bar(347) { $0.showing = nil; $0.hasPrints = false }.height < 50, "an empty drawer")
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
