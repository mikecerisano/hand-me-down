import SwiftUI
import UIKit

/// The camera bag and the shelf. What is in the bag is carried: a swipe on the camera goes between those
/// alone. What is on the shelf stays at home, found and kept but out of the way. The cameras themselves lie
/// here: tap one to set it up, hold one and drag it to move it between the bag and the shelf.
struct CameraBagView: View {
    let model: ScrapbookModel
    let cameras: CameraModel?
    var close: () -> Void
    @State private var tuning: CameraSpec?
    @State private var refused: String?
    /// The camera picked up to be moved, how far it has been carried, and where the finger is on the screen.
    @State private var lifted: String?
    @State private var carriedBy = CGSize.zero
    @State private var finger = CGPoint.zero
    /// Where the shelf begins on the screen: a camera let go below it is on the shelf, above it in the bag.
    @State private var shelfTop = CGFloat.infinity
    @State private var putDown = Date.distantPast
    @Environment(\.horizontalSizeClass) private var widthClass
    private var finds: Finds { .shared }

    private static let ink = Color(red: 0.25, green: 0.16, blue: 0.09)
    /// The strip along the edge of the screen that stands for the other place while a camera is carried.
    private static let edge: CGFloat = 76

    private var bodyWidth: CGFloat { widthClass == .compact ? 150 : 190 }

    var body: some View {
        GeometryReader { geometry in
            let screen = geometry.frame(in: .global)
            ZStack {
                Desk().ignoresSafeArea()
                ScrollView {
                    let available = finds.cameras
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .center) {
                            Text("CAMERA BAG").modifier(Taped(tape: .blue, size: 18, lean: -1)).accessibilityAddTraits(.isHeader)
                            Spacer()
                            Button("DONE") { close() }.buttonStyle(LabelTape(tape: .green, size: 14, lean: 0.8))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            if available.contains(where: { $0.cameraPack != nil }) {
                                Text("All \(CameraCatalog.included.count) default cameras stay free. Extra packs are free to try in this beta and will be sold separately on the App Store.")
                                    .font(.custom("AvenirNext-DemiBold", size: 14))
                                    .accessibilityIdentifier("bag-pack-note")
                            }
                            Text("Tap to set up a camera. Hold and drag it to the shelf to skip it when you swipe.")
                                .font(.custom("AvenirNext-Medium", size: 14))
                        }
                        .foregroundStyle(Self.ink)
                        .fixedSize(horizontal: false, vertical: true)

                        HandmadeRow(model:model,close:close)
                        section("In the bag", available.filter { !finds.shelved.contains($0.id) }, carried: true)
                        section("On the shelf", available.filter { finds.shelved.contains($0.id) }, carried: false)

                        let unfound = CameraCatalog.included.filter { !available.contains($0) }.count
                        if unfound > 0 {
                            Text(unfound == 1 ? "One more camera is still to turn up in the drawer." : "\(unfound) more cameras are still to turn up in the drawer.")
                                .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(Self.ink.opacity(0.75))
                        }
                    }
                    .padding(.horizontal, 22).padding(.vertical, 20)
                }
            }
            // While a camera is carried, the edge of the screen stands for the other place, so it can be
            // reached even when a long row of cameras has pushed it out of sight.
            .overlay(alignment: liftedIsCarried ? .bottom : .top) {
                if let lifted {
                    let over = goes(carried: liftedIsCarried, at: finger, screen: screen)
                    Text(liftedIsCarried ? "DROP HERE FOR THE SHELF" : "DROP HERE FOR THE BAG")
                        .modifier(Taped(tape: liftedIsCarried ? .black : .red, size: 13, lean: liftedIsCarried ? 0.6 : -0.6))
                        .scaleEffect(over ? 1.12 : 1)
                        .frame(maxWidth: .infinity).frame(height: Self.edge)
                        .background(Color.black.opacity(over ? 0.45 : 0.25))
                        .animation(.spring(duration: 0.25, bounce: 0.3), value: over)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .id(lifted)
                }
            }
            .onChange(of: geometry.size) { _, _ in lifted = nil; carriedBy = .zero }
            .environment(\.bagScreen, screen)
        }
        .overlay(alignment: .bottom) {
            if let refused {
                Text(refused).font(.custom("AvenirNext-DemiBold", size: 14)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.black.opacity(0.78), in: Capsule())
                    .padding(.bottom, 24)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: refused)
        .overlay {
            if let tuning {
                CameraTuner(camera: tuning, model: model) {
                    withAnimation(.spring(duration: 0.35, bounce: 0.2)) { self.tuning = nil }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
            }
        }
        .onDisappear { model.forgetTuning() }
        #if DEBUG
        // `-tuneFirst <camera id>` opens that camera on the bench for a simulator screenshot.
        .onAppear {
            if let id = UserDefaults.standard.string(forKey: "tuneFirst") { tuning = CameraCatalog.camera(id: id) }
        }
        #endif
        .statusBarHidden()
    }

    private var liftedIsCarried: Bool { lifted.map { finds.isCarried($0) } ?? true }

    /// Whether a camera let go here changes places: past where the shelf begins, or on the strip at the edge.
    private func goes(carried: Bool, at point: CGPoint, screen: CGRect) -> Bool {
        carried ? point.y >= min(shelfTop, screen.maxY - Self.edge) : point.y < shelfTop || point.y <= screen.minY + Self.edge
    }

    @ViewBuilder private func section(_ title: String, _ row: [CameraSpec], carried: Bool) -> some View {
        Text(title.uppercased()).modifier(Taped(tape: carried ? .red : .black, size: 13, lean: carried ? -0.6 : 0.6))
            .accessibilityAddTraits(.isHeader)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { if !carried { shelfTop = $0 } }
        if row.isEmpty {
            Text(carried ? "Nothing in the bag." : "Nothing on the shelf. Hold a camera and drag it down here to leave it at home.")
                .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(Self.ink.opacity(0.75))
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: bodyWidth, maximum: bodyWidth + 30), spacing: 18)], alignment: .leading, spacing: 20) {
                ForEach(row) { camera in
                    BagCamera(camera: camera, cameras: cameras, width: bodyWidth, carried: carried,
                              inHand: camera.id == cameras?.camera.id, tuned: CameraDefaults.shared.edits(for: camera.id) != nil,
                              lifted: lifted == camera.id, carriedBy: lifted == camera.id ? carriedBy : .zero,
                              tap: {
                                  // Putting a camera down is not a tap on it.
                                  guard lifted == nil, Date.now.timeIntervalSince(putDown) > 0.4 else { return }
                                  withAnimation(.spring(duration: 0.35, bounce: 0.2)) { tuning = camera }
                              },
                              carry: { by, at in
                                  if lifted != camera.id {
                                      UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                      withAnimation(.spring(duration: 0.25, bounce: 0.3)) { lifted = camera.id }
                                  }
                                  carriedBy = by
                                  finger = at
                              },
                              letGo: { at, screen in
                                  let moves = at.map { goes(carried: carried, at: $0, screen: screen) } ?? false
                                  putDown = .now
                                  withAnimation(.spring(duration: 0.4, bounce: 0.25)) {
                                      lifted = nil
                                      carriedBy = .zero
                                  }
                                  if moves { move(camera, carried: carried) }
                              },
                              move: { move(camera, carried: carried) })
                }
            }
            // The camera in the air passes over everything, the other place included.
            .zIndex(row.contains { $0.id == lifted } ? 1 : 0)
        }
    }

    private func move(_ camera: CameraSpec, carried: Bool) {
        if carried { shelve(camera) } else { withAnimation(.spring(duration: 0.4, bounce: 0.25)) { finds.carry(camera.id) } }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func shelve(_ camera: CameraSpec) {
        var left = false
        withAnimation(.spring(duration: 0.4, bounce: 0.25)) { left = finds.shelve(camera.id) }
        guard left else {
            say("One camera always stays in the bag.")
            return
        }
        // The camera in hand put away: the next one in the bag is picked up in its place.
        if let cameras, cameras.camera.id == camera.id { cameras.step(1) }
    }

    private func say(_ note: String) {
        refused = note
        UIAccessibility.post(notification: .announcement, argument: note)
        Task {
            try? await Task.sleep(for: .seconds(3))
            if refused == note { refused = nil }
        }
    }
}

private struct BagPictureKey: Hashable {
    let camera: String
    let wear: Int
    let width: CGFloat
    let scale: CGFloat
    let hasHinge: Bool
}

/// The small stills of the cameras in the bag, kept for as long as the app runs.
@MainActor @Observable private final class BagPictures {
    static let shared = BagPictures()
    private(set) var kept: [BagPictureKey: UIImage] = [:]

    func keep(_ image: UIImage, key: BagPictureKey) {
        // Retire scuffs from earlier wear levels while retaining the current
        // sizes, which can be visible at the same time in different windows.
        kept = kept.filter { $0.key.camera != key.camera || $0.key.wear == key.wear }
        kept[key] = image
    }
}

/// This view goes away as soon as the small picture replaces it, taking the
/// full-size SceneKit snapshot with it.
private struct BagPortrait: View {
    let camera: CameraSpec
    let cameras: CameraModel
    let pictureKey: BagPictureKey
    @State private var freezer = BodyFreezer()

    var body: some View {
        FoundCamera(camera: camera, model: cameras, width: pictureKey.width)
            .environment(\.bodyFreezer, freezer)
            .task(id: freezer.readyKey) {
                guard !Task.isCancelled, freezer.readyKey != nil, BagPictures.shared.kept[pictureKey] == nil else { return }
                let probe = BagPictureProbe()
                let renderer = ImageRenderer(content: FoundCamera(camera: camera, model: cameras, width: pictureKey.width, shadowed: false)
                    .environment(\.bodyFreezer, freezer).environment(\.bagPictureProbe, probe))
                renderer.scale = pictureKey.scale
                guard let image = renderer.uiImage, probe.found else { return }
                BagPictures.shared.keep(image, key: pictureKey)
            }
    }
}

extension EnvironmentValues {
    /// The bag's own screen, so a camera let go knows where the edges are.
    @Entry var bagScreen = CGRect.zero
}

/// One camera lying in the bag or on the shelf: the thing itself, with its name under it.
private struct BagCamera: View {
    let camera: CameraSpec
    let cameras: CameraModel?
    let width: CGFloat
    let carried: Bool
    let inHand: Bool
    let tuned: Bool
    let lifted: Bool
    let carriedBy: CGSize
    var tap: () -> Void
    var carry: (CGSize, CGPoint) -> Void
    var letGo: (CGPoint?, CGRect) -> Void
    var move: () -> Void
    @Environment(\.bagScreen) private var screen
    @Environment(\.displayScale) private var displayScale

    private var pictureKey: BagPictureKey {
        BagPictureKey(camera: camera.id, wear: Wear.level(for: camera.id), width: width,
                      scale: displayScale, hasHinge: Device.hasHinge)
    }

    private var badge: String { camera.cameraPack == nil ? "Default" : "Extra pack" }

    private static let ink = Color(red: 0.25, green: 0.16, blue: 0.09)

    var body: some View {
        VStack(spacing: 7) {
            Group {
                if let picture = BagPictures.shared.kept[pictureKey] {
                    // A small still of the camera: all the bag ever needs once it has been drawn.
                    Image(uiImage: picture).resizable().frame(width: width, height: width * 466 / 678)
                        .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
                        .accessibilityHidden(true)
                } else if let cameras {
                    // The first time only: the body itself, until its picture has been taken.
                    BagPortrait(camera: camera, cameras: cameras, pictureKey: pictureKey)
                        .id(pictureKey)
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.25)).frame(width: width, height: width * 466 / 678)
                }
            }
            // A camera left at home is a little out of the light.
            .opacity(carried || lifted ? 1 : 0.8)
            .saturation(carried || lifted ? 1 : 0.6)
            .overlay(alignment: .topTrailing) {
                if inHand { Text("IN HAND").modifier(Taped(tape: .green, size: 9, lean: 2)).padding(4) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(camera.name).font(.custom("AvenirNextCondensed-Bold", size: 15)).foregroundStyle(Self.ink)
                    if tuned { Image(systemName: "slider.horizontal.3").font(.system(size: 11, weight: .bold)).foregroundStyle(Self.ink.opacity(0.7)) }
                }
                HStack(spacing: 4) {
                    Text(badge.uppercased())
                        .modifier(Taped(tape: camera.cameraPack == nil ? .black : .blue, size: 10, lean: -0.8))
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    Spacer(minLength: 0)
                    Text(camera.era).font(.custom("AvenirNextCondensed-DemiBold", size: 13)).foregroundStyle(Self.ink.opacity(0.65))
                }
            }
            .padding(.horizontal, 4)
            .opacity(lifted ? 0 : 1)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        // Each one lies a little crooked, the same way every time; picked up, it is held straight and nearer.
        .rotationEffect(.degrees(lifted ? 0 : Double(camera.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 5 - 2) * 0.8))
        .scaleEffect(lifted ? 1.1 : 1)
        .offset(carriedBy)
        .zIndex(lifted ? 1 : 0)
        .onTapGesture { tap() }
        .gesture(HoldAndCarry(changed: carry, ended: { letGo($0, screen) }))
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("bag-\(camera.id)")
        .accessibilityLabel("\(camera.name), \(camera.era), \(badge)\(inHand ? ", in hand" : "")\(tuned ? ", set up your way" : "")")
        .accessibilityValue(carried ? "In the bag" : "On the shelf")
        .accessibilityHint("Sets up this camera")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap() }
        .accessibilityAction(named: carried ? "Leave on the shelf" : "Put in the bag") { move() }
    }
}

/// A finger held still on something picks it up; from then on it follows the finger until let go. Until it
/// is picked up, the same finger moving scrolls as usual.
private struct HoldAndCarry: UIGestureRecognizerRepresentable {
    /// How far it has been carried, and where the finger is on the screen.
    var changed: (CGSize, CGPoint) -> Void
    /// Where it was let go, or nil if the touch was taken away.
    var ended: (CGPoint?) -> Void

    final class Coordinator { var start: CGPoint? }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.3
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let here = context.converter.location(in: .global)
        switch recognizer.state {
        case .began:
            context.coordinator.start = here
            changed(.zero, here)
        case .changed:
            guard let start = context.coordinator.start else { return }
            changed(CGSize(width: here.x - start.x, height: here.y - start.y), here)
        case .ended:
            context.coordinator.start = nil
            ended(here)
        case .cancelled, .failed:
            context.coordinator.start = nil
            ended(nil)
        default: break
        }
    }
}

/// One camera on the bench: the newest picture as this camera takes it, and the rulers that set how it
/// takes every picture from now on.
private struct CameraTuner: View {
    let camera: CameraSpec
    let model: ScrapbookModel
    var close: () -> Void
    @State private var draft = Edits()
    /// True while the picture is held down, to see the camera as it came.
    @State private var comparing = false

    private var saved: Edits { CameraDefaults.shared.edits(for: camera.id) ?? Edits() }
    private var changed: Bool { draft.light != saved }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width > geometry.size.height
            ZStack {
                // Dark enough that the bag behind does not show through the words.
                Color.black.opacity(0.96).ignoresSafeArea()
                if wide {
                    // Side by side, as at the editing bench: the whole picture and every ruler in view at once.
                    HStack(spacing: 22) {
                        picture.frame(maxWidth: .infinity, maxHeight: .infinity)
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 14) { header; trait; rulers; buttons; note }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(width: 336)
                    }
                    .padding(.horizontal, 22).padding(.vertical, 18)
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 14) { header; picture; trait; rulers; buttons; note }
                            .padding(.horizontal, 18).padding(.vertical, 16)
                            .frame(maxWidth: 620)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .onAppear {
            draft = saved
            model.clearTuningDraft()
            model.tune(camera.id, edits: draft)
        }
        .onChange(of: model.sampleSource) { _, _ in
            comparing = false
            model.clearTuningDraft()
            model.tune(camera.id, edits: draft)
        }
        .onDisappear { model.clearTuningDraft() }
        .statusBarHidden()
    }

    private var header: some View {
        HStack {
            Button("‹ BACK") { close() }.buttonStyle(LabelTape(size: 12, lean: -0.8))
            Spacer()
            Text(camera.name.uppercased()).modifier(Taped(tape: .red, size: 15, lean: 0.6)).accessibilityAddTraits(.isHeader)
        }
    }

    private var trait: some View {
        Text("\(camera.era): \(camera.trait)")
            .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(.white.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var buttons: some View {
        // Side by side where there is room; one above the other in the narrow column beside the picture.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { resetButton; Spacer(); saveButton }
            VStack(spacing: 10) { saveButton; resetButton }
        }
    }

    private var resetButton: some View {
        Button("AS IT CAME") {
            draft = Edits()
            showComparison(false)
        }
        .buttonStyle(LabelTape(size: 13, lean: -0.6))
        .disabled(draft.light.isUntouched).opacity(draft.light.isUntouched ? 0.4 : 1)
        .accessibilityLabel("Put every ruler back to rest")
    }

    private var saveButton: some View {
        Button("SAVE FOR THIS CAMERA") {
            CameraDefaults.shared.set(draft, for: camera.id)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            close()
        }
        .buttonStyle(LabelTape(tape: .green, size: 13, lean: 0.6))
        .disabled(!changed).opacity(changed ? 1 : 0.4)
    }

    private var note: some View {
        Text("Saved settings show in the camera's screen and go on every picture it takes from now on. Each picture can still be changed afterwards.")
            .font(.custom("AvenirNext-Medium", size: 12)).foregroundStyle(.white.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The test picture: as this camera takes it with the rulers where they are, or as it came while held.
    @ViewBuilder private var picture: some View {
        if model.testPicture == nil {
            VStack(spacing: 8) {
                Image(systemName: "photo").font(.system(size: 30)).foregroundStyle(.white.opacity(0.5))
                Text("Take a picture first: settings are tried out on your newest one.")
                    .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).aspectRatio(4 / 3, contentMode: .fit)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        } else if model.unavailablePreview == camera.id {
            VStack(spacing: 12) {
                Text("Couldn’t make a test print from the latest photo.")
                    .font(.custom("AvenirNext-Medium", size: 14)).multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.8))
                Button("TRY AGAIN") {
                    comparing = false
                    model.tune(camera.id, edits: draft, comparisonChanged: true)
                }
                .buttonStyle(LabelTape(tape: .blue, size: 12, lean: -0.6))
            }
            .padding(12).frame(maxWidth: .infinity).aspectRatio(4 / 3, contentMode: .fit)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        } else {
            let shown = model.tuningImage(for: camera.id)
            Color(white: 0.15).aspectRatio(4 / 3, contentMode: .fit)
                .overlay {
                    // One not yet drawn comes up out of the dark, never popping in while the bench is still arriving.
                    if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFit().transition(.opacity) } else { ProgressView().tint(.white) }
                }
                .animation(.easeOut(duration: 0.25), value: shown == nil)
                // The paper stops at its own edge: it must not run on into the margin beside the screen.
                .padding(8).background(Color(red: 0.957, green: 0.941, blue: 0.902), ignoresSafeAreaEdges: [])
                .shadow(color: .black.opacity(0.5), radius: 8, y: 5)
                .overlay(alignment: .bottomLeading) {
                    Text(comparing ? "AS IT CAME" : "HOLD TO COMPARE").modifier(Taped(tape: comparing ? .red : .black, size: 10, lean: -1)).padding(14)
                        .accessibilityHidden(true)
                }
                // Held, the camera as it came; let go, as the rulers have it.
                .onLongPressGesture(minimumDuration: 0.15, perform: {}, onPressingChanged: showComparison)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Test print from the \(camera.name)")
                .accessibilityValue(shown == nil ? "Loading" : comparing ? "Factory settings" : "Shown")
                .accessibilityAction(named: comparing ? "Show my adjustments" : "Compare with factory settings") {
                    showComparison(!comparing)
                }
                .accessibilityIdentifier("tuner-picture")
        }
    }

    private func showComparison(_ enabled: Bool) {
        comparing = enabled
        model.tune(camera.id, edits: enabled ? Edits() : draft, comparisonChanged: true)
    }

    private var rulers: some View {
        LightRulers(edits: $draft, lookID: camera.id, changed: {
            if comparing { showComparison(false) }
            else { model.tune(camera.id, edits: draft) }
        })
        .padding(12)
        .background(Color(red: 0.07, green: 0.27, blue: 0.22), in: RoundedRectangle(cornerRadius: 10))
    }
}
