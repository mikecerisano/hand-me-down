import SwiftUI
import CoreImage
import ImageIO

/// Only the shell and its layout cross from the builder. Sensor frames stay native.
struct WorkshopShell {
    let revision: RecipeRevision
    let recipe: WorkshopRecipe
    let image: UIImage
    let flashArt: UIImage?
    let finder: CGRect
    let shutter: CGRect
    struct Control: Identifiable {
        let id: String
        let bounds: CGRect
    }
    let controls: [Control]

    struct Part: Decodable { let kind: String; let x, y, size: CGFloat; let shape: String? }

    /// Where the picture and the shutter will be, worked out from the recipe before the body is painted.
    /// The half sizes are the ones body.js draws.
    static func places(for revision: RecipeRevision) -> (finder: CGRect, shutter: CGRect) {
        let parts = (try? captureParts(for: revision, defaults: nil)) ?? []
        let usual = usualPlaces(for: (try? WorkshopRecipe(json: revision.data))?.body)
        func box(_ kind: String, _ usual: Part, _ half: (Part) -> CGSize) -> CGRect {
            let part = parts.first { $0.kind == kind } ?? usual
            let w = half(part).width * part.size / 100, h = half(part).height * part.size / 100
            return CGRect(x: part.x - w, y: part.y - h, width: 2 * w, height: 2 * h)
        }
        let finder = box("Finder", usual.finder) { part in
            switch part.shape {
            case "Wide": CGSize(width: 325, height: 135)
            case "Square": CGSize(width: 227, height: 227)
            default: CGSize(width: 312, height: 227)
            }
        }
        let shutter = box("Shutter", usual.shutter) { _ in
            CGSize(width: 69, height: 69)
        }
        return (finder, shutter)
    }

    /// Only designs from before movable parts have none of their own, and those came in three bodies.
    /// The same places as `standard` in layout.js.
    private static func usualPlaces(for body: String?) -> (finder: Part, shutter: Part) {
        switch body {
        case "Instant": (Part(kind: "Finder", x: 439, y: 362, size: 90, shape: "Square"),
                         Part(kind: "Shutter", x: 957, y: 212, size: 148, shape: nil))
        case "Rangefinder": (Part(kind: "Finder", x: 610, y: 466, size: 102, shape: nil),
                             Part(kind: "Shutter", x: 1073, y: 96, size: 85, shape: nil))
        default: (Part(kind: "Finder", x: 388, y: 462, size: 98, shape: nil),
                  Part(kind: "Shutter", x: 1060, y: 100, size: 85, shape: nil))
        }
    }

    static func captureParts(for revision: RecipeRevision, defaults: String?) throws -> [Part] {
        struct Layout: Decodable { let parts: [Part]? }
        let decoder = JSONDecoder()
        if let parts = try decoder.decode(Layout.self, from: revision.data).parts { return parts }
        // Only validated v3 revisions lack explicit parts. Check the renderer’s
        // standard layout separately so prints keep their original camera ID.
        guard let defaults, defaults.utf8.count <= 8192 else { throw ProofError.badFrame }
        let data = Data(defaults.utf8)
        try WorkshopRecipe.validateParts(JSONSerialization.jsonObject(with: data), latest: false)
        return try decoder.decode([Part].self, from: data)
    }

    init(_ payload: [String:String]) throws {
        let revision = try RecipeRevision(Data((payload["recipe"] ?? "").utf8))
        self.revision = revision
        recipe = try WorkshopRecipe(json: revision.data)
        guard let text = payload["body"], text.utf8.count < 6_000_000,
              let data = Data(base64Encoded:text),
              let source = CGImageSourceCreateWithData(data as CFData,nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
              props[kCGImagePropertyPixelWidth as String] as? Int == 1200,
              props[kCGImagePropertyPixelHeight as String] as? Int == 790,
              let shell = CGImageSourceCreateImageAtIndex(source,0,nil) else { throw ProofError.badFrame }
        image = UIImage(cgImage:shell)
        func rect(_ key:String) throws -> CGRect {
            let v = try JSONDecoder().decode([CGFloat].self,from:Data((payload[key] ?? "").utf8))
            guard v.count == 4, v.allSatisfy(\.isFinite), v[2] > 0, v[3] > 0 else { throw ProofError.badFrame }
            let rect = CGRect(x:v[0],y:v[1],width:v[2],height:v[3])
            guard CGRect(x:0,y:0,width:1200,height:790).contains(rect) else { throw ProofError.badFrame }
            return rect
        }
        finder = try rect("finder")
        shutter = try rect("shutter")
        let parts = try Self.captureParts(for: revision, defaults: payload["defaultParts"])
        // Legacy bodies with both pieces keep their artwork. Only the
        // switch is interactive when present.
        let hasSwitch = parts.contains { $0.kind == "Flash" }
        let light = hasSwitch ? "Flash" : "Flashbulb"
        if parts.contains(where: { $0.kind == light }) {
            guard let encoded = payload["flashArt"], encoded.utf8.count < 200_000,
                  let bytes = Data(base64Encoded: encoded), let art = UIImage(data: bytes),
                  let size = WorkshopRecipe.dimensions[light],
                  art.size == CGSize(width: 2*size.0, height: 2*size.1) else { throw ProofError.badFrame }
            flashArt = art
        } else { flashArt = nil }
        controls = parts.flatMap { part -> [Control] in
            let name = part.kind
            guard let dimensions = WorkshopRecipe.dimensions[name],
                  [light, "Flip", "Play", "Timer", "Grid", "Zoom", "Focus", "Record"].contains(name)
            else { return [] }
            let w = CGFloat(dimensions.0) * part.size / 100
            let h = CGFloat(dimensions.1) * part.size / 100
            let box = CGRect(x: part.x-w, y: part.y-h, width: 2*w, height: 2*h)
            if name == "Zoom" {
                let halves = box.divided(atDistance: w, from: .minXEdge)
                return [Control(id: "Wide", bounds: halves.slice), Control(id: "Tele", bounds: halves.remainder)]
            }
            return [Control(id: name, bounds: box)]
        }
    }
}

// Only the LCD observes individual frames. The shell, controls and toolbar
// need an update when the shutter becomes usable, not for every pixel change.
@MainActor @Observable private final class FinderDisplay {
    @ObservationIgnored var meter: (frame: CameraFrame, shown: ContinuousClock.Instant)?
    var image: CGImage?
    var ready = false

    func clear() {
        ready = false
        meter = nil
        image = nil
    }
}

private struct WorkshopLCD: View {
    let display: FinderDisplay
    var body: some View {
        Color.black.overlay {
            if let image = display.image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            }
        }.accessibilityHidden(true)
    }
}

struct WorkshopCapture: View {
    enum Destination { case edit, drawer, camera }
    let shell: WorkshopShell
    let library: PhotoLibrary
    let scene: UIWindowScene
    let trial: HingeRouting
    let bag: WorkshopTryBag
    let leave: (Destination, Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var leaving = false
    // This UIHostingController is presented by UIKit. It has its own SwiftUI
    // environment, so follow the presenting window's actual activation state.
    @State private var active = false
    @State private var source: (any CameraCapturing)?
    @State private var turn: ScreenTurn = .landscapeRight
    @State private var display = FinderDisplay()
    @State private var finder: WorkshopFinder?
    @State private var quickRetake = false
    #if DEBUG && targetEnvironment(simulator)
    @State private var cameraStarts = 0
    #endif
    @State private var printImage: CGImage?
    @State private var busy = false
    @State private var dim = false
    @State private var holdStill = false
    @State private var retry = 0
    @State private var error: String?
    /// Only Settings can give the camera back. Trying again would fail the same way.
    @State private var denied = false
    @State private var status = "Starting camera…"
    @State private var saved = false
    @State private var saveFailed = false
    // Keep just one shot until its original has reached the library or the
    // photographer explicitly discards it, even if the Duo opens mid-save.
    @State private var pending: (original: CapturedOriginal, date: Date, light: FinderLight?)?
    @State private var discardPending = false
    @State private var switching = false
    @State private var flipping = false
    @State private var zoomTarget: CGFloat?
    @State private var flash = false
    @State private var grid = false
    @State private var focusLocked = false
    @State private var front = false
    @State private var zoom: CGFloat = 1
    @State private var timer = false
    @State private var seconds = 0
    @State private var countdown: Task<Void, Never>?
    @State private var sequence = CaptureSequence()
    /// Nil until the bag has been read.
    @State private var place: BagPlace?
    /// Reading the bag failed. Adding looks again first, so it never guesses.
    @State private var bagUnread = false
    @State private var offer: BagOffer?
    @State private var adding = false
    /// Leaving with this camera to film. A shot started now would hold it back.
    @State private var pickingUp = false
    /// It is in the bag. Go as soon as nothing is being taken or saved.
    @State private var readyToFilm = false

    private var onCover: Bool { trial.phase == .cover }
    private var canShoot: Bool {
        pending == nil && display.ready && !switching && !busy && !saved && active && error == nil &&
            !leaving && !pickingUp && offer == nil && trial.phase != .returning
    }

    // Never tear down a capture or a lens change in flight. Reevaluate
    // when it completes, including a quick second fold during a save.
    // The editor is told on the way out whether this camera was added, so wait for that too.
    private var nextExit: Destination? {
        guard pending == nil, !busy, !switching, !adding else { return nil }
        if readyToFilm { return .camera }
        return trial.phase == .returning ? .edit : nil
    }

    private var metering: Bool { canShoot && !flash }

    private var framing: Edits {
        var e = Edits()
        e.aspect = shell.recipe.aspect
        return e
    }

    var body: some View {
        VStack(spacing:6) {
            if onCover {
                HStack(spacing: 12) {
                    Text("WORKSHOP").modifier(Taped(tape: .red, size: 12, lean: -1))
                        .accessibilityIdentifier("workshop-cover")
                    Text(shell.recipe.name).font(.subheadline.bold()).lineLimit(1)
                    Spacer()
                    Text("Open to edit").font(.footnote)
                }.padding(.horizontal, 10).padding(.top, 5)
            } else {
                HStack {
                    Button { close(.edit) } label: {
                        Label("Edit", systemImage:"chevron.left").frame(minWidth:50,minHeight:44)
                    }.accessibilityIdentifier("workshop-edit")
                    Spacer()
                    Text(shell.recipe.name).font(.headline).lineLimit(1)
                    Spacer()
                    addButton
                    Button { close(.drawer) } label: {
                        Text("Drawer").frame(minWidth:64,minHeight:44)
                    }
                }.disabled(busy || switching || adding || pending != nil)
            }
            GeometryReader { box in
                let scale = min(box.size.width/1200,box.size.height/790)
                WorkshopFace(shell: shell, scale: scale, flash: flash, grid: grid, timer: timer,
                             front: front, focusLocked: focusLocked, canShoot: canShoot,
                             playLabel: onCover ? "How to open the drawer" : "Open drawer",
                             shutterValue: shutterValue, pressShutter: pressShutter, activate: activate,
                             controlsDisabled: { rocker in
                                 !active || busy || pending != nil || saved || seconds > 0 || (switching && !(rocker && zoomTarget != nil)) || !display.ready
                             }, toggleVideo: { activate("Record") }) {
                    WorkshopLCD(display: display)
                        .overlay(alignment: .bottom) {
                            if holdStill || (metering && dim) {
                                let size = max(10, min(19, 26 * scale))
                                LowLightCue(holding: holdStill,
                                            font: .system(size: size, weight: .bold, design: .monospaced),
                                            size: size)
                                    .padding(.bottom, size * 0.6)
                            }
                        }
                }
                .opacity(saved && printImage != nil ? 0 : 1)
                .allowsHitTesting(!saved).accessibilityHidden(saved)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .overlay {
                    if let printImage, saved {
                        Image(decorative:printImage,scale:1).resizable().scaledToFit()
                            .padding(10).background(.white).shadow(radius:8).padding(10)
                            .transition(.scale(scale: 0.96).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: saved)
            }
            HStack {
                if busy {ProgressView().tint(.white)}
                if pending != nil && !busy {
                    Text("Photo didn’t save.").lineLimit(2)
                    Button("Retry save") { take() }.frame(minHeight: 44)
                    Button("Discard") { discardPending = true }.frame(minHeight: 44)
                        .confirmationDialog("Discard this unsaved photo?", isPresented: $discardPending, titleVisibility: .visible) {
                            Button("Discard photo", role: .destructive) {
                                pending = nil
                                saveFailed = false
                                status = "Photo discarded"
                            }
                        }
                } else {
                    Text(holdStill ? "Hold still" : (error ?? status)).lineLimit(3).minimumScaleFactor(0.75)
                    if error != nil && !busy {
                        if denied {
                            Button("Open Settings") { OrientationLock.openSettings() }.frame(minHeight:44)
                        } else {
                            Button("Retry"){retry += 1}.frame(minHeight:44)
                        }
                    }
                }
                // The closed phone has no toolbar. Offer the bag between shots.
                if offersBagOnCover { addButton }
                if saved {
                    Button("Again") {
                        printImage = nil
                        saved = false
                        quickRetake = false
                        status = "Starting camera…"
                    }.frame(minHeight:44)
                }
            }.frame(minHeight: onCover && !saved && error == nil ? 22 : 44)
        }
        .padding(.horizontal,12).foregroundStyle(.white).tint(.yellow)
        .disabled(leaving || (trial.phase == .returning && pending == nil))
        .background(CaptureButtonBridge { phase in
            if phase == .down && canShoot { pressShutter() }
        })
        .background(Color(red:0.06,green:0.16,blue:0.13).ignoresSafeArea())
        .background {
            // A full-screen presentation can detach the presenting view.
            // Keep listening on the camera itself while the editor is covered.
            if DebugOverrides.hinge == nil, Device.hasHinge, #available(iOS 27.1, *) {
                HingeReader(onReading: trial.hingeChanged)
            }
        }
        #if DEBUG && targetEnvironment(simulator)
        // Some Duo runtimes report a hinge but reject XCUIDevice hinge writes.
        .overlay(alignment: .bottomTrailing) {
            if DebugOverrides.hinge == .fullyOpen && UserDefaults.standard.bool(forKey: "testTrialHinge") {
                Button(onCover ? "Unfold" : "Fold") {
                    trial.hingeChanged(onCover ? .fullyOpen : .closed)
                }.frame(minHeight: 44).accessibilityIdentifier("simulate-hinge")
            }
        }
        #endif
        .background(TurnReader { next in
            turn=next
            if let source {Task {await source.turned(to:next)}}
        })
        .modifier(BagQuestion(offer: $offer) { choice, film in keep(replacing: choice.replacing, film: film) })
        .task { await lookInBag() }
        .onAppear { active = scene.activationState == .foregroundActive }
        .task(id: metering) {
            guard metering, let source else { dim = false; return }
            await LowLightCue.monitor($dim) { await source.needsHoldingStill }
        }
        .onChange(of: onCover, initial: true) { wasCover, cover in
            if cover { OrientationLock.set(OrientationLock.camera) }
            else if wasCover { OrientationLock.set(OrientationLock.free) }
        }
        .onChange(of: nextExit, initial: true) { _, exit in
            if let exit { close(exit) }
        }
        .onDisappear {
            cancelTimer()
            if onCover { OrientationLock.set(OrientationLock.free) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification, object: scene)) { _ in
            active = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification, object: scene)) { _ in
            cancelTimer()
            quickRetake = false
            active = false
        }
        // A brief review needn't renegotiate camera access and focus. Stop
        // the session if the print stays up, and immediately on background.
        .task(id: quickRetake) {
            guard quickRetake else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            quickRetake = false
        }
        .task(id: Run(active: active && (!saved || quickRetake), retry: retry)) {
            if active && !saved {
                await sequence.run {
                    if !saved {await start()}
                }
            }
        }
    }

    private struct Run: Equatable {let active: Bool; let retry: Int}

    private func start() async {
        error=nil
        denied=false
        display.clear()
        status="Starting camera…"
        #if targetEnvironment(simulator) && DEBUG
        let camera: any CameraCapturing = DemoCamera()
        #else
        let camera: any CameraCapturing = DeviceCamera(workshopCapture:true, followsHorizon:Device.hasHinge)
        #endif
        let access = await camera.access()
        let allowed = access == .undetermined ? await camera.requestAccess() : access
        guard !Task.isCancelled else {return}
        guard allowed == .allowed else {
            denied=true
            error="Allow Camera in Settings to try your design."
            return
        }
        source=camera
        let renderer = finder ?? WorkshopFinder(WorkshopLook(id:"workshop."+shell.revision.id,recipe:shell.recipe),edits:framing)
        finder = renderer
        do {
            await camera.turned(to:turn)
            try Task.checkCancellation()
            try await camera.start()
            #if DEBUG && targetEnvironment(simulator)
            cameraStarts += 1
            #endif
            try Task.checkCancellation()
            // A new session starts on the rear camera. Don't trap Retry in
            // a loop when the previous front lens can't be restored.
            var fellBackToRear = false
            if front {
                do {
                    #if DEBUG && targetEnvironment(simulator)
                    if UserDefaults.standard.bool(forKey: "workshopFailRestore") { throw DeviceCameraError.noCamera }
                    #endif
                    try await camera.setFront(true)
                } catch {
                    try Task.checkCancellation()
                    front = false
                    flash = false
                    zoom = 1
                    fellBackToRear = true
                }
            }
            try Task.checkCancellation()
            zoom = (try? await applyZoom(zoom, to: camera)) ?? zoom
            focusLocked = false
            // Session interruptions can stop callbacks without closing the stream.
            let clock = ContinuousClock()
            var lastFrame = clock.now
            let watchdog = Task { @MainActor in
                while !Task.isCancelled {
                    do {try await Task.sleep(for:.seconds(2))} catch {return}
                    guard !busy && !saved && !flipping && active else {lastFrame=clock.now;continue}
                    if clock.now - lastFrame > .seconds(6) {
                        display.clear()
                        error="Camera stopped."
                        break
                    }
                }
            }
            defer {watchdog.cancel()}
            for await frame in camera.frames {
                try Task.checkCancellation()
                let next = clock.now.advanced(by: .milliseconds(33))
                guard !saved, !busy, !flipping, !leaving else { continue }
                if let image = await renderer.render(frame), !Task.isCancelled, !flipping, !busy, !saved, !leaving {
                    display.meter = (frame, .now)
                    display.image = image
                    if !display.ready {
                        display.ready = true
                        #if targetEnvironment(simulator)
                        status="Simulated camera"
                        #else
                        status="Tap the shutter"
                        #endif
                        if fellBackToRear {
                            status = "Front camera unavailable. Using rear camera."
                            fellBackToRear = false
                        }
                        if saveFailed { status = "Last photo didn’t save. Tap the shutter to try again." }
                    }
                    lastFrame=clock.now
                    if error != nil {error=nil}
                }
                if clock.now < next { try await clock.sleep(until: next) }
            }
            if !Task.isCancelled && !saved {error="Camera stopped."}
        } catch {
            if !Task.isCancelled { self.error="Camera unavailable." }
        }
        source=nil
        quickRetake = false
        display.clear()
        await sequence.finishCapture()
        await camera.stop()
    }

    private func take() {
        guard active, !leaving, !busy, !switching, pending != nil || canShoot else { return }
        let retrying = pending
        let source = self.source
        guard retrying != nil || source != nil else { return }
        busy = true
        if retrying == nil { Feedback.workshopShutter(shell.recipe) }
        status = retrying == nil ? "Developing…" : "Saving…"
        let when = retrying?.date ?? Date(), revision = shell.revision
        let protection = CaptureSaveTime("Workshop print")
        sequence.capture {
            defer {holdStill=false;busy=false;protection.end()}
            do {
                let original: CapturedOriginal
                if let retrying {
                    original = retrying.original
                } else if let source {
                    if !flash, await source.needsHoldingStill {
                        holdStill = true
                        UIAccessibility.post(notification: .announcement, argument: "Hold still")
                    }
                    let sample = display.meter
                    display.meter = nil
                    let fresh = sample.map { $0.shown.duration(to: .now) < CameraModel.finderKept } ?? false
                    original = try await source.capture(flash: flash)
                    if holdStill {
                        holdStill = false
                        Feedback.released()
                    }
                    var light: FinderLight?
                    if !original.flashFired {
                        let shown = fresh ? sample?.frame : nil
                        light = await Task.detached(priority: .userInitiated) {
                            FinderLight.forCapture(shown?.image, missed: sample == nil ? "no finder frame yet" : "finder frame too old")
                        }.value
                    }
                    pending = (original, when, light)
                } else { return }
                #if DEBUG && targetEnvironment(simulator)
                if retrying == nil && UserDefaults.standard.bool(forKey: "workshopFailSave") {
                    try await Task.sleep(for: .seconds(3))
                    throw LibraryError.writeFailed
                }
                #endif
                let record=try await library.add(original:original.data,fileExtension:original.fileExtension,
                    capturedAt:when,cameraID:"workshop."+revision.id,flashFired:original.flashFired,
                    dateStampOn:false,finderLight:pending?.light,workshopData:revision.data)
                pending = nil
                saveFailed = false
                try? await library.numberPrint(record.id)
                let url=await library.originalURL(for:record)
                printImage=await Thumbnailer().render(record:record,originalAt:url,longEdge:1000,from:1000)
                error=nil
                // Keep the previous picture underneath until the first fresh
                // frame, but never let a stale finder enable the shutter.
                display.ready = false
                quickRetake = active && self.source != nil && trial.phase != .returning
                saved=true
                status=printImage == nil ? "Saved. Open the drawer to view." : "In your drawer"
                UIAccessibility.post(notification:.announcement,argument:status)
            } catch {
                saveFailed = true
                if active { Feedback.error() }
                status = pending == nil ? "Couldn’t take the photo. Tap the shutter to try again." : "Photo didn’t save. Retry save or discard."
                if active && trial.phase != .returning {
                    UIAccessibility.post(notification: .announcement, argument: status)
                }
            }
        }
    }
}

private struct BagQuestion: ViewModifier {
    @Binding var offer: BagOffer?
    let answer: (BagOffer.Choice, Bool) -> Void

    func body(content: Content) -> some View {
        content.alert(offer?.title ?? "", isPresented: Binding(get: { offer != nil }, set: { if !$0 { offer = nil } }),
                      presenting: offer) { offer in
            ForEach(offer.choices) { choice in
                Button(choice.title) { answer(choice, offer.film) }
            }
            Button("Not now", role: .cancel) {}
        } message: { offer in
            Text(offer.message)
        }
    }
}

private extension WorkshopCapture {
    var addButton: some View {
        Button { offerBag(film: false) } label: {
            Text(place == .inBag ? "In bag" : "Add to bag").lineLimit(1).minimumScaleFactor(0.7)
                .frame(minWidth: 60, minHeight: 44)
        }
        .disabled((place == nil && !bagUnread) || place == .inBag || adding || seconds > 0)
        .accessibilityLabel(place == .inBag ? "In your bag" : "Add to bag")
        .accessibilityIdentifier("workshop-add")
    }

    var offersBagOnCover: Bool { saved && onCover && (place != nil || bagUnread) && place != .inBag }

    func lookInBag() async {
        place = await bag.place()
        bagUnread = place == nil
    }

    func offerBag(film: Bool) {
        guard !adding else { return }
        guard let place else {
            if bagUnread { lookAgain(film: film) }
            return
        }
        if BagOffer.needed(for: place, film: film) {
            offer = BagOffer(place: place, film: film, closesPhone: !onCover && trial.reading != .absent)
        } else { keep(replacing: nil, film: false) }
    }

    func lookAgain(film: Bool) {
        bagUnread = false
        Task {
            await lookInBag()
            // The self-timer may have started meanwhile, and a question now would lose its photo.
            guard !leaving, !busy, seconds == 0 else { return }
            if place != nil {
                if place != .inBag || film { offerBag(film: film) }
            } else {
                Feedback.error()
                status = "Couldn’t check your bag. Try again."
                UIAccessibility.post(notification: .announcement, argument: status)
            }
        }
    }

    /// Adding a camera that is already there only picks it up.
    func keep(replacing old: String?, film: Bool) {
        guard !adding else { return }
        adding = true
        pickingUp = film
        Task {
            defer { adding = false }
            do {
                try await bag.add(old)
                place = .inBag
                Feedback.button()
                status = old == nil ? "In your bag" : "Updated in your bag"
                UIAccessibility.post(notification: .announcement, argument: status)
                if film { readyToFilm = true }
            } catch {
                pickingUp = false
                Feedback.error()
                status = "Couldn’t add this camera. Try again."
                UIAccessibility.post(notification: .announcement, argument: status)
            }
        }
    }

    func close(_ destination: Destination) {
        guard pending == nil, !busy, !switching, !adding, !leaving else { return }
        leaving = true
        cancelTimer()
        leave(destination, saveFailed)
    }

    var shutterValue: String {
        #if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "workshopTrace") { return "Session \(cameraStarts)" }
        #endif
        return ""
    }

    func activate(_ name: String) {
        guard let source, pending == nil, !busy, active, seconds == 0, !leaving, !saved, display.ready else { return }
        if name == "Wide" || name == "Tele" {
            zoomStep(name == "Wide" ? -0.5 : 0.5, on: source)
            return
        }
        guard !switching else { return }
        Feedback.button()
        switch name {
        case "Play":
            if onCover { status = "Open the phone to edit, then return to the drawer." }
            else { close(.drawer) }
        case "Grid":
            grid.toggle()
            status = grid ? "Grid on" : "Grid off"
        case "Timer":
            timer.toggle()
            status = timer ? "3 second timer" : "Timer off"
        case "Record":
            offerBag(film: true)
        default:
            switching = true
            flipping = name == "Flip"
            Task {
                defer { switching = false; flipping = false }
                do {
                    switch name {
                    case "Flash", "Flashbulb":
                        if flash { flash = false; status = "Flash off"; return }
                        if front { status = "Flash needs the rear camera"; return }
                        if let device = source as? DeviceCamera, !(await device.canFlash) {
                            status = "Flash unavailable on this camera"; return
                        }
                        flash = true
                        status = "Flash on"
                    case "Flip":
                        try await source.setFront(!front)
                        display.meter = nil
                        front.toggle()
                        flash = false
                        focusLocked = false
                        zoom = (try? await applyZoom(1, to: source)) ?? 1
                        status = front ? "Front camera" : "Rear camera"
                    case "Focus":
                        if let device = source as? DeviceCamera {
                            focusLocked = try await device.toggleFocusLock()
                        } else { focusLocked.toggle() }
                        status = focusLocked ? "Focus locked" : "Autofocus"
                    default: break
                    }
                } catch { status = "That control is unavailable on this camera." }
            }
        }
    }

    func applyZoom(_ value: CGFloat, to camera: any CameraCapturing) async throws -> CGFloat {
        if let device = camera as? DeviceCamera { return try await device.applyZoom(value) }
        await camera.setZoom(value)
        return value
    }

    // Hold-to-zoom can run faster than the device queue. Collapse repeats
    // into a single pending position and keep the finder moving throughout.
    func zoomStep(_ step: CGFloat, on camera: any CameraCapturing) {
        guard !switching || zoomTarget != nil else { return }
        zoomTarget = min(4, max(1, (zoomTarget ?? zoom) + step))
        guard !switching else { return }
        switching = true
        Task {
            defer { zoomTarget = nil; switching = false }
            do {
                while let target = zoomTarget, active, !leaving, trial.phase != .returning {
                    let prior = zoom
                    let actual = try await applyZoom(target, to: camera)
                    guard active, !leaving else { return }
                    zoom = actual
                    if actual != prior { Feedback.workshopZoom(shell.recipe) }
                    let message = actual != prior ? "zoom" : target <= 1 ? "widest" : "maximum"
                    status = String(format: "%.1f× ", Double(actual)) + message
                    if target == zoomTarget { break }
                }
            } catch { status = "Zoom unavailable on this camera." }
        }
    }

    func cancelTimer() {
        countdown?.cancel()
        countdown = nil
        seconds = 0
    }

    func pressShutter() {
        if seconds > 0 { cancelTimer(); status = "Timer cancelled"; return }
        guard timer else { take(); return }
        seconds = 3
        countdown = Task {
            for remaining in (1...3).reversed() {
                guard !Task.isCancelled, active else { return }
                seconds = remaining
                Feedback.beep()
                status = "Photo in \(remaining) · Tap shutter to cancel"
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            seconds = 0
            countdown = nil
            take()
        }
    }
}

/// The touch over a drawn shutter. Tap for a photo or hold for a video.
struct WorkshopShutter: View {
    let size: CGSize
    let canShoot: Bool
    let press: () -> Void
    var hold: ((Bool) -> Void)? = nil
    var recording = false
    /// Holding a button down is not something VoiceOver can do. It starts and stops a video by name.
    var toggleVideo: (() -> Void)? = nil

    var body: some View {
        Button(action: press) {
            Color.clear.frame(width: max(44, size.width), height: max(44, size.height)).contentShape(Rectangle())
        }
        .buttonStyle(PressReporting { hold?($0) })
        .accessibilityLabel("Take photo")
        .accessibilityActions {
            if let toggleVideo {
                Button(recording ? "Stop the video" : "Start a video", action: toggleVideo)
            }
        }
        .disabled(!canShoot)
    }
}

/// Both Try and the main camera use the same artwork, hit regions and switch states.
struct WorkshopFace<Finder: View>: View {
    let shell: WorkshopShell
    let scale: CGFloat
    let flash, grid, timer, front, focusLocked, canShoot: Bool
    let playLabel, shutterValue: String
    let pressShutter: () -> Void
    let activate: (String) -> Void
    let controlsDisabled: (Bool) -> Bool
    var recording = false
    /// REC has to stay usable while everything else is locked during a video.
    var canRecord: Bool? = nil
    /// The shutter going down and coming up, for a camera that records while it is held.
    var holdShutter: ((Bool) -> Void)? = nil
    var toggleVideo: (() -> Void)? = nil
    @ViewBuilder let finder: () -> Finder

    var body: some View {
        ZStack {
            Image(uiImage:shell.image).resizable().accessibilityHidden(true)
            finder()
                .frame(width:shell.finder.width*scale,height:shell.finder.height*scale)
                .clipShape(RoundedRectangle(cornerRadius:8*scale))
                .position(x:shell.finder.midX*scale,y:shell.finder.midY*scale)
            if grid {
                Path { path in
                    let rect = shell.finder.applying(CGAffineTransform(scaleX: scale, y: scale))
                    for n in [CGFloat(1)/3, CGFloat(2)/3] {
                        let x = rect.minX + n * rect.width, y = rect.minY + n * rect.height
                        path.move(to: CGPoint(x:x,y:rect.minY))
                        path.addLine(to: CGPoint(x:x,y:rect.maxY))
                        path.move(to: CGPoint(x:rect.minX,y:y))
                        path.addLine(to: CGPoint(x:rect.maxX,y:y))
                    }
                }.stroke(.white.opacity(0.65), lineWidth: 1).allowsHitTesting(false)
            }
            ForEach(shell.controls) { control in
                part(control, scale: scale)
            }
            WorkshopShutter(size: CGSize(width: shell.shutter.width*scale, height: shell.shutter.height*scale),
                            canShoot: canShoot, press: pressShutter, hold: holdShutter,
                            recording: recording, toggleVideo: toggleVideo)
                .accessibilityIdentifier("workshop-shutter")
                .accessibilityValue(shutterValue)
                .position(x:shell.shutter.midX*scale,y:shell.shutter.midY*scale)
        }
        .frame(width:1200*scale,height:790*scale)
    }

    func part(_ control: WorkshopShell.Control, scale: CGFloat) -> some View {
        let name = control.id
        let selected = switch name {
        case "Flash", "Flashbulb": flash
        case "Grid": grid
        case "Timer": timer
        case "Flip": front
        case "Focus": focusLocked
        case "Record": recording
        default: false
        }
        let label = switch name {
        case "Play": playLabel
        case "Wide": "Zoom out"
        case "Tele": "Zoom in"
        case "Flashbulb": "Flash"
        case "Focus": "Focus lock"
        case "Record": recording ? "Stop video" : "Record video"
        default: name
        }
        let rocker = name == "Wide" || name == "Tele"
        return Button { activate(name) } label: {
            ZStack {
                if selected, name == "Flash" || name == "Flashbulb", let art = shell.flashArt {
                    Image(uiImage:art).resizable().accessibilityHidden(true)
                } else if selected {
                    // Match the drawn part, before expanding the invisible tap target.
                    let radius = switch name {
                    case "Focus": CGFloat(22) / 86
                    case "Flash": CGFloat(0.5)
                    case "Flashbulb": CGFloat(23) / 110
                    default: CGFloat(0.5) // Timer, Flip and Grid are round.
                    }
                    let height = control.bounds.height * scale
                    let rim = RoundedRectangle(cornerRadius: radius * height, style: .circular)
                    rim.fill(Color.yellow.opacity(0.22))
                        .overlay {
                            rim.strokeBorder(Color(red: 1, green: 0.84, blue: 0.29),
                                             lineWidth: max(1.5, height * 0.055))
                                .shadow(color: .orange, radius: height * 0.09)
                        }
                } else {
                    Color.clear
                }
            }
            .frame(width: control.bounds.width * scale, height: control.bounds.height * scale)
            .frame(minWidth: rocker ? nil : 36, minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).buttonRepeatBehavior(rocker ? .enabled : .disabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier("workshop-" + name.lowercased())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(name == "Record" ? !(canRecord ?? !controlsDisabled(false)) : controlsDisabled(rocker))
        .position(x: control.bounds.midX * scale, y: control.bounds.midY * scale)
    }
}
