import CoreTransferable
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SnapshotDrawer

@Suite struct PhotoStripTests {
    @Test func onlyMultiplePhotosGoIntoStripsAndNoPhotoIsDropped() throws {
        let photos = (0..<17).map { index in
            PhotoRecord(id: UUID(), capturedAt: Date(timeIntervalSince1970: Double(index)), cameraID: "toy",
                        lookID: "toy", flashFired: false, dateStampOn: false, originalFilename: "\(index).heic")
        }
        var pair = Array(photos.prefix(2))
        #expect(PhotoStripSelection.group(pair).first?.footerDate.isEmpty == false)
        pair[0].captionHidden = true
        #expect(PhotoStripSelection.group(pair).first?.footerDate == "")
        var video = photos[0]
        video.duration = 1
        #expect(PhotoStripSelection.group([]).isEmpty)
        #expect(PhotoStripSelection.group([photos[0]]).isEmpty)
        #expect(PhotoStripSelection.group([video, photos[0]]).isEmpty)
        for count in 2...photos.count {
            let batch = photos.prefix(count)
            let groups = PhotoStripSelection.group(Array(batch.reversed()))
            #expect(groups.allSatisfy { (2...4).contains($0.prints.count) })
            #expect(groups.flatMap(\.prints) == Array(batch))
        }
    }

    /// Picked on its own, a print used to go out as a bare photo while the same print held went out on its paper.
    @Test func onePickedPrintGoesOutOnItsPaper() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        var record = try await library.add(original: Data(contentsOf: fixture("scene.heic")), fileExtension: "heic", capturedAt: .now,
                                           cameraID: "instant", flashFired: false, dateStampOn: false)
        record.caption = "On the dock"
        let printer = PhotoStripPrinter(library: library)
        let data = try await PickedPrint(record: record, printer: printer).exported(as: .heic)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let sheet = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        // The picture is square. The sheet has a deep margin for the writing under it.
        #expect(sheet.height > sheet.width)
        #expect(await PickedPrint(record: record, printer: printer).hasOriginal())
        try await library.delete(record.id)
        #expect(await !PickedPrint(record: record, printer: printer).hasOriginal(), "SHARE is not offered for a picture that is not here")
        await #expect(throws: (any Error).self) {
            _ = try await PickedPrint(record: record, printer: printer).onPaper()
        }
    }

    @Test func stripAndSeparatePhotosExportTheEditedPixels() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let data = try Data(contentsOf: fixture("scene.heic"))
        let time = Date(timeIntervalSince1970: 1700000000)
        let first = try await library.add(original: data, fileExtension: "heic", capturedAt: time,
                                          cameraID: "disposable", flashFired: false, dateStampOn: false)
        var edits = Edits()
        edits.aspect = 1
        let second = try await library.add(original: data, fileExtension: "heic", capturedAt: time.addingTimeInterval(1),
                                           cameraID: "bw-rangefinder", flashFired: false, dateStampOn: false, edits: edits)
        let selection = try #require(PhotoStripSelection.group([second, first]).first)
        let printer = PhotoStripPrinter(library: library)
        let strip = try await printer.make(selection)
        let stripFile = StripItem(selection: selection, printer: printer, prepared: strip.jpeg)
        let shared = try await stripFile.exported(as: .jpeg)
        #expect(shared == strip.jpeg)
        Attachment.record(shared, named: "HandMeDown Photo Strip.jpg")
        let source = try #require(CGImageSourceCreateWithData(strip.jpeg as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 1000)
        #expect(image.height == strip.preview.height)
        #expect(image.height > 1600)
        let exported = try await IndividualPrint(record: second, printer: printer).exported(as: .jpeg)
        let separate = try #require(CGImageSourceCreateWithData(exported as CFData, nil))
        let square = try #require(CGImageSourceCreateImageAtIndex(separate, 0, nil))
        #expect(square.width == square.height)
        #expect(square.width == 3000)
        #expect(try Data(contentsOf: await library.originalURL(for: second)) == data)
        // Missing film prevents the whole strip from printing, so a frame can never silently disappear.
        try await library.delete(first.id)
        await #expect(throws: (any Error).self) { try await printer.make(selection) }
    }
    @Test func aSelectedMovieTransfersItsOriginalFile() async throws {
        let library = PhotoLibrary(directory: tempDirectory())
        let source = tempDirectory().appending(path: "clip.mov")
        let bytes = Data([5, 6, 7])
        try bytes.write(to: source)
        let video = try await library.add(movieAt: source, duration: 1, capturedAt: .now, cameraID: "camcorder")
        let item = IndividualPrint(record: video, printer: PhotoStripPrinter(library: library))
        #expect(item.exportedContentTypes().contains(.quickTimeMovie))
        #expect(!item.exportedContentTypes().contains(.jpeg))
        #expect(try await item.exported(as: .quickTimeMovie) == bytes)
    }

}
