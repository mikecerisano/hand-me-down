import SwiftUI
import UIKit

/// Keep the drawer (and its presented editor) alive while a single camera
/// is being tried. Each window owns its session. Only a real close followed
/// by an open should send the photographer back to the editor.
@MainActor @Observable final class HingeRouting {
    enum Phase { case idle, inside, cover, returning }
    private(set) var reading = DebugOverrides.hinge
    private(set) var phase = Phase.idle
    private var owner: UUID?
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

    @State private var trial = HingeRouting()
    private var reading: HingeReading? { trial.reading }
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
                                .fixedSize().padding(.trailing, 6)
                            }
                            .transition(.opacity)
                    } else {
                        camera()
                    }
                case .scrapbook:
                    scrapbook()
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
            if new == .absent {
                // A phone's camera is held on its side, whatever the rotation lock says; its drawer any way up.
                OrientationLock.set(Device.isPad || padDrawer ? OrientationLock.free : OrientationLock.camera)
                #if DEBUG
                // `-sideways YES` turns a plain phone on its side, for checking the camera in a simulator.
                if UserDefaults.standard.bool(forKey: "sideways") { OrientationLock.set(.landscapeRight) }
                #endif
            }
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
            // A device with no hinge may never report; give it a moment, then say so.
            try? await Task.sleep(for: .seconds(1))
            if reading == nil { trial.hingeChanged(.absent) }
        }
    }
}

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
