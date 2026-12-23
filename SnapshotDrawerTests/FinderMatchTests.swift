import CoreImage
import Foundation
import Testing
@testable import SnapshotDrawer

/// Photos came out brighter than the finder on the first ten cameras: their RAW was developed with all of
/// the brightening its file asks for, and nothing brought it back to what the finder had shown.
@Suite struct FinderMatchTests {
    /// The scene of a RAW file as a phone's finder would show it: the same picture, less exposed.
    static func finder(_ name: String, stops: Float) throws -> CIImage {
        let raw = try #require(CIRAWFilter(imageURL: fixture(name)))
        raw.scaleFactor = 0.25
        raw.exposure += stops
        let image = try #require(raw.outputImage)
        let drawn = try #require(LookRenderer.context.createCGImage(image, from: image.extent.integral))
        return CIImage(cgImage: drawn)
    }

    static func gap(_ a: FinderLight, _ b: FinderLight) -> Int {
        zip(a.levels, b.levels).map { abs(Int($0) - Int($1)) }.reduce(0, +) / 5
    }

    @MainActor @Test(arguments: ["pink-compact", "instant", PackCamera.storybook.rawValue])
    func aPhotoIsAsBrightAsItsFinder(_ id: String) async throws {
        let folder = tempDirectory(), name = "match-\(UUID())"
        let store = try #require(UserDefaults(suiteName: name))
        defer {
            store.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        let hardware = FakeCamera(), library = PhotoLibrary(directory: folder)
        let model = CameraModel(camera: hardware, library: library, reviewDuration: .zero,
                                defaults: store, isolatedLineup: .beta)
        model.select(id)
        try #require(model.camera.id == id)
        await model.appear()
        let scene = try Self.finder("portrait.dng", stops: -1.1)
        await hardware.send(frame: scene)
        for _ in 0..<500 where model.lcdImage == nil { try await Task.sleep(for: .milliseconds(10)) }
        await model.shutter()
        await model.disappear()
        let saved = try #require(try await library.checkedRecords().first)
        let request = saved.renderRequest, url = await library.originalURL(for: saved)
        let shown = try #require(FinderLight.measure(scene))
        for edge: CGFloat in [240, 900] {
            let print = try LookRenderer().develop(originalAt: url, longEdge: edge, development: request.development(for: saved.printLook))
            let got = try #require(FinderLight.measure(print))
            #expect(Self.gap(got, shown) <= 8, "\(id) at \(edge): finder \(shown.levels), photo \(got.levels)")
        }
    }
}

extension FinderMatchTests {
    /// Photos already in a drawer must not change when the app is updated.
    @Test func olderPhotosKeepTheBrightnessTheyWerePrintedWith() throws {
        let old = try JSONDecoder().decode(FinderLight.self, from: Data(#"{"levels":[20,60,90,120,180]}"#.utf8))
        #expect(!old.solved)
        let request = RenderRequest(flashFired: false, seed: 1, finderLight: old)
        #expect(request.development(for: PinkCompactLook()) == .standard)
        #expect(request.development(for: PackCamera.storybook.spec.look) == .pack(flash: false, light: old))
        #expect(request.plainDevelopment == .standard)
        #expect(String(describing: Optional(old)) == "Optional(SnapshotDrawer.FinderLight(levels: [20, 60, 90, 120, 180]))",
                "the name its finished picture is already kept under")
    }

    @Test func aFlashIsLeftAlone() {
        let light = FinderLight(levels: [20, 60, 90, 120, 180], match: 1)
        let request = RenderRequest(flashFired: true, seed: 1, finderLight: light)
        #expect(request.development(for: PinkCompactLook()) == .standard)
        #expect(request.plainDevelopment == .standard)
    }

    @Test func anUnreadFinderStillBringsTheRawDown() throws {
        let unread = LookRenderer.Development.finder(.forCapture(nil), quiet: false)
        let bright = try #require(FinderLight.measure(LookRenderer().develop(originalAt: fixture("portrait.dng"), longEdge: 240)))
        let print = try #require(FinderLight.measure(LookRenderer().develop(originalAt: fixture("portrait.dng"), longEdge: 240, development: unread)))
        #expect(print.levels[2] < bright.levels[2])
        #expect(unread.forSource(fixture("scene.heic")) == .standard)
    }

    /// The phone or the subject moved: the photo stays within reach of its own exposure.
    @Test func aSceneThatChangedCannotBlackOutThePhoto() throws {
        let dark = LookRenderer.Development.finder(FinderLight(levels: [1, 2, 3, 4, 5], match: 1), quiet: false)
        let print = try #require(FinderLight.measure(LookRenderer().develop(originalAt: fixture("portrait.dng"), longEdge: 240, development: dark)))
        let floor = try #require(FinderLight.measure(Self.finder("portrait.dng", stops: -1.6)))
        #expect(print.levels[2] >= floor.levels[2])
    }
}

extension FinderMatchTests {
    /// Dim and zoomed shots are kept as HEIC, already developed by the phone.
    @Test func aDimShotIsMatchedToo() throws {
        let url = fixture("scene.heic"), renderer = LookRenderer()
        let plain = try renderer.develop(originalAt: url)
        let shown = try #require(FinderLight.measure(plain.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1.25])))
        let request = RenderRequest(flashFired: false, seed: 1, finderLight: FinderLight(levels: shown.levels, match: 1))
        let print = try renderer.develop(originalAt: url, development: request.development(for: PinkCompactLook()).forSource(url))
        let got = try #require(FinderLight.measure(print)), before = try #require(FinderLight.measure(plain))
        #expect(Self.gap(got, shown) < Self.gap(before, shown))
        #expect(Self.gap(got, shown) <= 3, "\(shown.levels) \(got.levels)")
    }
}
