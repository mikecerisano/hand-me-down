import AVFoundation
import CoreGraphics
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import SnapshotDrawer

@Suite struct EditorTests {
    private func print(_ camera: String = "pink-compact", file: String = "one.heic") -> PhotoRecord {
        PhotoRecord(id: UUID(), capturedAt: .now, cameraID: camera, lookID: camera, flashFired: false, dateStampOn: false,
                    originalFilename: file)
    }

    @MainActor private func drawer(_ count: Int, camera: String = "pink-compact") async throws -> (PhotoLibrary, ScrapbookModel, [PhotoRecord]) {
        let library = PhotoLibrary(directory: tempDirectory())
        let scene = try Data(contentsOf: fixture("scene.heic"))
        for index in 0..<count {
            _ = try await library.add(original: scene, fileExtension: "heic", capturedAt: Date(timeIntervalSince1970: 1_700_000_000 - Double(index)),
                                      cameraID: camera, flashFired: false, dateStampOn: false)
        }
        let model = ScrapbookModel(library: library, defaults: UserDefaults(suiteName: "drawer-\(UUID().uuidString)")!)
        await model.reload()
        return (library, model, model.records)
    }

    // MARK: Undo and redo

    @MainActor @Test func undoTakesBackEachBenchStepAndNeverAStarOrCaption() async throws {
        let (library, model, records) = try await drawer(1)
        let id = try #require(records.first).id
        await model.change(id, as: "look") { $0.lookID = "bw-rangefinder" }
        #expect(await model.setStar(id, to: true))
        await model.change(id, as: "paper") { $0.finish = "taped"; $0.finishSeed = 9 }
        await model.write("Mum, Sunday", on: id)
        await model.change(id, as: "date stamp") { $0.dateStampOn = true }
        await model.toggleCaption(on: id)
        #expect(model.histories[id]?.toUndo == "date stamp" && model.histories[id]?.toRedo == nil)

        await model.undo(id)
        #expect(model.records.first?.dateStampOn == false && model.records.first?.finish == "taped")
        await model.undo(id)
        #expect(model.records.first?.finish == nil && model.records.first?.finishSeed == nil)
        await model.undo(id)
        await model.undo(id)
        let back = try #require(await library.all().first)
        #expect(back.lookID == "pink-compact" && back.edits == nil)
        #expect(back.starred == true && back.caption == "Mum, Sunday" && !back.showsCaption)
        #expect(model.histories[id]?.toUndo == nil && model.histories[id]?.toRedo == "look")

        await model.redo(id)
        await model.redo(id)
        #expect(model.records.first?.lookID == "bw-rangefinder" && model.records.first?.finishSeed == 9)
        #expect(model.records.first?.dateStampOn == false)
        // Something new is done from here, so there is nothing left to do again.
        await model.change(id, as: "light") { $0.edits = Edits(); $0.edits?.brightness = 0.4 }
        #expect(model.histories[id]?.toRedo == nil && model.histories[id]?.toUndo == "light")
    }

    @MainActor @Test func aChangeThatChangesNothingIsNotAStep() async throws {
        let (_, model, records) = try await drawer(1)
        let id = try #require(records.first).id
        await model.change(id, as: "light") { $0.edits = Edits() }
        #expect(model.histories[id] == nil)
        await model.change(id, as: "light") { $0.edits = Edits(); $0.edits?.warmth = 0.3 }
        #expect(model.histories[id]?.toUndo == "light")
        let changed = try #require(model.records.first)
        #expect(await model.delete(changed))
        #expect(model.histories[id] == nil)
    }

    @Test func pickingUpAnotherPrintIsNotAnEdit() {
        let first = print()
        var changed = first
        changed.lookID = "instant"
        var other = print()
        other.lookID = "instant"
        #expect(first.id != other.id)
        #expect(PrintInHand.edited(from: PrintInHand(first), to: PrintInHand(changed)))
        #expect(!PrintInHand.edited(from: PrintInHand(first), to: PrintInHand(other)))
        #expect(!PrintInHand.edited(from: PrintInHand(first), to: PrintInHand(first)))
        #expect(!PrintInHand.edited(from: nil, to: PrintInHand(first)))
    }

    @Test func undoPassesOverStepsThatWouldChangeNothing() {
        var record = print()
        let plain = PrintSettings(record)
        record.lookID = "instant"
        let instant = PrintSettings(record)
        var history = EditHistory()
        history.add(.init(name: "look", settings: plain))
        history.add(.init(name: "light", settings: instant))
        let undone = history.undo(from: instant)
        #expect(undone?.settings == plain)
        #expect(history.toUndo == nil && history.toRedo == "look")
        let redone = history.redo(from: plain)
        #expect(redone?.settings == instant)
        #expect(history.toUndo == "look")
    }

    @MainActor @Test func aChangeThatCannotBeSavedLeavesWhatCouldBeDoneAgain() async throws {
        let directory = tempDirectory()
        let library = PhotoLibrary(directory: directory)
        let added = try await library.add(original: Data([1, 2, 3]), fileExtension: "heic", capturedAt: .now,
                                          cameraID: "toy", flashFired: false, dateStampOn: false)
        let model = ScrapbookModel(library: library, defaults: try #require(UserDefaults(suiteName: "drawer-\(UUID().uuidString)")))
        await model.reload()
        await model.change(added.id, as: "paper") { $0.finish = "taped"; $0.finishSeed = 9 }
        await model.undo(added.id)
        #expect(model.histories[added.id]?.toRedo == "paper")

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
        let saved = await model.change(added.id, as: "paper") { $0.finish = "worn"; $0.finishSeed = 4 }
        #expect(!saved && model.storageError != nil)
        #expect(model.histories[added.id]?.toUndo == nil && model.histories[added.id]?.toRedo == "paper")
    }

    @Test func aFailedStepRestoresNothingOnceAnotherHasBeenTaken() {
        var record = print()
        let plain = PrintSettings(record)
        record.lookID = "instant"
        let instant = PrintSettings(record)
        var before = EditHistory()
        before.add(.init(name: "look", settings: plain))
        _ = before.undo(from: instant)
        let failed = EditHistory.Step(name: "crop", settings: plain)
        var alone = before
        alone.add(failed)
        alone.forget(failed.id, restoring: before)
        #expect(alone == before)
        var followed = before
        followed.add(failed)
        followed.add(.init(name: "light", settings: instant))
        followed.forget(failed.id, restoring: before)
        #expect(followed.toUndo == "light" && followed.toRedo == nil)
    }

    // MARK: The bench

    @MainActor @Test func spokenStepsCloseTogetherAreOneChange() async throws {
        var made: [String] = []
        let pause = NudgePause(wait: .milliseconds(100))
        for step in 1...4 { pause.later("light") { made.append("light \(step)") } }
        #expect(made.isEmpty)
        for _ in 0..<300 where made.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(made == ["light 4"])

        // Another ruler's steps are a change of their own, and what waited is finished first.
        let slow = NudgePause(wait: .seconds(60))
        made = []
        slow.later("light") { made.append("light") }
        slow.later("level") { made.append("level") }
        #expect(made == ["light"])
        slow.overtaken(by: "turn")
        #expect(made == ["light", "level"])
        // A finished push of the same ruler already has them in it.
        slow.later("light") { made.append("again") }
        #expect(slow.waiting)
        slow.overtaken(by: "light")
        slow.flush()
        #expect(made == ["light", "level"])
        #expect(!slow.waiting)
    }

    /// SAVE finishes a waiting step and then reads the print in a task of its own, as this does.
    @MainActor @Test func aStepStillWaitingIsInACopySavedAtOnce() async throws {
        let (_, model, records) = try await drawer(1)
        let id = try #require(records.first).id
        let pause = NudgePause(wait: .seconds(60))
        pause.later("light") {
            Task { await model.change(id, as: "light") { $0.edits = Edits(); $0.edits?.brightness = 0.4 } }
        }
        pause.flush()
        let saved = await Task { model.records.first?.edits?.brightness }.value
        #expect(saved == 0.4)
    }

    @Test func theBenchIsWholeOnABigScreenAndTabbedOnASmallOne() {
        let duo = BenchPlan(room: CGSize(width: 951, height: 669))
        #expect(duo.beside && !duo.tabbed && duo.shapeUnderPrint && duo.oneRow)
        let upright = BenchPlan(room: CGSize(width: 393, height: 759))
        #expect(!upright.beside && upright.tabbed && !upright.shapeUnderPrint && !upright.oneRow)
        let sideways = BenchPlan(room: CGSize(width: 734, height: 372))
        #expect(sideways.beside && sideways.tabbed && !sideways.shapeUnderPrint)
        let pad = BenchPlan(room: CGSize(width: 834, height: 1150))
        #expect(!pad.beside && !pad.tabbed && !pad.shapeUnderPrint && pad.oneRow)
        // Large words need the room that having everything out would take.
        let large = BenchPlan(room: CGSize(width: 951, height: 669), largeText: true)
        #expect(large.tabbed && !large.shapeUnderPrint)
        #expect(BenchPlan.across(20, wide: false) == 5 && BenchPlan.across(21, wide: false) == 6)
    }

    @MainActor private func height(_ view: some View, width: CGFloat) -> CGFloat {
        let host = UIHostingController(rootView: view.dynamicTypeSize(.large).frame(width: width))
        host.safeAreaRegions = []
        return host.sizeThatFits(in: CGSize(width: width, height: 5000)).height
    }

    @MainActor @Test func twentyLooksAndEveryRulerFitThePhoneBenchWithoutScrolling() {
        let cameras = Array(CameraCatalog.all.prefix(20))
        #expect(cameras.count == 20)
        // The room inside the safe areas of a small, a usual, a Pro and a Pro Max phone, and one with a home button.
        for (width, tall, across) in [(375, 728, 6), (393, 759, 6), (402, 778, 6), (440, 860, 6), (375, 647, 7)] as [(CGFloat, CGFloat, Int)] {
            let plan = BenchPlan(room: CGSize(width: width, height: tall))
            #expect(plan.tabbed && !plan.beside)
            let inside = width - 32 - BenchPlan.matSide * 2
            let room = plan.tabbedHeight - BenchPlan.tabRow - BenchPlan.matEdge * 2
            let looks = SheetLayout(columns: across, spacing: 8) {
                ForEach(cameras) { LookSample(camera: $0, preview: nil, chosen: $0.id == cameras[0].id) }
            }
            #expect(height(looks, width: inside) + BenchPlan.sideHeader + BenchPlan.sideGap <= room, "looks at \(width) by \(tall)")
            let one = LightRulers(edits: .constant(Edits()), lookID: "pink-compact", columns: 1, changed: {})
            let two = LightRulers(edits: .constant(Edits()), lookID: "pink-compact", changed: {})
            if across == 6 {
                #expect(height(one, width: inside) <= room, "a ruler to a row at \(width) by \(tall)")
            } else {
                #expect(height(two, width: inside) + BenchPlan.sideHeader + BenchPlan.sideGap <= room)
            }
            // The print keeps at least as much as it is worth looking at.
            #expect(plan.tabbedHeight <= tall * 0.505)
        }
    }

    @Test func theLevelRulerStepsByOneDegree() {
        #expect(RulerDial.nudged(0, by: 1, in: -40...40, parts: 80) == 1)
        #expect(RulerDial.nudged(2.4, by: -1, in: -40...40, parts: 80) == 1)
        #expect(RulerDial.nudged(40, by: 1, in: -40...40, parts: 80) == 40)
    }

    @Test func spokenCropStepsMoveTheCropTheWayTheySay() {
        let picture = CGSize(width: 800, height: 600)
        let close = Edits().stepped(.closer, in: picture).stepped(.closer, in: picture)
        #expect(close.zoom == 1.5625)
        let start = close.cropRect(in: picture)
        #expect(close.stepped(.left, in: picture).cropRect(in: picture).midX < start.midX)
        #expect(close.stepped(.right, in: picture).cropRect(in: picture).midX > start.midX)
        #expect(close.stepped(.up, in: picture).cropRect(in: picture).midY < start.midY)
        #expect(close.stepped(.down, in: picture).cropRect(in: picture).midY > start.midY)
        #expect(close.stepped(.tiltRight, in: picture).straighten == 1)
        #expect(close.stepped(.tiltRight, in: picture).stepped(.tiltLeft, in: picture).straighten == 0)
        // At the edge there is nowhere further to go, and widening stops at the whole picture.
        var edge = close
        for _ in 0..<20 { edge = edge.stepped(.left, in: picture) }
        #expect(edge.cropRect(in: picture).minX == 0 && edge.stepped(.left, in: picture) == edge)
        for _ in 0..<5 { edge = edge.stepped(.wider, in: picture) }
        #expect(edge.zoom == 1)
        #expect(close.cropWords(in: picture) == "Zoom \(1.5625.formatted(.number.precision(.fractionLength(0...1))))")
        #expect(close.stepped(.left, in: picture).stepped(.left, in: picture).cropWords(in: picture).hasSuffix("left of centre"))
    }

    // MARK: Looking closer

    @Test func theSpotUnderTheFingersStaysThere() {
        let spot = CGSize(width: 80, height: -40)
        let close = Closer().pinched(by: 2, at: spot)
        // The point of the print that was at the spot: offset + scale * point.
        #expect(close.offset.width + close.scale * spot.width == spot.width)
        #expect(close.offset.height + close.scale * spot.height == spot.height)
        let more = close.pinched(by: 1.5, at: spot)
        #expect(abs(more.offset.width + more.scale * spot.width - spot.width) < 1e-9)
        #expect(close.pinched(by: 100, at: spot).scale == Closer.most)
    }

    @Test func aCloserPrintCannotBeLostAndGoesBackWhenLetGoSmall() {
        let print = CGSize(width: 400, height: 300), room = CGSize(width: 900, height: 600)
        let far = Closer().pinched(by: 3, at: .zero).slid(by: CGSize(width: 9000, height: -9000), print: print, room: room)
        #expect(far.offset == CGSize(width: 210, height: -210))
        #expect(Closer().pinched(by: 0.3, at: .zero).scale >= 0.85)
        #expect(Closer().pinched(by: 1.05, at: .zero).rested(print: print, room: room) == Closer())
        #expect(far.rested(print: print, room: room) == far)
        #expect(far.tapped(at: .zero, print: print, room: room) == Closer())
        #expect(Closer().tapped(at: .zero, print: print, room: room).isClose)
    }

    @Test func pinchingBackToTheWholePrintKeepsTheHandsUntilTheyLift() {
        let print = CGSize(width: 400, height: 300), room = CGSize(width: 900, height: 600)
        let close = Closer().tapped(at: .zero, print: print, room: room)
        var hold = CloserHold(close)
        hold.pinch(0.3, at: .zero)
        let small = hold.closer(print: print, room: room)
        #expect(small.scale < 1 && !small.isClose)
        #expect(Closer.needsHands(small, hold), "or the gesture would never end, and the print would stay stuck")
        hold.endPinch(small)
        #expect(hold.idle)
        let rested = small.rested(print: print, room: room)
        #expect(rested == Closer() && !Closer.needsHands(rested, nil))
    }

    @Test func aTapBesideAClosePrintIsToldFromOneOnIt() {
        let frame = CGRect(x: 250, y: 150, width: 400, height: 300)
        #expect(Closer().frame(of: frame) == frame)
        let print = frame.size, room = CGSize(width: 500, height: 600) // Narrower than the print, so there is somewhere to slide.
        let close = Closer().pinched(by: 1.5, at: .zero).slid(by: CGSize(width: 20, height: 0), print: print, room: room)
        #expect(close.frame(of: frame) == CGRect(x: 170, y: 75, width: 600, height: 450))
        #expect(close.frame(of: frame).contains(CGPoint(x: 200, y: 100)) && !close.frame(of: frame).contains(CGPoint(x: 100, y: 300)))
    }

    @Test func liftingOneFingerNeverMakesThePrintJump() {
        let print = CGSize(width: 400, height: 300), room = CGSize(width: 400, height: 600)
        var hold = CloserHold(Closer())
        hold.pinch(3, at: .zero)
        hold.slide(CGSize(width: 30, height: 10))
        let before = hold.closer(print: print, room: room)
        #expect(before.scale == 3 && before.offset.width == 30)
        hold.endPinch(before)
        #expect(hold.closer(print: print, room: room) == before && !hold.idle)
        hold.slide(CGSize(width: 50, height: 10))
        #expect(hold.closer(print: print, room: room).offset.width == 50)
        hold.endSlide(hold.closer(print: print, room: room))
        #expect(hold.idle)
    }

    // MARK: The original in the same crop

    @MainActor @Test func theOriginalIsShownInThePrintsOwnCropWithoutItsTreatment() async throws {
        let (_, model, records) = try await drawer(1, camera: "bw-rangefinder")
        let id = try #require(records.first).id
        await model.change(id) { $0.edits = Edits(); $0.edits?.aspect = 1; $0.edits?.zoom = 2; $0.edits?.brightness = -0.8 }
        let record = try #require(model.records.first)
        #expect(model.asShot(for: record) == nil)
        await model.loadAsShot(for: record)
        let original = try #require(model.asShot(for: record))
        #expect(original.width == original.height, "the square it is cropped to, not the whole picture")
        let pixels = Pixels(original)
        let coloured = stride(from: 0, to: pixels.width, by: 40).contains { x in
            stride(from: 0, to: pixels.height, by: 40).contains { y in
                let spot = pixels.rgb(x, y)
                return max(abs(spot.r - spot.g), abs(spot.g - spot.b)) > 20
            }
        }
        #expect(coloured, "in colour, though the print is not")
        // Light alone leaves the comparison as it was. A new crop needs a new one.
        await model.change(id) { $0.edits?.brightness = 0.2 }
        let brighter = try #require(model.records.first)
        #expect(model.asShot(for: brighter) != nil)
        await model.change(id) { $0.edits?.zoom = 3 }
        let nearer = try #require(model.records.first)
        #expect(model.asShot(for: nearer) == nil)
    }

    @MainActor @Test func aSlowComparisonNeverTakesThePlaceOfTheNextPrints() async throws {
        let (_, model, records) = try await drawer(2)
        let first = records[0], next = records[1]
        // The next print is ready, so its comparison is drawn while the first is still being developed.
        await model.loadLarge(for: next)
        let slow = Task { await model.loadAsShot(for: first) }
        while model.firstRender(of: first) == nil, model.large[first.id] == nil { await Task.yield() }
        await model.loadAsShot(for: next)
        await slow.value
        #expect(model.asShot(for: next) != nil)
    }

    // MARK: The next print

    @MainActor @Test func theNextPrintTheWayYouAreGoingIsReadyFirst() {
        var pile = [print(), print(), print(), print()]
        #expect(ScrapbookModel.neighbours(of: pile[1].id, heading: 1, in: pile).map(\.id) == [pile[2].id, pile[0].id])
        #expect(ScrapbookModel.neighbours(of: pile[1].id, heading: -1, in: pile).map(\.id) == [pile[0].id, pile[2].id])
        #expect(ScrapbookModel.neighbours(of: pile[0].id, heading: -1, in: pile).map(\.id) == [pile[1].id])
        pile[2] = print(file: "clip.mov")
        #expect(ScrapbookModel.neighbours(of: pile[1].id, heading: 1, in: pile).map(\.id) == [pile[0].id])
        #expect(ScrapbookModel.neighbours(of: UUID(), heading: 1, in: pile).isEmpty)
    }

    @MainActor @Test func aSixthPrintPutsAwayOnlyTheOneLongestUnseen() async throws {
        let (_, model, records) = try await drawer(6)
        model.lastViewed = records[1].id
        for record in records.prefix(5) { await model.loadLarge(for: record) }
        #expect(model.large.count == 5)
        // Seen again, so it is no longer the oldest.
        await model.loadLarge(for: records[0])
        await model.loadLarge(for: records[5])
        #expect(Set(model.large.keys) == Set([0, 1, 3, 4, 5].map { records[$0].id }), "the one in hand is never the one put away")
        // Short of memory, nothing more is drawn ahead.
        model.releasePreviews(keeping: records[1].id)
        await model.prepare(around: records[1].id, heading: 1, in: records)
        #expect(Set(model.large.keys) == [records[1].id])
        // The shortage passes, and the neighbours are got ready again.
        model.memoryRest = .zero
        model.releasePreviews(keeping: records[1].id)
        await model.prepare(around: records[1].id, heading: 1, in: records)
        #expect(Set(model.large.keys) == Set(records.prefix(3).map(\.id)))
        #expect(await model.delete(records[1]))
        #expect(model.lastViewed == nil)
    }

    @MainActor @Test func aPrintBeingGotReadyIsNotBegunAgainWhenItIsTurnedTo() async throws {
        let (_, model, records) = try await drawer(2)
        let next = records[1]
        let ahead = Task { await model.prepare(around: records[0].id, heading: 1, in: records) }
        while model.firstRender(of: next) == nil, model.large[next.id] == nil { await Task.yield() }
        let begun = model.firstRender(of: next)
        // The swipe: getting ready stops, and the page asks for the same print.
        ahead.cancel()
        let page = Task { await model.loadLarge(for: next) }
        try await Task.sleep(for: .milliseconds(5))
        let now = model.firstRender(of: next)
        #expect(now == begun || model.large[next.id] != nil)
        await page.value
        #expect(model.large[next.id] != nil && model.firstRender(of: next) == nil)
    }

    // MARK: Copies

    @Test func aSavedTickLastsOnlyAsLongAsThatCopyIsStillTrue() {
        var record = print()
        var saved = SavedCopies()
        for kind in [ScrapbookModel.CopyKind.finished, .original, .paper] { saved.add(record, as: kind) }
        record.caption = "Tonight"
        #expect(saved.has(record, as: .finished) && saved.has(record, as: .original) && !saved.has(record, as: .paper))
        record.edits = Edits()
        record.edits?.brightness = 0.5
        #expect(!saved.has(record, as: .finished) && saved.has(record, as: .original))
        #expect(!saved.has(print(), as: .original))
    }

    @Test func anotherFallOfMarksIsAnotherPaperCopy() {
        var record = print()
        record.finish = "worn"
        var saved = SavedCopies()
        saved.add(record, as: .paper)
        #expect(saved.has(record, as: .paper))
        // Nil is a print's own marks. Nought is a seed like any other.
        record.finishSeed = 0
        #expect(!saved.has(record, as: .paper))
    }

    @MainActor @Test func thePaperCopyIsThePrintAndNotJustThePicture() throws {
        let picture = try LookRenderer().print(of: print(), originalAt: fixture("scene.heic"))
        let data = try #require(PaperCopy.jpeg(of: print(), picture: picture))
        let copy = try #require(UIImage(data: data)?.cgImage)
        let pixels = Pixels(copy)
        // The pale ground it lies on reaches every corner.
        for x in [4, pixels.width - 5] { for y in [4, pixels.height - 5] { #expect(pixels.rgb(x, y).r > 225) } }
        #expect(copy.width > 1800)
        #expect(PaperCopy.scale(picture: 200, side: 14) == 3 && PaperCopy.scale(picture: 20_000, side: 14) == 6)
    }

    // MARK: Film

    @Test func theFilmFollowsTheFingerAndStopsAtItsEnds() {
        #expect(FilmTimeline.time(from: 2, pulled: 50, width: 200, length: 8) == 4)
        #expect(FilmTimeline.time(from: 2, pulled: -500, width: 200, length: 8) == 0)
        #expect(FilmTimeline.time(from: 2, pulled: 500, width: 200, length: 8) == 8)
        #expect(FilmTimeline.time(from: 2, pulled: 50, width: 0, length: 8) == 0)
        #expect(FilmTimeline.time(from: 2, pulled: 50, width: 200, length: .nan) == 0)
        #expect(FilmTimeline.clock(75.9) == "1:15" && FilmTimeline.clock(.nan) == "0:00")
        #expect(FilmTimeline.step(length: 5) == 1 && FilmTimeline.step(length: 100) == 5)
    }

    @MainActor @Test func filmNotYetMeasuredStaysWhereItIs() {
        let clip = tempDirectory().appending(path: "clip.mov")
        let reel = FilmReel(url: clip, length: 0)
        reel.jump(to: 1)
        #expect(reel.seeking == nil, "it would have gone back to the start")
        let known = FilmReel(url: clip, length: 8)
        known.jump(to: 1)
        #expect(known.seeking == 1)
    }

    @Test func onlyAClipSomebodyAskedForIsHeardOnASilencedPhone() {
        #expect(FilmSound.change(from: .ambient, aloud: true) == .playback)
        #expect(FilmSound.change(from: .playback, aloud: false) == .ambient)
        #expect(FilmSound.change(from: .ambient, aloud: false) == nil)
        // Filming has the microphone set up. A clip going away must not undo that.
        for aloud in [true, false] { #expect(FilmSound.change(from: .playAndRecord, aloud: aloud) == nil) }
    }

    // MARK: The camera on the back

    @MainActor @Test func aHandmadePrintPutsItsOwnCameraBackInTheBag() async throws {
        let root = tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = PhotoLibrary(directory: root), shelf = WorkshopShelf(root: root)
        let revision = try RecipeRevision(Data(contentsOf: fixture("gumdrop.json")))
        var record = print("workshop." + revision.id)
        record.workshopData = revision.data
        #expect(try await shelf.carriedDesigns().isEmpty)
        func tile(_ colour: UIColor) -> String {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: 360, height: 237)
            return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                colour.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }.base64EncodedString()
        }
        let red = tile(.red), blue = tile(.blue)
        let back = try await PrintCamera.putBack(record, in: shelf, library: library) { _ in red }
        #expect(back.id == revision.id)
        #expect(try await shelf.cameras().first?.illustration == Data(base64Encoded: red))
        // Doing it twice still leaves one, with the picture it has already.
        _ = try await PrintCamera.putBack(record, in: shelf, library: library) { _ in blue }
        #expect(try await WorkshopShelf(root: root).carriedDesigns().map(\.id) == ["workshop." + revision.id])
        #expect(try await shelf.cameras().first?.illustration == Data(base64Encoded: red))
        // One whose picture could not be drawn goes in without it.
        let bare = tempDirectory()
        defer { try? FileManager.default.removeItem(at: bare) }
        let other = WorkshopShelf(root: bare)
        _ = try await PrintCamera.putBack(record, in: other, library: library) { _ in nil }
        #expect(try await other.cameras().map(\.id) == [revision.id])

        // A recipe that is not the camera that took the print is refused.
        record.workshopData = nil
        #expect(PrintCamera.revision(record) == nil)
        var borrowed = print("workshop.somebody-elses")
        borrowed.workshopData = revision.data
        let stranger = borrowed
        await #expect(throws: PrintCamera.Failure.self) {
            _ = try await PrintCamera.putBack(stranger, in: shelf, library: library) { _ in nil }
        }
    }
}
