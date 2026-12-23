import SwiftUI

/// Camera mode: the closed phone as a camera, held in landscape. Swipe sideways to pick up another camera.
struct CameraScreen: View {
    let model: CameraModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var screenWidth: CGFloat = 0
    /// The screen's brightness before it was turned up to be a flash, to put back afterwards.
    @State private var brightnessBefore: CGFloat?

    init(model: CameraModel) { self.model = model }

    /// How far the camera in hand has been dragged sideways.
    @State private var drag: CGFloat = 0
    @State private var tracking = false
    /// True while still pictures are standing in for the cameras.
    @State private var sliding = false
    @State private var stills: [String: UIImage] = [:]
    /// The bodies currently built and waiting, besides the one in hand.
    @State private var mountedIDs: [String] = []
    @State private var settling = false
    /// Ignore animation completions from before an interruption or another swipe.
    @State private var slideGeneration = 0
    /// A flick can finish before the incoming body has drawn its first frame.
    @State private var pendingStep: Int?
    #if DEBUG
    private let skipSlideStills = ProcessInfo.processInfo.arguments.contains("-skipSlideStills")
    #else
    private let skipSlideStills = false
    #endif
    @State private var revealed = false
    /// After a swap the still of the new camera stays over the real one for a moment and dissolves away,
    /// so any last difference between the two is never seen as a jump.
    @State private var dissolving = false
    @State private var cover = 1.0
    /// Nobody is told how to change camera or find their prints unless the app says so once.
    @AppStorage("knowsTheWay") private var knowsTheWay = false
    @State private var hinting = false
    /// Set once the drawer has been opened with a print in it. Until then each picture says where it went.
    @AppStorage("printsSeen") private var printsSeen = false
    @State private var pointing = false
    /// Filming is a held shutter, which nothing on the camera says.
    @AppStorage("hasFilmed") private var hasFilmed = false
    @AppStorage("picturesBeforeFilming") private var picturesTaken = 0
    @State private var filmTip = false
    @State private var filmingSince: Date?
    #if !LOCKSCREEN
    @State private var turn = ScreenTurning()
    #endif

    #if LOCKSCREEN
    @State private var savedCount = 0

    private var lockedHint: String? {
        if model.status == .permissionNeeded { return "Unlock and allow Camera in Settings" }
        if model.needsStartRetry { return "Press shutter to restart" }
        if model.status == .ready && model.needsFreshPress { return "Ready · Press again to shoot" }
        if model.status == .saving { return "Saving…" }
        if savedCount > 0 && (model.status == .reviewing || model.status == .ready) {
            return "Saved · Unlock for drawer"
        }
        return nil
    }
    #endif

    var body: some View {
        GeometryReader { geometry in
            #if LOCKSCREEN
            // Already sized edge-to-edge before rotation by the extension.
            let width = geometry.size.width
            #else
            let width = geometry.size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing
            #endif
            // Measured here, where the view really is on screen, and handed to every body.
            // A phone with no hinge has no camera hole inside the body: each camera draws a stand-in eyepiece.
            let cutout = Device.hasHinge ? geometry.cameraHole : nil
            let origin = geometry.frame(in: .global).origin
            let current = model.camera
            let landscape = geometry.size.width > geometry.size.height
            // The cameras either side wait just off screen, already built, so a swipe has nothing to load.
            let previous = model.finds.camera(after: current.id, by: -1), next = model.finds.camera(after: current.id, by: 1)
            // With two cameras both edges lead to the same body. Mount it only once.
            let nearby = previous.id == next.id ? [current.id, next.id] : [current.id, previous.id, next.id]
            let incoming = drag < 0 ? next : previous
            let missing = sliding && drag != 0 && stills[incoming.id] == nil ? incoming.id : nil
            // Keep the current camera in place until there's something to slide in beside it.
            let travel = sliding && missing == nil ? drag : 0
            // Neighbours wait for the curtain, so that none is built over the first sight of the camera.
            let awaited: [String] = revealed ? nearby : []
            // The list of built bodies is only brought up to date a beat after a swap settles, so building
            // the next neighbour along never lands in the middle of the slide.
            let mounted = ([current.id] + mountedIDs.filter { $0 != current.id }).compactMap { model.finds.resolve($0) }
            ZStack {
                Color.black.ignoresSafeArea()
                // Nothing is built or shown until the screen has turned to the camera's landscape. Built any
                // earlier, a camera was laid out for the wrong shape and seen stretched while the screen turned.
                if landscape {
                // The camera in hand moves with the finger itself: nothing has to be prepared before it can move.
                // Its neighbours wait off screen and are stood in for by pictures taken ahead of time.
                ForEach(mounted, id: \.id) { camera in
                    let isCurrent = camera.id == current.id
                    Group {
                        #if !LOCKSCREEN
                        if let revision = camera.workshopRevision {
                            CarriedWorkshopBody(model: model, revision: revision, tile: camera.workshopTile, current: isCurrent)
                        } else {
                            CameraBodies.body(for: camera, model: model)
                        }
                        #else
                        CameraBodies.body(for: camera, model: model)
                        #endif
                    }
                        .environment(\.bodyIsActive, isCurrent)
                        .environment(\.flashIsOn, model.flashOn && camera.hasFlash)
                        .environment(\.controlValues, model.spokenValues)
                        // A partial swipe can be cancelled. Leave the outgoing finder running until the handoff.
                        .environment(\.bodyIsLive, isCurrent)
                        .environment(\.screenCutout, cutout)
                        .offset(x: isCurrent ? travel : camera.id == next.id ? width * 2 : -width * 2)
                        .allowsHitTesting(isCurrent && !sliding)
                        .accessibilityHidden(!isCurrent)
                }
                }
                // Place the two sides independently. A bag with two cameras has the same neighbour on both sides.
                if sliding || dissolving {
                    ZStack {
                        if dissolving, let image = stills[current.id] {
                            Image(uiImage: image).resizable()
                        } else {
                            if let image = stills[previous.id] {
                                Image(uiImage: image).resizable().offset(x: -width).transition(.identity)
                            }
                            if let image = stills[next.id] {
                                Image(uiImage: image).resizable().offset(x: width).transition(.identity)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .offset(x: travel)
                    .ignoresSafeArea()
                    .opacity(cover)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                // A black curtain that lifts only once the camera is built and drawn, so the first thing
                // seen is a finished camera, never one being put together.
                Color.black.ignoresSafeArea()
                    #if LOCKSCREEN
                    .overlay { LockedCameraPlaceholder() }
                    #endif
                    .opacity(revealed ? 0 : 1).allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay(alignment: .bottom) {
                if landscape { tapes }
            }
            .task(id: landscape) {
                guard landscape else {
                    revealed = false
                    // A swipe cut short by the screen turning must not leave the camera pushed aside.
                    stopSliding()
                    return
                }
                // From the lock screen there is no screen turning to wait out, and somebody is waiting to take a picture.
                #if LOCKSCREEN
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.15)) { revealed = true }
                #else
                var cue = CurtainCue()
                let began = ContinuousClock.now
                while !cue.lifts(turning: turn.isTurning, drawn: isDrawn(model.camera), waited: began.duration(to: .now)) {
                    do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                }
                withAnimation(.easeOut(duration: 0.12)) { revealed = true }
                #endif
            }
            #if LOCKSCREEN
            // frameCount advances only once the library owns the original.
            .task(id: model.frameCount) {
                guard model.frameCount > 0 else { return }
                savedCount = model.frameCount
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                savedCount = 0
            }
            #else
            .task(id: landscape && revealed && (scenePhase == .active)) {
                hinting = false
                guard landscape, revealed, (scenePhase == .active) else { return }
                await hintIfNew()
            }
            #endif
            .task(id: missing) {
                guard let missing else { return }
                // A fast second swipe can beat the normal background preparation below.
                if !mountedIDs.contains(missing) { mountedIDs = nearby }
                await prepareSlide(to: missing, width: width)
            }
            .task(id: awaited) {
                guard revealed else { return }
                // Let the curtain or the swap finish moving before spending time building the next neighbour. They
                // are built one at a time, because each one holds up the finder of the camera in hand.
                guard await rest(for: .milliseconds(450)) else { return }
                mountedIDs = nearby.filter { mountedIDs.contains($0) || $0 == next.id }
                guard await rest(for: .milliseconds(500)) else { return }
                mountedIDs = nearby
                // With the hand at rest, take the neighbours' pictures for the next swipe, lit as things are now.
                guard await rest(for: .milliseconds(700)), previous.id != current.id else { return }
                if previous.workshopRevision == nil { BodyStills.matched(previous.id) }
                guard await rest(for: .milliseconds(50)), next.id != previous.id else { return }
                if next.workshopRevision == nil { BodyStills.matched(next.id) }
            }
            .simultaneousGesture(
                // Measured against the camera screen itself, which holds still while the body slides, and which is
                // turned on its side on the lock screen: measured against the phone, a sideways swipe there read as up and down.
                DragGesture(minimumDistance: 8, coordinateSpace: .named("cameraScreen"))
                    .onChanged { value in
                        // Not while a picture is being taken or a video is running: the camera cannot change then.
                        guard next.id != current.id, !settling, model.canBrowse,
                              !TurnGuard.recentlyTurning, !TurnGuard.isOnAControl(value.startLocation) else { return }
                        let dx = value.translation.width, dy = value.translation.height
                        // Only a clearly sideways drag picks the camera up; a press that wandered does not.
                        if !tracking {
                            guard abs(dx) > abs(dy) * 1.3 else { return }
                            tracking = true
                            beginSliding(previous: previous.id, next: next.id)
                        }
                        drag = min(width, max(-width, dx))
                    }
                    .onEnded { value in
                        guard tracking else { return }
                        tracking = false
                        let flung = abs(value.predictedEndTranslation.width) > width * 0.5
                        if drag != 0 && (abs(drag) > width * 0.28 || flung) {
                            finish(drag < 0 ? 1 : -1, width: width)
                        } else {
                            settling = true
                            let generation = slideGeneration
                            withAnimation(.snappy(duration: 0.2)) { drag = 0 } completion: {
                                if generation == slideGeneration { stopSliding() }
                            }
                        }
                    }
            )
            .onAppear { screenWidth = width; TurnGuard.origin = origin }
            .onChange(of: origin) { _, new in TurnGuard.origin = new }
            .onChange(of: width) { _, new in screenWidth = new }
        }
        // The whole camera is laid out edge to edge, once, here. Left to each body, a camera coming in from
        // the side was briefly measured without the strips beside the camera hole: built too narrow, with its
        // screen and its body in different places, until the next layout corrected it.
        .ignoresSafeArea()
        .accessibilityAction(named: "Next camera") { swap(by: 1) }
        .accessibilityAction(named: "Previous camera") { swap(by: -1) }
        .background(CaptureButtonBridge { phase in
            switch phase {
            case .down: model.shutterDown(from: .hardware)
            case .up: Task { await model.shutterUp(from: .hardware) }
            case .cancelled: Task { await model.cancelPress(from: .hardware) }
            }
        })
        #if !LOCKSCREEN
        .background(TurnWatch(turn: turn))
        .modifier(KeepsPhoneAwake(model: model))
        #endif
        .coordinateSpace(.named("cameraScreen"))
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .task {
            if Device.hasHinge { OrientationLock.set(OrientationLock.camera) }
            #if LOCKSCREEN
            // Never depend on an inactive lock-screen host becoming active
            // before its first frame. A backgrounded camera waits for activation.
            guard scenePhase != .background else { return }
            #endif
            await model.appear()
            #if DEBUG
            // `-swapAfter 3` swaps to the next camera after that many seconds, for checking a swap in the simulator.
            // `-shoot 3` takes that many pictures by itself, to fill the drawer in the simulator.
            for _ in 0..<UserDefaults.standard.integer(forKey: "shoot") {
                try? await Task.sleep(for: .seconds(2.5))
                await model.shutter()
            }
            // `-film 3` holds the shutter for that many seconds by itself, to put a video in the drawer.
            let film = UserDefaults.standard.double(forKey: "film")
            if film > 0 {
                try? await Task.sleep(for: .seconds(2.5))
                model.shutterDown()
                try? await Task.sleep(for: .seconds(film))
                await model.shutterUp()
            }
            let wait = UserDefaults.standard.double(forKey: "swapAfter")
            if wait > 0 {
                try? await Task.sleep(for: .seconds(wait))
                swap(by: 1)
            }
            #endif
        }
        .onDisappear {
            restoreBrightness()
            stopSliding()
            OrientationLock.set(OrientationLock.free)
            Task { await model.disappear() }
        }
        .onChange(of: model.canBrowse) { _, allowed in
            if !allowed, sliding || dissolving { stopSliding() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { stopSliding() }
            Task {
                if phase == .active { await model.appear() } else if phase == .background { await model.disappear() }
            }
        }
        // The screen as a flash: the whole of it, over the camera and all, at full brightness. For that one
        // moment the phone is a lamp, not a camera body.
        .overlay {
            if model.screenFlash {
                Color(red: 1, green: 0.97, blue: 0.92).ignoresSafeArea()
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.18))))
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: model.screenFlash) { _, lit in
            // Whatever state the app is in, so an interruption while lit can never leave the phone at full brightness.
            guard let screen = OrientationLock.scenes.first?.screen else { return }
            if lit {
                brightnessBefore = screen.brightness
                screen.brightness = 1
            } else {
                restoreBrightness()
            }
        }
        .onChange(of: model.status) { old, status in
            switch (old, status) {
            case (.recording, _):
                Feedback.recordStop()
                if FilmTip.learned(from: filmingSince) { hasFilmed = true }
                filmingSince = nil
            case (_, .recording):
                Feedback.recordStart()
                filmingSince = .now
            #if LOCKSCREEN
            case (_, .saving): savedCount = 0
            case (.saving, .reviewing): Feedback.shutter()
            #else
            case (_, .saving): Feedback.shutter()
            case (.saving, .reviewing):
                if !hasFilmed { picturesTaken += 1 }
                // Never in the way: a tape shows after the picture is taken, and takes no touches.
                if FilmTip.shows(after: picturesTaken, hasFilmed: hasFilmed) {
                    showTape($filmTip, saying: "To film, hold the shutter")
                } else {
                    sayWhereItWent()
                }
            #endif
            case (_, .failed): Feedback.error()
            default: break
            }
        }
        #if !LOCKSCREEN
        // A clip is not shown back as a picture is, so it says where it went as soon as it is safe.
        .onChange(of: model.clipsSaved) { sayWhereItWent() }
        #endif
        .onChange(of: model.camera.id, initial: true) { _, _ in Feedback.pickUp(model.camera) }
        // A second, firmer tap when a slow picture is safely taken: the hands can move again.
        .onChange(of: model.holdStill) { _, holding in
            if holding { UIAccessibility.post(notification: .announcement, argument: "Hold still") } else { Feedback.released() }
        }
        .modifier(LensFeel(model: model))
        .onChange(of: model.timerRemaining) { _, remaining in
            if remaining != nil { Feedback.beep() }
        }
    }

    /// Words on tape along the bottom of the camera. They lie over it, so however wide they are they never push it aside.
    private var tapes: some View {
        Group {
            #if LOCKSCREEN
            if let lockedHint {
                Text(lockedHint.uppercased())
                    .modifier(Taped(tape: .red, size: 12, lean: 0.7))
                    .allowsHitTesting(false)
                    .onChange(of: lockedHint, initial: true) { _, text in
                        UIAccessibility.post(notification: .announcement, argument: text)
                    }
            }
            #else
            if model.status == .permissionNeeded {
                if revealed {
                    Button("OPEN SETTINGS") { OrientationLock.openSettings() }
                        .buttonStyle(LabelTape(tape: .red, size: 14, lean: 0.7))
                        .accessibilityLabel("Open Settings")
                }
            } else if filmTip, !hasFilmed {
                Text("HOLD THE SHUTTER TO FILM")
                    .modifier(Taped(tape: .black, size: 12, lean: -0.8))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            } else if pointing, !printsSeen {
                Text("IT'S IN THE DRAWER  ·  OPEN THE PHONE")
                    .modifier(Taped(tape: .red, size: 12, lean: 0.7))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            } else if hinting, !knowsTheWay {
                WayHint(showDrawer: !printsSeen && Device.hasHinge)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
            #endif
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.bottom, 12)
    }

    #if !LOCKSCREEN
    /// Whether the camera in hand is on the screen and drawn, not still being put together.
    private func isDrawn(_ camera: CameraSpec) -> Bool {
        camera.workshopRevision == nil ? BodyStills.hasDrawn(camera.id) : WorkshopBodyRenderer.cached(camera.id) != nil
    }

    /// Until the drawer has been opened with something in it.
    private func sayWhereItWent() {
        guard !printsSeen else { return }
        if Device.hasHinge {
            showTape($pointing, saying: "It's in the drawer. Open the phone.")
        } else {
            // Beside a real DRAWER label more red tape looks like another button. The label shows it itself.
            UIAccessibility.post(notification: .announcement, argument: "It's in the drawer")
        }
    }

    private func showTape(_ tape: Binding<Bool>, saying words: String) {
        UIAccessibility.post(notification: .announcement, argument: words)
        Task {
            withAnimation(.spring(duration: 0.45, bounce: 0.25)) { tape.wrappedValue = true }
            try? await Task.sleep(for: .seconds(4))
            withAnimation(.easeOut(duration: 0.4)) { tape.wrappedValue = false }
        }
    }
    #endif

    /// Waits for a quiet moment to do something that would hold up the finder: never while a picture or a
    /// video is being taken, the lens is moving, or a camera is being swapped. False if there is no longer any need.
    private func rest(for pause: Duration) async -> Bool {
        repeat {
            do { try await Task.sleep(for: pause) } catch { return false }
        } while model.handsFull || sliding
        return true
    }

    private func restoreBrightness() {
        guard let before = brightnessBefore else { return }
        OrientationLock.scenes.first?.screen.brightness = before
        brightnessBefore = nil
    }

    private func stopSliding() {
        slideGeneration &+= 1
        model.cancelFinderPreparation()
        tracking = false
        settling = false
        pendingStep = nil
        sliding = false
        dissolving = false
        drag = 0
        cover = 1
        stills = [:]
    }

    private func beginSliding(previous: String, next: String) {
        slideGeneration &+= 1
        model.beganCameraSwipe()
        // A mounted neighbour with a cached picture follows the finger immediately.
        stills = [:]
        for id in [previous, next] where !skipSlideStills && mountedIDs.contains(id) {
            stills[id] = slideImage(id, cached:true)
        }
        dissolving = false
        cover = 1
        sliding = true
    }

    private func slideImage(_ id:String, cached:Bool) -> UIImage? {
        #if !LOCKSCREEN
        if let camera = model.finds.resolve(id), camera.workshopRevision != nil {
            return WorkshopBodyRenderer.cached(id)?.image ?? camera.workshopTile.flatMap { UIImage(data:$0) }
        }
        #endif
        return cached ? BodyStills.kept(id) : BodyStills.matched(id)
    }

    private func prepareSlide(to id: String, width: CGFloat) async {
        // Wait only for the requested side. Turning back or leaving the camera cancels this task.
        var waitsAfterRelease = 0
        while waitsAfterRelease < 60 {
            guard !Task.isCancelled, sliding else { return }
            if !skipSlideStills, let image = slideImage(id, cached:false) {
                if let step = pendingStep {
                    pendingStep = nil
                    drag = 0
                    stills[id] = image
                    finish(step, width: width)
                } else {
                    withAnimation(.easeOut(duration: 0.08)) { stills[id] = image }
                }
                return
            }
            if pendingStep != nil { waitsAfterRelease += 1 }
            try? await Task.sleep(for: .milliseconds(16))
        }
        // A still is only needed for the animation. If SceneKit hasn't
        // provided one, honor the completed swipe on the live camera instead.
        guard !Task.isCancelled, sliding, let step = pendingStep else { return }
        let before = model.camera.id
        if model.canBrowse, model.finds.camera(after: before, by: step).id == id {
            model.step(step)
        }
        stopSliding()
        didSwap(from: before)
    }

    /// Slides the neighbouring camera fully into place, then makes it the one in hand.
    private func finish(_ offset: Int, width: CGFloat) {
        guard model.canBrowse else { stopSliding(); return }
        let generation = slideGeneration
        let target = model.finds.camera(after: model.camera.id, by: offset)
        if !settling { model.prepareFinder(for: target) }
        settling = true
        guard stills[target.id] != nil else {
            pendingStep = offset
            return
        }
        withAnimation(.snappy(duration: 0.22)) {
            drag = offset > 0 ? -width : width
        } completion: {
            guard generation == slideGeneration, sliding, settling else { return }
            let before = model.camera.id
            guard model.canBrowse, model.finds.camera(after: before, by: offset).id == target.id else {
                stopSliding()
                return
            }
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                model.step(offset)
                drag = 0
                dissolving = true
                sliding = false
            }
            settling = false
            withAnimation(.easeOut(duration: 0.22)) { cover = 0 } completion: {
                guard generation == slideGeneration, !sliding, model.camera.id == target.id else { return }
                dissolving = false
                cover = 1
                stills = [:]
            }
            didSwap(from: before)
        }
    }

    private func didSwap(from before: String) {
        guard model.camera.id != before else { return }
        knowsTheWay = true
        withAnimation(.easeOut(duration: 0.25)) { hinting = false }
        Feedback.swap()
        // The control VoiceOver was on has gone with the last camera. Said firmly, or the move to a new one talks over it.
        let name = NSAttributedString(string: model.camera.name, attributes: [
            .accessibilitySpeechAnnouncementPriority: UIAccessibilityPriority.high.rawValue,
        ])
        UIAccessibility.post(notification: .announcement, argument: name)
    }

    /// Give a newcomer a second chance after a pause. The task belongs to the
    /// visible camera so a rotation or a trip to the drawer cancels old timers.
    private func hintIfNew() async {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "camera") != nil { return }
        #endif
        for delay in [1.6, 18.0] {
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !knowsTheWay else { return }
            guard model.canBrowse, !sliding, !pointing, !filmTip else { continue }
            withAnimation(.spring(duration: 0.45, bounce: 0.25)) { hinting = true }
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            withAnimation(.easeOut(duration: 0.4)) { hinting = false }
        }
    }

    /// For assistive actions, which have no drag: slide the next camera in as a swipe would.
    private func swap(by offset: Int) {
        let next = model.finds.camera(after: model.camera.id, by: 1).id
        guard model.canBrowse, !settling, !tracking, screenWidth > 0, next != model.camera.id else { return }
        beginSliding(previous: model.finds.camera(after: model.camera.id, by: -1).id, next: next)
        drag = offset > 0 ? -1 : 1
        finish(offset, width: screenWidth)
    }
}

/// The lens motor runs while somebody moves the zoom, and the end of its travel is felt.
private struct LensFeel: ViewModifier {
    let model: CameraModel

    func body(content: Content) -> some View {
        content
            .onChange(of: model.zoomMoves) { Feedback.zoom() }
            .onChange(of: model.zoomStops) { Feedback.zoomStop() }
    }
}

#if !LOCKSCREEN
/// Whether the screen is part way through turning, which SwiftUI does not say: it reports the new shape at once.
@MainActor final class ScreenTurning {
    fileprivate(set) var isTurning = false
}

/// Keeps the phone from locking while it films, counts down or waits for the moment. Any use starts the wait again.
private struct KeepsPhoneAwake: ViewModifier {
    let model: CameraModel
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let awake = StayAwake(active: scenePhase == .active, status: model.status, counting: model.timerRemaining != nil)
        // A restore keeps the same switch while it runs, so each says only what it wants for itself.
        content
            .task(id: "\(awake) \(StayAwake.use(of: model))") {
                ScreenAwake.keep(awake != .no, for: .camera)
                guard awake == .forAWhile else { return }
                do { try await Task.sleep(for: StayAwake.framing) } catch { return }
                ScreenAwake.keep(false, for: .camera)
            }
            .onDisappear { ScreenAwake.keep(false, for: .camera) }
    }
}

private struct TurnWatch: UIViewControllerRepresentable {
    let turn: ScreenTurning

    func makeUIViewController(context: Context) -> Controller { Controller(turn: turn) }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private let turn: ScreenTurning

        init(turn: ScreenTurning) {
            self.turn = turn
            super.init(nibName: nil, bundle: nil)
            view.isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            // The camera can be put on the screen when the turn has already begun.
            if let transitionCoordinator { follow(transitionCoordinator) }
        }
        override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            follow(coordinator)
        }

        private func follow(_ coordinator: any UIViewControllerTransitionCoordinator) {
            turn.isTurning = true
            coordinator.animate(alongsideTransition: nil) { [turn] _ in turn.isTurning = false }
        }
    }
}
#endif

/// Which body goes with which camera.
@MainActor enum CameraBodies {
    @ViewBuilder static func body(for camera: CameraSpec, model: CameraModel) -> some View {
        switch camera.body {
        case .pack(let prototype): PackBody(camera: prototype, model: model)
        case .silverBrick: SilverBrick3DBody(model: model)
        case .disposable: Disposable3DBody(model: model)
        case .instant: Instant3DBody(model: model)
        case .handheld: Handheld3DBody(model: model)
        case .camcorder: Camcorder3DBody(model: model)
        case .toy: Toy3DBody(model: model)
        case .rangefinder: Rangefinder3DBody(model: model)
        case .tough: Tough3DBody(model: model)
        case .pointAndShoot: PointAndShoot3DBody(model: model)
        case .pinkCompact: PinkCompact3DBody(model: model)
        }
    }
}

/// What a new owner needs to know, on label tape stuck to the camera.
private struct WayHint: View {
    let showDrawer: Bool
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { words }
            VStack(spacing: 6) { words }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var words: some View {
        Text("‹  SWIPE FOR ANOTHER CAMERA  ›").modifier(Taped(tape: .black, size: 12, lean: -0.8))
        if showDrawer {
            Text("OPEN THE PHONE FOR YOUR PRINTS")
                .modifier(Taped(tape: .red, size: 12, lean: 0.7))
        }
    }
}
