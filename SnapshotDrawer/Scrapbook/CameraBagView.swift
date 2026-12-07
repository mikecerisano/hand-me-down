import SwiftUI
import UIKit

/// The camera bag and the shelf. What is in the bag is carried: a swipe on the camera goes between those
/// alone. What is on the shelf stays at home, found and kept but out of the way. Tap a camera to set it up.
struct CameraBagView: View {
    let model: ScrapbookModel
    let cameras: CameraModel?
    var close: () -> Void
    @State private var tuning: CameraSpec?
    @State private var refused: String?
    private var finds: Finds { .shared }

    private static let ink = Color(red: 0.25, green: 0.16, blue: 0.09)

    var body: some View {
        ZStack {
            Desk().ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .center) {
                        Text("CAMERA BAG").modifier(Taped(tape: .blue, size: 18, lean: -1)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("DONE") { close() }.buttonStyle(LabelTape(tape: .green, size: 14, lean: 0.8))
                    }
                    Text(Device.say(duo: "Close the phone and swipe: only what is in the bag comes round. Tap a camera to set it up your way.",
                                    phone: "On the camera, a swipe goes between what is in the bag. Tap a camera to set it up your way.",
                                    pad: "On the camera, a swipe goes between what is in the bag. Tap a camera to set it up your way."))
                        .font(.custom("AvenirNext-Medium", size: 14)).foregroundStyle(Self.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    section("In the bag", finds.cameras.filter { finds.isCarried($0.id) }, carried: true)
                    section("On the shelf", finds.cameras.filter { !finds.isCarried($0.id) }, carried: false)

                    let unfound = CameraCatalog.all.count - finds.cameras.count
                    if unfound > 0 {
                        Text(unfound == 1 ? "One more camera is still to turn up in the drawer." : "\(unfound) more cameras are still to turn up in the drawer.")
                            .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(Self.ink.opacity(0.75))
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 20)
            }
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
        // Redrawn when a camera's settings change, so each card shows what that camera now does.
        .task(id: "\(CameraDefaults.shared.settings) \(model.testPicture?.id.uuidString ?? "")") {
            await model.loadCameraSamples(finds.cameras)
        }
        #if DEBUG
        // `-tuneFirst <camera id>` opens that camera on the bench for a simulator screenshot.
        .onAppear {
            if let id = UserDefaults.standard.string(forKey: "tuneFirst") { tuning = CameraCatalog.camera(id: id) }
        }
        #endif
        .statusBarHidden()
    }

    @ViewBuilder private func section(_ title: String, _ row: [CameraSpec], carried: Bool) -> some View {
        Text(title.uppercased()).modifier(Taped(tape: carried ? .red : .black, size: 13, lean: carried ? -0.6 : 0.6))
            .accessibilityAddTraits(.isHeader)
        if row.isEmpty {
            Text(carried ? "Nothing in the bag." : "Nothing on the shelf. Everything you have found is in the bag.")
                .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(Self.ink.opacity(0.75))
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)], alignment: .leading, spacing: 18) {
                ForEach(row) { camera in card(camera, carried: carried) }
            }
        }
    }

    private func card(_ camera: CameraSpec, carried: Bool) -> some View {
        let tuned = CameraDefaults.shared.edits(for: camera.id) != nil
        return VStack(spacing: 8) {
            Button {
                withAnimation(.spring(duration: 0.35, bounce: 0.2)) { tuning = camera }
            } label: {
                VStack(spacing: 4) {
                    Color(white: 0.8).aspectRatio(4 / 3, contentMode: .fit)
                        .overlay {
                            if let sample = model.cameraSamples[camera.id] {
                                Image(decorative: sample, scale: 1).resizable().scaledToFill().transition(.opacity)
                            }
                        }
                        .clipped()
                        .overlay(alignment: .topTrailing) {
                            if camera.id == cameras?.camera.id {
                                Text("IN HAND").modifier(Taped(tape: .green, size: 9, lean: 2)).padding(5)
                            }
                        }
                    HStack(spacing: 4) {
                        Text(camera.name).font(.custom("AvenirNextCondensed-Bold", size: 15)).foregroundStyle(Color(white: 0.2))
                        if tuned { Image(systemName: "slider.horizontal.3").font(.system(size: 11, weight: .bold)).foregroundStyle(Color(white: 0.35)) }
                        Spacer(minLength: 0)
                        Text(camera.era).font(.custom("AvenirNextCondensed-DemiBold", size: 13)).foregroundStyle(Color(white: 0.45))
                    }
                }
                .padding([.horizontal, .top], 6).padding(.bottom, 4)
                .background(Color(red: 0.957, green: 0.941, blue: 0.902))
                .shadow(color: .black.opacity(0.35), radius: 4, y: 3)
                .opacity(carried ? 1 : 0.8)
                .saturation(carried ? 1 : 0.6)
            }
            .buttonStyle(.plain)
            // Each one lies a little crooked, the same way every time.
            .rotationEffect(.degrees(Double(camera.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 5 - 2) * 0.8))
            .accessibilityLabel("\(camera.name), \(camera.era)\(tuned ? ", set up your way" : "")")
            .accessibilityHint("Sets up this camera")

            Button(carried ? "SHELVE" : "PACK") {
                if carried { shelve(camera) } else { withAnimation(.spring(duration: 0.4, bounce: 0.25)) { finds.carry(camera.id) } }
                UISelectionFeedbackGenerator().selectionChanged()
            }
            .buttonStyle(LabelTape(tape: carried ? .black : .red, size: 11, lean: carried ? 0.8 : -0.8))
            .accessibilityLabel(carried ? "Leave the \(camera.name) on the shelf" : "Put the \(camera.name) in the bag")
        }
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
            model.tune(camera.id, edits: draft)
        }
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
            model.tune(camera.id, edits: draft)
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
        } else {
            let shown = model.tuning.flatMap { $0.camera == camera.id ? $0.image : nil }
            Color(white: 0.15).aspectRatio(4 / 3, contentMode: .fit)
                .overlay {
                    if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFit() } else { ProgressView().tint(.white) }
                }
                // The paper stops at its own edge: it must not run on into the margin beside the screen.
                .padding(8).background(Color(red: 0.957, green: 0.941, blue: 0.902), ignoresSafeAreaEdges: [])
                .shadow(color: .black.opacity(0.5), radius: 8, y: 5)
                .overlay(alignment: .bottomLeading) {
                    Text(comparing ? "AS IT CAME" : "HOLD TO COMPARE").modifier(Taped(tape: comparing ? .red : .black, size: 10, lean: -1)).padding(14)
                        .accessibilityHidden(true)
                }
                // Held, the camera as it came; let go, as the rulers have it.
                .onLongPressGesture(minimumDuration: 0.15, perform: {}, onPressingChanged: { pressing in
                    comparing = pressing
                    model.tune(camera.id, edits: pressing ? Edits() : draft)
                })
                .accessibilityLabel("The newest picture, as the \(camera.name) takes it with these settings")
        }
    }

    private var rulers: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 10) {
            GridRow {
                ruler("Brightness", \.brightness, ends: ("darker", "brighter"))
                ruler("Punch", \.contrast, ends: ("softer", "punchier"))
            }
            GridRow {
                ruler("Warmth", \.warmth, ends: ("cooler", "warmer"))
                ruler("Look", \.effect, ends: ("lighter", "heavier"))
            }
        }
        .padding(12)
        .background(Color(red: 0.07, green: 0.27, blue: 0.22), in: RoundedRectangle(cornerRadius: 10))
    }

    private func ruler(_ name: String, _ value: WritableKeyPath<Edits, Double>, ends: (String, String)) -> some View {
        RulerDial(name: name, value: Binding(get: { draft[keyPath: value] }, set: { draft[keyPath: value] = $0 }), ends: ends,
                  changed: { model.tune(camera.id, edits: draft) }, commit: { model.tune(camera.id, edits: draft) })
    }
}
