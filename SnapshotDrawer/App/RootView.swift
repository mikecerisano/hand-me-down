import SwiftUI
import UIKit

/// Keep the drawer (and its presented editor) alive while a single camera
/// is being tried. Each window owns its session. Only a real close followed
/// by an open should send the photographer back to the editor.
@MainActor @Observable final class HingeRouting {
    enum Phase { case idle, inside, cover, returning }
    private(set) var reading: HingeReading?
    private(set) var phase = Phase.idle
    private var owner: UUID?
    private let memory: HingeMemory?

    /// A phone already known to have no hinge starts as one. If a hinge ever reports, that puts it right.
    init(memory: HingeMemory? = nil) {
        self.memory = memory
        reading = DebugOverrides.hinge ?? (memory?.hasHinge == false ? .absent : nil)
    }
    #if !LOCKSCREEN
    let workshop = WorkshopRouter()
    private(set) var editorFolds = 0

    func shouldLeaveEditor(slot: UUID, after lastFold: Int) -> Bool {
        editorFolds > lastFold && workshop.session?.id == slot && reading == .closed && phase == .idle
    }

    func acceptsFoldExit(slot: UUID, generation: Int) -> Bool {
        generation > 0 && generation == editorFolds && workshop.session?.id == slot && reading == .closed && phase == .idle
    }
    #endif

    func begin(_ slot: UUID) {
        owner = slot
        phase = .inside
    }

    func hingeChanged(_ reading: HingeReading) {
        // A presenting view can lose its hinge during the screen handoff.
        // A Duo in Try remains a Duo until its screen reports the new angle.
        if phase != .idle, reading == .absent, self.reading != .absent { return }
        #if !LOCKSCREEN
        // A cover opened via Safari can already be closed. Only a new fold
        // from the inner editor should save and leave. Try owns its own fold.
        if phase == .idle, workshop.session != nil, reading == .closed,
           self.reading == .fullyOpen || self.reading == .partiallyOpen {
            editorFolds += 1
        }
        #endif
        self.reading = reading
        memory?.learn(reading)
        switch (phase, reading) {
        case (.inside, .closed), (.returning, .closed): phase = .cover
        case (.cover, .fullyOpen), (.cover, .partiallyOpen): phase = .returning
        default: break
        }
    }

    func end(_ slot: UUID) {
        guard slot == owner else { return }
        phase = .idle
        owner = nil
    }
}

/// Switches between the camera (closed) and the scrapbook (open) from the hinge.
struct RootView<Camera: View, Scrapbook: View>: View {
    #if !LOCKSCREEN
    let library: PhotoLibrary
    let cameraModel: CameraModel
    #endif
    @ViewBuilder var camera: () -> Camera
    @ViewBuilder var scrapbook: () -> Scrapbook

    @State private var trial = HingeRouting(memory: HingeMemory())
    private var reading: HingeReading? { trial.reading }
    @Environment(\.scenePhase) private var scenePhase
    /// On an iPad: whether the drawer is out. It opens on the camera.
    @State private var padDrawer = DebugOverrides.drawerOut || {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "tidyFirst")
        #else
        return false
        #endif
    }()

    var body: some View {
        GeometryReader { geometry in
            let sideways = geometry.size.width > geometry.size.height
            ZStack {
                Color.black.ignoresSafeArea()
                // Anything without a hinge has a label to press for the drawer and one for the camera. Turning a
                // phone to change over failed for everyone who keeps rotation locked.
                let plain = reading == .absent
                let pad = Device.isPad && plain
                let mode = reading.map { state -> AppMode in
                    #if !LOCKSCREEN
                    // Never leave the ordinary finder running under a linked Workshop.
                    if trial.workshop.session != nil { return .scrapbook }
                    #endif
                    if plain { return padDrawer ? .scrapbook : .camera }
                    if trial.phase != .idle { return .scrapbook }
                    return appMode(for: state, sideways: sideways)
                }
                switch mode {
                case .camera:
                    if pad {
                        // The camera at the Duo cover's shape, as large as the iPad allows, and under it the way to the drawer.
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            camera()
                                .aspectRatio(678.0 / 466.0, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                            Button("DRAWER  ›") {
                                Feedback.drawer()
                                withAnimation(.easeInOut(duration: 0.3)) { padDrawer = true }
                            }
                            .buttonStyle(LabelTape(tape: .red, size: 16, lean: -0.8, minimumHitHeight: 44))
                            .accessibilityLabel("Open the drawer")
                            #if !LOCKSCREEN
                            .modifier(NewPrintInDrawer(model: cameraModel, width: 44, from: CGSize(width: 0, height: -70)))
                            #endif
                            .padding(.vertical, 18)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .transition(.opacity)
                    } else if reading == .absent {
                        // No cover screen to fill: the camera sits in the middle at the Duo cover's shape.
                        camera()
                            .aspectRatio(678.0 / 466.0, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                            .padding(.vertical, 6)
                            // Reserve the drawer label's space within the safe area.
                            // Matching margins keep the camera centered on small phones.
                            .padding(.horizontal, 96)
                            .overlay(alignment: .trailing) {
                                // In the empty space beside the camera, where a Duo has none: the way to the drawer.
                                Button("DRAWER ›") {
                                    Feedback.drawer()
                                    withAnimation(.easeInOut(duration: 0.3)) { padDrawer = true }
                                }
                                .buttonStyle(LabelTape(tape: .red, size: 12, lean: -0.8, minimumHitHeight: 44))
                                .accessibilityLabel("Open the drawer")
                                .fixedSize()
                                // Any larger and it would cover the camera's own controls.
                                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                                .accessibilityShowsLargeContentViewer { Label("Drawer", systemImage: "tray.full") }
                                #if !LOCKSCREEN
                                .modifier(NewPrintInDrawer(model: cameraModel, width: 40, from: CGSize(width: -70, height: 0)))
                                #endif
                                .padding(.trailing, 6)
                            }
                            .transition(.opacity)
                    } else {
                        camera()
                    }
                case .scrapbook:
                    scrapbook()
                        // Opened from the Home Screen with the phone already unfolded, no camera has been up to free the turning.
                        .onAppear { if !plain { OrientationLock.set(OrientationLock.free) } }
                        .environment(trial)
                        .environment(\.backToCamera, plain ? { withAnimation(.easeInOut(duration: 0.3)) { padDrawer = false } } : nil)
                        .transition(.opacity)
                case nil: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: sideways, initial: true) { _, sideways in Device.padUpright = Device.isPad && !sideways }
        }
        #if !LOCKSCREEN
        .modifier(WorkshopLink(library:library, cameraModel:cameraModel, trial:trial, drawer:$padDrawer))
        // The camera's button must bring up the camera, even if the drawer was left out. A hinge decides for itself,
        // and an open Workshop is never taken away.
        .onChange(of: SideWanted.shared.side == nil ? nil : reading, initial: true) { _, known in
            guard let known, let side = SideWanted.shared.answer(),
                  known == .absent, trial.workshop.session == nil else { return }
            padDrawer = side == .drawer
        }
        // A draft put away in the Workshop is worth keeping too.
        .onChange(of: trial.workshop.dismissals) { DrawerProtection.shared.setupChanged(library) }
        .overlay(alignment: .top) {
            // Stays above both sides of a fold. Do not interrupt playback with a modal alert.
            if let message = cameraModel.captureNotice {
                Button {
                    cameraModel.acknowledgeCaptureNotice()
                } label: {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                        Text(message).font(.headline)
                        Image(systemName: "xmark.circle.fill")
                    }
                    .foregroundStyle(.white).padding(.horizontal, 16)
                    .frame(minHeight: 44).background(.black.opacity(0.9), in: Capsule())
                }
                .accessibilityLabel(message)
                .accessibilityHint("Dismiss this message")
                .padding(8)
                .onAppear { UIAccessibility.post(notification: .announcement, argument: message) }
            }
        }
        #endif
        .onChange(of: reading, initial: true) { _, new in
            guard let new else { return }
            Device.hasHinge = new != .absent
            #if !LOCKSCREEN
            cameraModel.hinged(Device.hasHinge)
            #endif
            if new == .absent {
                // A phone's camera is held on its side, whatever the rotation lock says; its drawer any way up.
                OrientationLock.set(Device.isPad || padDrawer ? OrientationLock.free : OrientationLock.camera)
                #if DEBUG
                // `-sideways YES` turns a plain phone on its side, for checking the camera in a simulator.
                if UserDefaults.standard.bool(forKey: "sideways") { OrientationLock.set(.landscapeRight) }
                #endif
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // At launch the first request can come before the window is ready to turn. Ask again if the camera still wants it.
            guard phase == .active, reading == .absent, !Device.isPad, OrientationLock.mask == OrientationLock.camera else { return }
            OrientationLock.set(OrientationLock.camera)
        }
        .onChange(of: padDrawer) { _, out in
            guard reading == .absent, !Device.isPad else { return }
            OrientationLock.set(out ? OrientationLock.free : OrientationLock.camera)
        }
        .background {
            if DebugOverrides.hinge == nil, #available(iOS 27.1, *) {
                HingeReader(onReading: trial.hingeChanged)
            }
        }
        .task {
            // Hinges are read on iOS 27.1 and later. Before that there is no hinge to read.
            guard #available(iOS 27.1, *) else {
                if reading == nil { trial.hingeChanged(.absent) }
                return
            }
            // A device with no hinge may never report; give it a moment, then say so. Only its first launch waits.
            try? await Task.sleep(for: .seconds(1))
            if reading == nil { trial.hingeChanged(.absent) }
        }
    }
}

#if !LOCKSCREEN
/// When a print goes into the drawer on a device with no hinge: once it has been looked at, and only until
/// the drawer has first been opened.
enum PrintArrival {
    static func lands(from old: CameraModel.Status, to new: CameraModel.Status, taken: Int, landed: Int, seen: Bool) -> Bool {
        old == .reviewing && new != .reviewing && taken > landed && !seen
    }
}

/// Shows where a picture went: a little print slides from the camera behind the DRAWER label, the label gives
/// a hop, and a corner of the print is left peeking out until the drawer is opened.
private struct NewPrintInDrawer: ViewModifier {
    let model: CameraModel
    let width: CGFloat
    /// Where the print comes from, measured from where it ends up.
    let from: CGSize
    @AppStorage("printsSeen") private var printsSeen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picture: CGImage?
    @State private var landed = 0
    @State private var hopping = false

    func body(content: Content) -> some View {
        content
            .background {
                if landed > 0, !printsSeen {
                    print
                        .id(landed)
                        .transition(.asymmetric(insertion: reduceMotion ? .opacity : .offset(from).combined(with: .opacity),
                                                removal: .opacity))
                }
            }
            .scaleEffect(hopping ? 1.1 : 1)
            .onChange(of: model.status) { old, new in
                guard PrintArrival.lands(from: old, to: new, taken: model.frameCount, landed: landed, seen: printsSeen) else { return }
                land()
            }
            // A clip is not shown back, so it goes straight in.
            .onChange(of: model.clipsSaved) {
                if !printsSeen { land() }
            }
    }

    private func land() {
        // The screen still holds the print it was showing, or the last frame filmed.
        picture = model.lcdImage?.cgImage
        withAnimation(.easeInOut(duration: 0.45)) { landed = model.frameCount } completion: { hop() }
    }

    private func hop() {
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.1)) { hopping = true } completion: {
            withAnimation(.spring(duration: 0.4, bounce: 0.5)) { hopping = false }
        }
    }

    private var print: some View {
        ZStack {
            Color(white: 0.22)
            if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill() }
        }
        .frame(width: width * 0.86, height: width * 0.62)
        .clipped()
        .padding(width * 0.07)
        .background(Color(red: 0.97, green: 0.96, blue: 0.93))
        .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
        .rotationEffect(.degrees(4))
        .offset(y: -width / 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif

/// Reads the hinge through UIKit, whose handler is called with the starting state as well as changes.
@available(iOS 27.1, *)
struct HingeReader: UIViewRepresentable {
    var onReading: (HingeReading) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        let onReading = onReading
        view.addInteraction(UIHingeInteraction { _, update in
            onReading(HingeReading(update.hinge))
        })
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Launch arguments for driving the app without real hardware: `-hinge closed|open|absent`.
enum DebugOverrides {
    /// `-padDrawer YES` starts a device with no hinge in its drawer.
    static var drawerOut: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "padDrawer")
        #else
        false
        #endif
    }
    /// `-editing YES` opens a print with the bench already out.
    static var editing: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "editing")
        #else
        false
        #endif
    }

    static var hinge: HingeReading? {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "hinge") {
        case "closed": return .closed
        case "open": return .fullyOpen
        case "absent": return .absent
        default: return nil
        }
        #else
        return nil
        #endif
    }
}
