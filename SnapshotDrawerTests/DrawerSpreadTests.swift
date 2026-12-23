import Foundation
import SwiftUI
import Testing
@testable import SnapshotDrawer

/// How the prints are dealt out across the drawer.
@Suite struct DrawerSpreadTests {
    /// The Duo's inner screen beside the cameras, and an upright phone.
    private let duo: CGFloat = 951 - 112 - 40, phone: CGFloat = 402 - 32

    private func day(_ title: String, _ aspects: [CGFloat], label: CGFloat = 70) -> DrawerSpread.Day {
        .init(title: title, labelWidth: label, pieces: aspects.map { .init(id: UUID(), aspect: $0, sides: 10, margins: 10) })
    }

    private func spread(_ days: [DrawerSpread.Day], width: CGFloat, height: CGFloat = 120) -> DrawerSpread {
        DrawerSpread(days: days, width: width, pictureHeight: height, labelHeight: 40)
    }

    private func rowOfDay(_ number: Int, _ spread: DrawerSpread) -> Int? { spread.headings.first { $0.day == number }?.row }

    @Test func aFullRowReachesBothEdges() throws {
        for width in [duo, phone] {
            let laid = spread([day("TODAY", Array(repeating: 4 / 3, count: 24))], width: width)
            #expect(laid.frames.count == 24)
            for row in laid.rows.dropLast() {
                #expect(abs(laid.frames[row.prints.lowerBound].minX) < 0.01)
                #expect(abs(laid.frames[row.prints.upperBound - 1].maxX - width) < 0.5)
            }
        }
    }

    @Test func mixedShapesKeepOneHeightAndTheirOwnProportions() {
        let shapes: [CGFloat] = [4 / 3, 3 / 4, 1, 2.39, 9 / 16, 4 / 3, 1, 3 / 4, 1.85, 4 / 3]
        let laid = spread([day("TODAY", shapes)], width: duo)
        for row in laid.rows {
            for index in row.prints {
                let picture = CGSize(width: laid.frames[index].width - 10, height: laid.frames[index].height - 10)
                #expect(abs(picture.width / picture.height - shapes[index]) < 0.001)
                #expect(abs(laid.frames[index].height - laid.frames[row.prints.lowerBound].height) < 0.001)
            }
        }
        for frame in laid.frames { #expect(frame.minX > -0.01 && frame.maxX <= duo + 0.5) }
        #expect(laid.height >= laid.frames.map(\.maxY).max()! - 0.01)
    }

    @Test func onlyADayOfOneOrTwoPrintsSharesItsRow() {
        for (count, shares) in [(1, true), (2, true), (3, false)] {
            let laid = spread([day("TODAY", Array(repeating: 4 / 3, count: count)), day("YESTERDAY", [4 / 3])], width: duo)
            #expect((rowOfDay(0, laid) == rowOfDay(1, laid)) == shares, "after \(count)")
        }
    }

    @Test func aMonthOfOneADayFillsTheWoodInsteadOfAColumn() {
        let laid = spread((0..<30).map { day("DAY \($0)", [4 / 3]) }, width: duo)
        #expect(laid.rows.count <= 8, "it used to take thirty rows")
        #expect(laid.headings.count == 30)
    }

    @Test func datesNeverRunIntoEachOtherOrOffTheEdge() {
        // Small prints under long dates: the dates need more room than the prints do.
        for width in [duo, phone] {
            let laid = spread((0..<20).map { day("MON, DEC \($0), 2026", [3 / 4], label: 150) }, width: width, height: 63)
            for row in laid.rows.indices {
                let dates = laid.headings.filter { $0.row == row }.sorted { $0.x < $1.x }
                for (one, next) in zip(dates, dates.dropFirst()) { #expect(one.x + 150 <= next.x + 0.01) }
                #expect(dates.allSatisfy { $0.x >= 0 && $0.x + 150 <= width + 0.01 })
            }
        }
    }

    @Test func printsStandClearOfTheDatesAbove() {
        let laid = spread([day("TODAY", [1, 1]), day("YESTERDAY", Array(repeating: 1, count: 9))], width: duo)
        for heading in laid.headings {
            for index in laid.rows[heading.row].prints { #expect(laid.frames[index].minY >= heading.y + 40 - 0.01) }
        }
    }

    @Test func onePrintNeverBecomesAPoster() {
        let laid = spread([day("TODAY", [4 / 3])], width: duo)
        #expect(laid.frames[0].width < 220)
        // The largest pinch on an upright phone is still kept inside it.
        let largest = spread([day("TODAY", [4 / 3, 2.39])], width: phone, height: 430 * 0.75)
        #expect(largest.frames.allSatisfy { $0.maxX <= phone + 0.5 })
    }

    @Test func onlyRowsInViewAreDrawnAndEveryPrintCanBeFound() throws {
        let laid = spread([day("TODAY", Array(repeating: 4 / 3, count: 500))], width: duo)
        let rows = laid.rows(from: 1000, to: 1600)
        #expect(!rows.isEmpty && rows.count < 8)
        for row in laid.rows.indices {
            #expect(rows.contains(row) == (laid.rows[row].bottom >= 1000 && laid.rows[row].top <= 1600))
        }
        #expect(laid.prints(in: rows).count < 60)
        #expect(laid.rows(from: 1_000_000, to: 1_000_100).isEmpty)
        for index in stride(from: 0, to: 500, by: 37) {
            #expect(laid.print(at: CGPoint(x: laid.frames[index].midX, y: laid.frames[index].midY)) == index)
        }
        // A sweep that runs off the wood still has a print nearest to it.
        #expect(laid.print(at: CGPoint(x: -50, y: -50)) == 0)
        #expect(laid.print(at: CGPoint(x: 5000, y: 1_000_000)) == 499)
    }

    @Test func anEmptyDrawerHasNothingInIt() {
        let laid = spread([], width: duo)
        #expect(laid.rows.isEmpty && laid.height == 0 && laid.print(at: .zero) == nil)
        #expect(laid.prints(in: laid.rows(from: 0, to: 600)).isEmpty)
    }
}

@Suite struct DrawerRoomTests {
    @Test func theCamerasStandBesideThePrintsOnlyWhereThereIsWidth() {
        for width: CGFloat in [951, 834, 874, 744, 667] { #expect(DrawerRoom.besides(width: width)) }
        for width: CGFloat in [320, 375, 402, 440] { #expect(!DrawerRoom.besides(width: width)) }
    }

    @Test func anOpenDuoStandsUprightEitherWay() {
        #expect(OrientationLock.free(pad: false, hinge: true).contains(.portraitUpsideDown))
        #expect(OrientationLock.free(pad: true, hinge: false).contains(.portraitUpsideDown))
        #expect(!OrientationLock.free(pad: false, hinge: false).contains(.portraitUpsideDown), "a plain phone has an island at the top")
        let allowed = Bundle.main.object(forInfoDictionaryKey: "UISupportedInterfaceOrientations") as? [String]
        #expect(allowed?.contains("UIInterfaceOrientationPortraitUpsideDown") == true)
        // The inner screen turns freely only for an app that does not insist on the full screen.
        let full = NSDictionary(contentsOf: Bundle.main.bundleURL.appending(path: "Info.plist"))
        #expect(full?["UIRequiresFullScreen"] as? Bool == false)
        #expect(full?["UIRequiresFullScreen~ipad"] as? Bool == true)
    }
}

@MainActor @Suite struct DrawerFloorTests {
    private func record(_ change: (inout PhotoRecord) -> Void = { _ in }) -> PhotoRecord {
        let id = UUID()
        var record = PhotoRecord(id: id, capturedAt: .now, cameraID: "toy", lookID: "toy", flashFired: false,
                                 dateStampOn: false, originalFilename: "\(id).heic")
        change(&record)
        return record
    }

    /// The layout reserves exactly the paper the print is then drawn on.
    @Test func thePaperRoomMatchesThePrintAsDrawn() {
        let prints = [record(), record { $0.caption = "Hello" }, record { $0.lookID = "instant" }, record { $0.duration = 4 },
                      record { $0.duration = 4; $0.caption = "Hello" }, record { $0.finish = "wide" },
                      record { $0.caption = "Hello"; $0.captionHidden = true }]
        for print in prints {
            let room = PrintCard.paperRoom(print), picture: CGFloat = 120
            let width = picture * print.expectedAspect + room.sides
            let card = UIHostingController(rootView: PrintCard(record: print).frame(width: width).fixedSize())
            #expect(abs(card.sizeThatFits(in: CGSize(width: 900, height: 900)).height - (picture + room.margins)) < 1.5, "\(print.lookID)")
        }
    }

    /// Before its picture has been read back, an upright print fills the upright place kept for it.
    @Test func theBlankIsTheShapeOfThePlaceKeptForIt() {
        let print = record(), room = PrintCard.paperRoom(print), width: CGFloat = 120
        PrintShapes.shared.hold(false)
        PrintShapes.shared.learn(print, size: CGSize(width: 540, height: 720))
        let card = UIHostingController(rootView: PrintCard(record: print).frame(width: width + room.sides).fixedSize())
        let height = card.sizeThatFits(in: CGSize(width: 900, height: 900)).height, upright: CGFloat = 160
        #expect(abs(height - (upright + room.margins)) < 1.5)
    }

    @Test func anUprightPictureIsLaidOutUprightFromThenOn() {
        let file = tempDirectory().appending(path: "shapes.json")
        let shapes = PrintShapes(file: nil), upright = record(), usual: CGFloat = 4 / 3
        #expect(abs(shapes.aspect(of: upright) - usual) < 0.0001)
        shapes.learn(upright, size: CGSize(width: 720, height: 540))
        #expect(shapes.revision == 0, "just as expected: nothing to lay out again")
        shapes.learn(upright, size: CGSize(width: 540, height: 720))
        #expect(shapes.revision == 1)
        #expect(shapes.aspect(of: upright) == 0.75)
        shapes.learn(upright, size: CGSize(width: 540, height: 720))
        #expect(shapes.revision == 1)
        var turned = upright
        turned.edits = Edits()
        turned.edits?.quarterTurns = 1
        #expect(abs(shapes.aspect(of: turned) - usual) < 0.0001, "turned since, so it has to be looked at again")
        turned.edits?.aspect = 1
        #expect(shapes.aspect(of: turned) == 1)
        shapes.keep(only: [])
        #expect(abs(shapes.aspect(of: upright) - usual) < 0.0001)
        #expect(abs(PrintShapes(file: file).aspect(of: upright) - usual) < 0.0001, "a missing file is not a problem")
    }

    @Test func shapesLearnedTogetherDealThePrintsOutOnceAndWaitForTheDrawerToLieStill() {
        let shapes = PrintShapes(file: nil), a = record(), b = record(), tall = CGSize(width: 540, height: 720)
        shapes.learn([(record: a, size: tall), (record: b, size: tall)])
        #expect(shapes.revision == 1 && shapes.aspect(of: a) == 0.75 && shapes.aspect(of: b) == 0.75)
        let c = record(), d = record()
        shapes.hold(true)
        shapes.learn(c, size: tall)
        shapes.learn(d, size: tall)
        #expect(shapes.revision == 1 && shapes.aspect(of: c) == 4 / 3, "not while a finger is moving it")
        shapes.hold(false)
        #expect(shapes.revision == 2 && shapes.aspect(of: c) == 0.75 && shapes.aspect(of: d) == 0.75)
        shapes.hold(false)
        #expect(shapes.revision == 2)
    }

    @Test func shapesLearnedAboveLeaveThePrintsInViewWhereTheyWere() throws {
        for gone in [false, true] {
            let ground = DrawerFloor(), shapes = PrintShapes(file: nil)
            let records = (0..<200).map { _ in record() }
            let layout = DrawerLayout(records: records, key: .init(camera: nil, starred: false, calendar: .current, today: .now))
            func lay() -> DrawerSpread { ground.lay(layout, width: 370, pictureHeight: 120, scale: 1, shapes: shapes) }
            let before = lay(), kept = layout.order[100], frame = try #require(ground.frame(of: kept))
            // The view is 600 high. Gone to, the print is in the middle; otherwise it is the topmost.
            let below: CGFloat = gone ? 200 : 0
            ground.viewport = CGRect(x: 0, y: frame.minY - below, width: 370, height: 600)
            if gone { ground.keeping = kept }
            shapes.learn(records.map { (record: $0, size: CGSize(width: 540, height: 720)) })
            let after = lay(), moved = try #require(ground.frame(of: kept)), rest = try #require(ground.rest)
            #expect(after.height < before.height)
            // Without a print gone to, the topmost in view is whichever comes first in that row.
            let top = gone ? kept : try #require(before.rows.first { $0.prints.contains(100) }.map { before.ids[$0.prints.lowerBound] })
            let there = try #require(ground.frame(of: top))
            #expect(abs(there.minY - rest - below) < 0.5)
            #expect(ground.viewport.minY == rest)
            #expect(DrawerFloor.shows(moved, in: ground.viewport), "and it can still be seen")
            _ = lay()
            #expect(ground.rest == rest)
        }
    }

    /// The cameras coming out make the prints' room narrower; turning the phone changes it more.
    @Test func aNewWidthLeavesThePrintsInViewWhereTheyWere() throws {
        let ground = DrawerFloor(), shapes = PrintShapes(file: nil), records = (0..<200).map { _ in record() }
        let layout = DrawerLayout(records: records, key: .init(camera: nil, starred: false, calendar: .current, today: .now))
        func lay(_ width: CGFloat) -> DrawerSpread { ground.lay(layout, width: width, pictureHeight: 120, scale: 1, shapes: shapes) }
        for next: CGFloat in [799, 629, 911, 370] {
            let before = lay(911), row = before.rows[before.rows.count / 2]
            let top = before.ids[row.prints.lowerBound], frame = try #require(ground.frame(of: top))
            ground.viewport = CGRect(x: 0, y: frame.minY - 6, width: 911, height: 600)
            guard next != 911 else { continue }
            _ = lay(next)
            let rest = try #require(ground.rest), there = try #require(ground.frame(of: top))
            #expect(abs(there.minY - rest - 6) < 0.5, "\(next)")
        }
        // At the top it stays at the top.
        _ = lay(911)
        ground.viewport = CGRect(x: 0, y: 0, width: 911, height: 600)
        _ = lay(799)
        #expect(ground.rest == nil)
    }

    @Test func theTopOfTheDrawerStaysTheTop() {
        let ground = DrawerFloor(), shapes = PrintShapes(file: nil), records = (0..<40).map { _ in record() }
        let layout = DrawerLayout(records: records, key: .init(camera: nil, starred: false, calendar: .current, today: .now))
        _ = ground.lay(layout, width: 370, pictureHeight: 120, scale: 1, shapes: shapes)
        ground.viewport = CGRect(x: 0, y: -2, width: 370, height: 600)
        shapes.learn(records[0], size: CGSize(width: 540, height: 720))
        _ = ground.lay(layout, width: 370, pictureHeight: 120, scale: 1, shapes: shapes)
        #expect(ground.rest == nil)
    }

    @Test func aHeldPrintHasToShowAllOfItself() {
        let view = CGRect(x: 0, y: 1000, width: 370, height: 500)
        #expect(DrawerFloor.showsWhole(CGRect(x: 0, y: 1200, width: 160, height: 130), in: view))
        #expect(!DrawerFloor.showsWhole(CGRect(x: 0, y: 1415, width: 160, height: 130), in: view), "its caption is behind the tray")
        #expect(DrawerFloor.showsWhole(CGRect(x: 0, y: 0, width: 160, height: 130), in: CGRect(x: 0, y: -2, width: 370, height: 500)))
        #expect(DrawerFloor.showsWhole(CGRect(x: 0, y: 900, width: 370, height: 700), in: view), "too tall to show whole")
    }

    @Test func aPinchIsFoundOnTheWoodWhereverTheViewBegins() {
        let ground = DrawerFloor()
        ground.pinchCorner = CGPoint(x: 0, y: 150)
        ground.woodCorner = CGPoint(x: 16, y: -850)
        #expect(ground.place(ofPinch: CGPoint(x: 116, y: 200)) == CGPoint(x: 100, y: 1200))
    }

    @Test func aPrintCountsAsInViewOnlyWhenMostOfItShows() {
        let view = CGRect(x: 0, y: 1000, width: 800, height: 500)
        #expect(DrawerFloor.shows(CGRect(x: 0, y: 1100, width: 160, height: 130), in: view))
        #expect(!DrawerFloor.shows(CGRect(x: 0, y: 900, width: 160, height: 130), in: view))
        #expect(!DrawerFloor.shows(CGRect(x: 0, y: 4000, width: 160, height: 130), in: view))
        #expect(DrawerFloor.shows(CGRect(x: 0, y: 900, width: 700, height: 800), in: view), "taller than the view")
    }

    @Test func aPinchDealsOutTheSamePrintsAgainAndAChangeIsNoticed() {
        let ground = DrawerFloor(), shapes = PrintShapes(file: nil)
        let records = (0..<12).map { _ in record() }
        let key = DrawerLayout.Key(camera: nil, starred: false, calendar: .current, today: .now)
        let layout = DrawerLayout(records: records, key: key)
        let small = ground.lay(layout, width: 800, pictureHeight: 80, scale: 1, shapes: shapes)
        let big = ground.lay(layout, width: 800, pictureHeight: 160, scale: 1, shapes: shapes)
        #expect(small.ids == layout.order && big.ids == layout.order)
        #expect(big.rows.count > small.rows.count)
        shapes.learn(records[0], size: CGSize(width: 540, height: 720))
        let learned = ground.lay(layout, width: 800, pictureHeight: 160, scale: 1, shapes: shapes)
        #expect(learned.frames[0].width < big.frames[0].width)
        #expect(ground.frame(of: records[0].id) == learned.frames[0])
        #expect(ground.frame(of: UUID()) == nil)
    }

    @Test func starsAndACameraAreCountedTogether() {
        let records = [record { $0.starred = true }, record(), record { _ in }] + [
            PhotoRecord(id: UUID(), capturedAt: .now, cameraID: "tough", lookID: "toy", flashFired: false, dateStampOn: false, originalFilename: "a.heic")
        ]
        let all = DrawerSifting(records: records, camera: nil, starredOnly: false)
        #expect(all.all == 4 && all.starred == 1 && all.cameras == ["toy": 3, "tough": 1])
        let stars = DrawerSifting(records: records, camera: "tough", starredOnly: true)
        #expect(stars.starred == 0, "the camera chosen has no star")
        #expect(stars.cameras == ["toy": 1])
    }

    @Test func aDayIsPickedWholeThenPutDownWhole() {
        let a = UUID(), b = UUID(), other = UUID()
        var picked: Set<UUID> = [a, other]
        picked = DrawerPicks.toggling([a, b], in: picked)
        #expect(picked == [a, b, other], "some of it picked means pick the rest")
        picked = DrawerPicks.toggling([a, b], in: picked)
        #expect(picked == [other], "and what was picked elsewhere stays")
        #expect(!DrawerPicks.has([], in: picked))
    }

    @Test func theLineOverThePrintsSaysWhatIsLeftOut() {
        #expect(DrawerWords.count(photos: 1, videos: 0) == "1 picture")
        #expect(DrawerWords.count(photos: 3, videos: 2) == "3 pictures · 2 videos")
        #expect(DrawerWords.sifted(camera: "Pixie P80", starredOnly: true, shown: 2, of: 40) == "Starred, Pixie P80 · 2 of 40")
        #expect(DrawerWords.nothing(camera: "Pixie P80", starredOnly: true) == "Nothing starred from the Pixie P80.")
    }

    @Test func aCameraIsPhotographedAgainOnlyWhenItLooksDifferent() {
        #expect(CameraStills.key("toy", wear: 1, hinge: true) == CameraStills.key("toy", wear: 1, hinge: true))
        #expect(CameraStills.key("toy", wear: 1, hinge: true) != CameraStills.key("toy", wear: 2, hinge: true))
        #expect(CameraStills.key("toy", wear: 1, hinge: true) != CameraStills.key("toy", wear: 1, hinge: false))
    }

    @Test func aPictureThatWouldNotComeIsTriedAgainLaterButNotForEver() {
        let stills = CameraStills(), start = Date(timeIntervalSince1970: 1_000_000)
        #expect(stills.needs("toy", now: start))
        stills.miss("toy", now: start)
        #expect(!stills.needs("toy", now: start.addingTimeInterval(5)), "the next camera has its turn")
        #expect(stills.needs("toy", now: start.addingTimeInterval(CameraStills.rest)))
        for _ in 1..<CameraStills.tries { stills.miss("toy", now: start) }
        #expect(!stills.needs("toy", now: start.addingTimeInterval(86_400)))
    }

    @Test func aSmallStandInIsShownButStillWantsReplacing() {
        let stills = CameraStills(), camera = "workshop.stand-in"
        stills.standIn(UIImage(), for: camera)
        #expect(stills.picture(of: camera) != nil)
        #expect(!stills.needs(camera))
        #expect(stills.needs(camera, now: Date.now.addingTimeInterval(CameraStills.rest + 1)))
    }

    @Test func aScuffedCameraKeepsItsOldPictureUntilTheNextIsReady() {
        let new = CameraStills.key("toy", wear: 3, hinge: true)
        let older = CameraStills.key("toy", wear: 1, hinge: true) + ".png", old = CameraStills.key("toy", wear: 2, hinge: true) + ".png"
        let others = [CameraStills.key("toy", wear: 3, hinge: false) + ".png", CameraStills.key("toy-wide", wear: 3, hinge: true) + ".png"]
        #expect(CameraStills.file(for: "toy", key: new, among: others) == nil)
        #expect(CameraStills.file(for: "toy", key: new, among: others + [older, old]) == old)
        #expect(CameraStills.file(for: "toy", key: new, among: others + [old, new + ".png"]) == new + ".png")
    }
}
