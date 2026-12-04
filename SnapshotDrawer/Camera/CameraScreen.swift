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

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing
            // Measured here, where the view really is on screen, and handed to every body.
            // A phone with no hinge has no camera hole inside the body: each camera draws a stand-in eyepiece.
            let cutout = Device.hasHinge ? geometry.cameraHole : nil
            let origin = geometry.frame(in: .global).origin
            let current = model.camera
            let landscape = geometry.size.width > geometry.size.height
            // The cameras either side wait just off screen, already built, so a swipe has nothing to load.
            let previous = Finds.shared.camera(after: current.id, by: -1), next = Finds.shared.camera(after: current.id, by: 1)
            // The list of built bodies is only brought up to date a beat after a swap settles, so building
            // the next neighbour along never lands in the middle of the slide.
            let mounted = ([current.id] + mountedIDs.filter { $0 != current.id }).map { CameraCatalog.camera(id: $0) }
            ZStack {
                Color.black.ignoresSafeArea()
                // Nothing is built or shown until the screen has turned to the camera's landscape. Built any
                // earlier, a camera was laid out for the wrong shape and seen stretched while the screen turned.
                if landscape {
                // The camera in hand moves with the finger itself: nothing has to be prepared before it can move.
                // Its neighbours wait off screen and are stood in for by pictures taken ahead of time.
                ForEach(mounted, id: \.id) { camera in
                    let isCurrent = camera.id == current.id
                    CameraBodies.body(for: camera, model: model)
                        .environment(\.bodyIsActive, isCurrent)
                        .environment(\.flashIsOn, model.flashOn && camera.hasFlash)
                        .environment(\.bodyIsLive, isCurrent && !sliding)
                        .environment(\.screenCutout, cutout)
                        .offset(x: isCurrent ? (sliding ? drag : 0) : camera.id == next.id ? width * 2 : -width * 2)
                        .allowsHitTesting(isCurrent && !sliding)
                        .accessibilityHidden(!isCurrent)
                }
                }
                if pointing, !hinting, landscape {
                    Text(Device.say(duo: "IT'S IN THE DRAWER  ·  OPEN THE PHONE", phone: "IT'S IN THE DRAWER", pad: "IT'S IN THE DRAWER"))
                        .modifier(Taped(tape: .red, size: 12, lean: 0.7))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 12)
                        .allowsHitTesting(false)
                }
                if hinting, landscape {
                    WayHint().transition(.move(edge: .bottom).combined(with: .opacity))
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 12)
                        .allowsHitTesting(false)
                }
                // During a swipe, still pictures of the three cameras slide under the finger, screens dark.
                if sliding || dissolving {
                    ZStack {
                        ForEach([previous, current, next], id: \.id) { camera in
                            // While sliding, only the neighbours are pictures. After the swap, the picture of the
                            // new camera stays a moment over the real one and dissolves.
                            if camera.id != current.id || dissolving, let still = stills[camera.id] {
                                Image(uiImage: still).resizable()
                                    .offset(x: drag + (camera.id == current.id ? 0 : camera.id == next.id ? width : -width))
                            }
                        }
                    }
                    .ignoresSafeArea()
                    .opacity(cover)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                // A black curtain that lifts only once the camera is built and drawn, so the first thing
                // seen is a finished camera, never one being put together.
                Color.black.ignoresSafeArea().opacity(revealed ? 0 : 1).allowsHitTesting(false).accessibilityHidden(true)
            }
            .task(id: landscape) {
                guard landscape else {
                    revealed = false
                    // A swipe cut short by the screen turning must not leave the camera pushed aside.
                    tracking = false; sliding = false; drag = 0
                    return
                }
                // From the lock screen there is no screen turning to wait out, and somebody is waiting to take a picture.
                #if LOCKSCREEN
                try? await Task.sleep(for: .milliseconds(120))
                withAnimation(.easeOut(duration: 0.15)) { revealed = true }
                #else
                try? await Task.sleep(for: .milliseconds(500))
                withAnimation(.easeOut(duration: 0.35)) { revealed = true }
                #endif
            }
            .task(id: current.id) {
                // Let the swap finish moving before spending time building the next neighbour.
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                mountedIDs = [previous.id, current.id, next.id]
                // With the hand at rest, take the neighbours' pictures for the next swipe, lit as things are now.
                try? await Task.sleep(for: .milliseconds(700))
                guard !sliding, !Task.isCancelled else { return }
                BodyStills.matched(previous.id)
                await Task.yield()
                BodyStills.matched(next.id)
            }
            .simultaneousGesture(
                // Measured against the camera screen itself, which holds still while the body slides, and which is
                // turned on its side on the lock screen: measured against the phone, a sideways swipe there read as up and down.
                DragGesture(minimumDistance: 8, coordinateSpace: .named("cameraScreen"))
                    .onChanged { value in
                        // Not while a picture is being taken or a video is running: the camera cannot change then.
                        guard !settling, tracking || model.status == .ready,
                              !TurnGuard.recentlyTurning, !TurnGuard.isOnAControl(value.startLocation) else { return }
                        let dx = value.translation.width, dy = value.translation.height
                        // Only a clearly sideways drag picks the camera up; a press that wandered does not.
                        if !tracking {
                            guard abs(dx) > abs(dy) * 1.3 else { return }
                            tracking = true
                            beginSliding(previous: previous.id, current: current.id, next: next.id)
                        }
                        drag = dx
                    }
                    .onEnded { value in
                        guard tracking else { return }
                        tracking = false
                        let flung = abs(value.predictedEndTranslation.width) > width * 0.5
                        if abs(drag) > width * 0.28 || flung {
                            finish(drag < 0 ? 1 : -1, width: width)
                        } else {
                            withAnimation(.snappy(duration: 0.2)) { drag = 0 } completion: { sliding = false }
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
        .background(CaptureButtonBridge { down in
            if down { model.shutterDown() } else { Task { await model.shutterUp() } }
        })
        .coordinateSpace(.named("cameraScreen"))
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .task {
            if Device.hasHinge { OrientationLock.set(OrientationLock.camera) }
            Feedback.startup()
            await model.appear()
            await hintIfNew()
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
            tracking = false; sliding = false; drag = 0
            OrientationLock.set(OrientationLock.free)
            Task { await model.disappear() }
        }
        .onChange(of: scenePhase) { _, phase in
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
            } else if let before = brightnessBefore {
                screen.brightness = before
                brightnessBefore = nil
            }
        }
        .onChange(of: model.status) { old, status in
            switch (old, status) {
            case (.recording, _): Feedback.recordStop()
            case (_, .recording): Feedback.recordStart()
            case (_, .saving): Feedback.shutter()
            case (.saving, .reviewing) where !printsSeen:
                // Never in the way: it shows after the picture is taken, and takes no touches.
                Task {
                    withAnimation(.spring(duration: 0.45, bounce: 0.25)) { pointing = true }
                    try? await Task.sleep(for: .seconds(4))
                    withAnimation(.easeOut(duration: 0.4)) { pointing = false }
                }
            case (_, .failed): Feedback.error()
            default: break
            }
        }
        .onChange(of: model.camera.id, initial: true) { _, id in Feedback.camera = id }
        .onChange(of: model.lockedPresses) { _, _ in
            Feedback.locked()
            UIAccessibility.post(notification: .announcement, argument: "Wind the film wheel first")
        }
        // A second, firmer tap when a slow picture is safely taken: the hands can move again.
        .onChange(of: model.holdStill) { _, holding in
            if holding { UIAccessibility.post(notification: .announcement, argument: "Hold still") } else { Feedback.released() }
        }
        .onChange(of: model.zoom) { _, _ in Feedback.zoom() }
        .onChange(of: model.timerRemaining) { _, remaining in
            if remaining != nil { Feedback.beep() }
        }
    }

    /// Takes a still of the camera in hand as it looks this instant, gathers its neighbours', and switches to sliding those.
    private func beginSliding(previous: String, current: String, next: String) {
        var gathered: [String: UIImage] = [:]
        // Nothing is drawn here: taking pictures at this moment made the camera wait before following the finger.
        gathered[previous] = BodyStills.kept(previous)
        gathered[next] = BodyStills.kept(next)
        _ = current
        stills = gathered
        dissolving = false
        cover = 1
        sliding = true
    }

    /// Slides the neighbouring camera fully into place, then makes it the one in hand.
    private func finish(_ offset: Int, width: CGFloat) {
        settling = true
        withAnimation(.snappy(duration: 0.22)) {
            drag = offset > 0 ? -width : width
        } completion: {
            let before = model.camera.id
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
                guard !sliding else { return }
                dissolving = false
                cover = 1
            }
            if model.camera.id != before {
                knowsTheWay = true
                withAnimation(.easeOut(duration: 0.25)) { hinting = false }
                Feedback.camera = model.camera.id
                Feedback.swap()
            }
        }
    }

    /// Two strips of label tape, shown until the first camera change and for a few seconds each launch before
    /// that: how to pick up another camera, and where the pictures go.
    private func hintIfNew() async {
        #if DEBUG
        // Runs driven by launch arguments are for looking at the cameras, not at the hint.
        if UserDefaults.standard.string(forKey: "camera") != nil { return }
        #endif
        guard !knowsTheWay else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !knowsTheWay else { return }
            withAnimation(.spring(duration: 0.45, bounce: 0.25)) { hinting = true }
            try? await Task.sleep(for: .seconds(8))
            withAnimation(.easeOut(duration: 0.4)) { hinting = false }
        }
    }

    /// For assistive actions, which have no drag: slide the next camera in as a swipe would.
    private func swap(by offset: Int) {
        guard !settling, screenWidth > 0 else { return }
        beginSliding(previous: Finds.shared.camera(after: model.camera.id, by: -1).id, current: model.camera.id,
                     next: Finds.shared.camera(after: model.camera.id, by: 1).id)
        drag = offset > 0 ? -1 : 1
        finish(offset, width: screenWidth)
    }
}

/// Which body goes with which camera.
@MainActor enum CameraBodies {
    @ViewBuilder static func body(for camera: CameraSpec, model: CameraModel) -> some View {
        switch camera.id {
        case "silver-brick": SilverBrick3DBody(model: model)
        case "disposable": Disposable3DBody(model: model)
        case "instant": Instant3DBody(model: model)
        case "flip-phone": Handheld3DBody(model: model)
        case "camcorder": Camcorder3DBody(model: model)
        case "toy": Toy3DBody(model: model)
        case "bw-rangefinder": Rangefinder3DBody(model: model)
        case "tough": Tough3DBody(model: model)
        case "superzoom": PointAndShoot3DBody(model: model)
        default: PinkCompact3DBody(model: model)
        }
    }
}

/// What a new owner needs to know, on label tape stuck to the camera.
private struct WayHint: View {
    var body: some View {
        HStack(spacing: 10) {
            Text("‹  SWIPE FOR ANOTHER CAMERA  ›").modifier(Taped(tape: .black, size: 12, lean: -0.8))
            Text(Device.say(duo: "OPEN THE PHONE FOR YOUR PRINTS", phone: "YOUR PRINTS ARE IN THE DRAWER", pad: "YOUR PRINTS ARE IN THE DRAWER")).modifier(Taped(tape: .red, size: 12, lean: 0.7))
        }
        .accessibilityElement(children: .combine)
    }
}
