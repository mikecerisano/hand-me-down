import SwiftUI
import UIKit

/// The camera bag and the shelf. What is in the bag is carried: a swipe on the camera goes between those
/// alone, in the order they lie here. What is on the shelf stays at home, found and kept but out of the way.
/// Tap a camera to lift it out, hold one and drag it to put it somewhere else.
struct CameraBagView: View {
    let model: ScrapbookModel
    let cameras: CameraModel?
    var close: () -> Void
    /// The camera lifted out, large, and the last one that was.
    @State private var closeUp: CameraSpec?
    @State private var lastUp: String?
    @State private var note: String?
    /// The camera picked up to be moved, how far it has been carried, and where the finger is on the screen.
    @State private var lifted: String?
    @State private var carriedBy = CGSize.zero
    @State private var finger = CGPoint.zero
    /// The gap between two cameras it would be put down in.
    @State private var gap: Gap?
    @State private var places = Places()
    /// Where the shelf begins on the screen: a camera let go below it is on the shelf, above it in the bag.
    @State private var shelfTop = CGFloat.infinity
    @State private var putDown = Date.distantPast
    /// A handmade camera is on its way out of the bag.
    @State private var removing = false
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.backToCamera) private var backToCamera
    @Environment(\.scenePhase) private var scenePhase
    @Environment(HingeRouting.self) private var trial
    private var finds: Finds { .shared }

    /// Dark enough to read as small print on the bare wood, at full strength.
    static let ink = Color(red: 0.13, green: 0.07, blue: 0.03)
    /// The strip along the edge of the screen that stands for the other place while a camera is carried.
    static let edge: CGFloat = 76
    /// How far a camera has to be carried towards the other place before letting go there counts.
    static let travel: CGFloat = 24

    struct Gap: Equatable {
        let side: CameraOrder.Side
        let other: String
    }

    /// Where each camera lies on the screen. Kept out of the view's own state: it changes with every scroll.
    @MainActor private final class Places {
        var bag: [String: CGRect] = [:]
        var shelf: [String: CGRect] = [:]
    }

    private var bodyWidth: CGFloat { widthClass == .compact ? 150 : 190 }

    /// Things moving about in the bag. With Reduce Motion they are simply where they belong.
    private func spring(_ duration: Double, bounce: Double) -> Animation? {
        reduceMotion ? nil : .spring(duration: duration, bounce: bounce)
    }

    var body: some View {
        GeometryReader { geometry in
            let screen = geometry.frame(in: .global)
            let room = HoleRoom(geometry, margin: 22)
            ZStack {
                Desk().ignoresSafeArea()
                ScrollViewReader { reader in
                    // Hidden here and not around the scroll view, where what had scrolled into view could not be found.
                    ScrollView { page(room).accessibilityHidden(closeUp != nil) }
                        // After swiping along to another camera, that is the one to come back to.
                        .onChange(of: closeUp?.id) { _, now in
                            if now == nil, let lastUp { reader.scrollTo(lastUp) }
                        }
                }
            }
            // While a camera is carried, the edge of the screen stands for the other place, so it can be
            // reached even when a long row of cameras has pushed it out of sight.
            .overlay(alignment: liftedIsCarried ? .bottom : .top) { edgeStrip(screen) }
            .onChange(of: geometry.size) { _, _ in lifted = nil; carriedBy = .zero; gap = nil }
            .environment(\.bagScreen, screen)
            .environment(\.bagCovered, covered)
        }
        .overlay { closeUpView }
        .overlay(alignment: .bottom) { noteView }
        .animation(.easeInOut(duration: 0.2), value: note)
        .onDisappear { model.forgetTuning() }
        #if DEBUG
        // `-tuneFirst <camera id>` lifts that camera out for a simulator screenshot.
        .onAppear {
            if let id = UserDefaults.standard.string(forKey: "tuneFirst") { closeUp = CameraCatalog.camera(id: id) }
        }
        #endif
        .statusBarHidden()
    }

    /// Whether the cameras lie out of sight, where none can have its picture taken.
    private var covered: Bool { trial.workshop.session != nil || trial.workshop.dismissing || scenePhase == .background }

    private func page(_ room: HoleRoom) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            CameraBagHeader(leading: room.leading, trailing: room.trailing, close: close)
            Text("Tap a camera to lift it out. Hold and drag to put them in order. A swipe goes through the ones in the bag.")
                .font(.custom("AvenirNext-Medium", size: 14)).foregroundStyle(Self.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, room.leading).padding(.trailing, room.trailing)
            section("In the bag", finds.owned.filter { !finds.shelved.contains($0.id) }, carried: true)
            section("On the shelf", finds.owned.filter { finds.shelved.contains($0.id) }, carried: false)
            footnotes
        }
        .padding(.horizontal, 22).padding(.bottom, 20)
        .padding(.top, room.side == .middle ? max(20, room.below) : 20)
    }

    @ViewBuilder private var footnotes: some View {
        let available = finds.cameras
        let unfound = CameraCatalog.included.filter { !available.contains($0) }.count
        VStack(alignment: .leading, spacing: 10) {
            if unfound > 0 {
                Text(unfound == 1 ? "One more camera will turn up in the drawer as you take pictures." : "\(unfound) more cameras will turn up in the drawer as you take pictures.")
            }
            HandmadeRAWSwitch(hasHandmade: !finds.handmade.isEmpty)
            if available.contains(where: { $0.cameraPack != nil }) {
                Text("All \(CameraCatalog.included.count) default cameras stay free. Extra packs are free to try in this beta and will be sold separately on the App Store.")
                    .accessibilityIdentifier("bag-pack-note")
            }
        }
        .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(Self.ink)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func edgeStrip(_ screen: CGRect) -> some View {
        if let lifted {
            let over = goes(carried: liftedIsCarried, at: finger, screen: screen)
            Text(liftedIsCarried ? "DROP HERE FOR THE SHELF" : "DROP HERE FOR THE BAG")
                .modifier(Taped(tape: liftedIsCarried ? .black : .red, size: 13, lean: liftedIsCarried ? 0.6 : -0.6))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .scaleEffect(over ? 1.12 : 1)
                .frame(maxWidth: .infinity).frame(height: Self.edge)
                .background(Color.black.opacity(over ? 0.45 : 0.25))
                .animation(spring(0.25, bounce: 0.3), value: over)
                .transition(.opacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .id(lifted)
        }
    }

    @ViewBuilder private var closeUpView: some View {
        if let closeUp {
            LiftedCamera(camera: closeUp, model: model, cameras: cameras,
                         use: { use($0) },
                         move: { move($0, carried: finds.isCarried($0.id)) },
                         openWorkshop: { trial.workshop.open(camera: HandmadeCamera($0)) },
                         remove: { remove($0) },
                         close: { putBack($0) })
                .transition(.opacity)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
        }
    }

    @ViewBuilder private var noteView: some View {
        if let note {
            Text(note).font(.custom("AvenirNext-DemiBold", size: 14)).foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.18)) }
                .padding(.horizontal, 22).padding(.bottom, 24)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }

    /// Default or extra pack, while there are both to tell apart. Otherwise a built-in camera has only its
    /// name and year. A handmade one always says so.
    static func badge(for camera: CameraSpec, among cameras: [CameraSpec]) -> String? {
        if camera.workshopRevision != nil { return "Handmade" }
        guard cameras.contains(where: { $0.cameraPack != nil }) else { return nil }
        return camera.cameraPack == nil ? "Default" : "Extra pack"
    }

    private var liftedIsCarried: Bool { lifted.map { finds.isCarried($0) } ?? true }

    private func goes(carried: Bool, at point: CGPoint, screen: CGRect) -> Bool {
        Self.changesPlaces(carried: carried, from: finger.y - carriedBy.height, to: point.y, shelfTop: shelfTop, screen: screen)
    }

    /// Whether a camera let go here changes places: past where the shelf begins, or on the strip at the edge.
    /// One that was only held there, or carried the other way, stays where it was.
    static func changesPlaces(carried: Bool, from start: CGFloat, to end: CGFloat, shelfTop: CGFloat, screen: CGRect) -> Bool {
        carried ? end - start >= travel && end >= min(shelfTop, screen.maxY - edge)
                : start - end >= travel && (end < shelfTop || end <= screen.minY + edge)
    }

    /// The gap a camera would be put down in: beside the nearest one on the line under the finger. Nil where
    /// there is no line, over the place it came from, and in the gaps either side of that, which change nothing.
    static func landing(for id: String, at point: CGPoint, in row: [String], places: [String: CGRect]) -> Gap? {
        if row.contains(id), let own = places[id], own.contains(point) { return nil }
        let line = row.filter { other in
            guard other != id, let place = places[other] else { return false }
            return point.y >= place.minY - 10 && point.y <= place.maxY + 10
        }
        guard let nearest = line.min(by: { abs(places[$0]!.midX - point.x) < abs(places[$1]!.midX - point.x) }) else { return nil }
        let side: CameraOrder.Side = point.x < places[nearest]!.midX ? .before : .after
        if row.contains(id), CameraOrder.moving(id, side, nearest, natural: row, saved: []) == row { return nil }
        return Gap(side: side, other: nearest)
    }

    private func landing(for camera: CameraSpec, carried: Bool, at point: CGPoint, screen: CGRect) -> Gap? {
        let toBag = goes(carried: carried, at: point, screen: screen) ? !carried : carried
        let row = finds.owned.map(\.id).filter { finds.shelved.contains($0) != toBag }
        return Self.landing(for: camera.id, at: point, in: row, places: toBag ? places.bag : places.shelf)
    }

    @ViewBuilder private func section(_ title: String, _ row: [CameraSpec], carried: Bool) -> some View {
        Text(title.uppercased()).modifier(Taped(tape: carried ? .red : .black, size: 13, lean: carried ? -0.6 : 0.6))
            .accessibilityAddTraits(.isHeader)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { if !carried { shelfTop = $0 } }
        if row.isEmpty {
            Text(carried ? "Nothing in the bag." : "Nothing on the shelf. Drag a camera down here and your swipes will skip it.")
                .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(Self.ink)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: bodyWidth, maximum: bodyWidth + 30), spacing: 18, alignment: .top)], alignment: .leading, spacing: 20) {
                ForEach(row) { camera in
                    cell(camera, at: row.firstIndex(of: camera) ?? 0, carried: carried)
                        // What the bag scrolls back to when the camera lifted out is put down.
                        .id(camera.id)
                }
            }
            // The camera in the air passes over everything, the other place included.
            .zIndex(row.contains { $0.id == lifted } ? 1 : 0)
        }
    }

    private func cell(_ camera: CameraSpec, at index: Int, carried: Bool) -> some View {
        let inHand = camera.id == cameras?.camera.id
        let up = lifted == camera.id
        return BagCamera(camera: camera, cameras: cameras, width: bodyWidth, place: index + (carried ? 0 : 1000),
                         badge: Self.badge(for: camera, among: finds.cameras), carried: carried,
                         inHand: inHand, tuned: camera.workshopRevision == nil && CameraDefaults.shared.edits(for: camera.id) != nil,
                         lifted: up, carriedBy: up ? carriedBy : .zero,
                         tap: { lift(camera) },
                         carry: { by, at, screen in carry(camera, carried: carried, by: by, at: at, screen: screen) },
                         letGo: { at, screen in letGo(camera, carried: carried, at: at, screen: screen) },
                         move: { move(camera, carried: carried) },
                         shift: { shift(camera, by: $0) })
        // Lies in the space the words leave for it. Apart from the camera, so it is a button of its own.
        .overlay(alignment: .bottomTrailing) {
            if cameras != nil {
                UseCameraLabel(id: camera.id, name: camera.name, inHand: inHand) { use(camera) }
                    .offset(y: BagWords.lap)
                    .opacity(up ? 0 : 1)
            }
        }
        .overlay(alignment: gap?.side == .after ? .trailing : .leading) {
            if let gap, gap.other == camera.id { GapMark(side: gap.side) }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place in
            if carried { places.bag[camera.id] = place } else { places.shelf[camera.id] = place }
        }
        .onDisappear {
            if carried { places.bag[camera.id] = nil } else { places.shelf[camera.id] = nil }
        }
        .zIndex(lifted == camera.id ? 1 : 0)
    }

    // MARK: Handling the cameras

    private func lift(_ camera: CameraSpec) {
        // Putting a camera down is not a tap on it.
        guard lifted == nil, Date.now.timeIntervalSince(putDown) > 0.4 else { return }
        Feedback.swap()
        withAnimation(.easeOut(duration: 0.18)) { closeUp = camera }
    }

    private func putBack(_ camera: CameraSpec) {
        lastUp = camera.id
        withAnimation(.easeOut(duration: 0.2)) { closeUp = nil }
    }

    private func carry(_ camera: CameraSpec, carried: Bool, by: CGSize, at point: CGPoint, screen: CGRect) {
        if lifted != camera.id {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation(spring(0.25, bounce: 0.3)) { lifted = camera.id }
        }
        carriedBy = by
        finger = point
        let under = abs(by.width) + abs(by.height) < Self.travel ? nil : landing(for: camera, carried: carried, at: point, screen: screen)
        if under != gap {
            if under != nil { UISelectionFeedbackGenerator().selectionChanged() }
            gap = under
        }
    }

    private func letGo(_ camera: CameraSpec, carried: Bool, at point: CGPoint?, screen: CGRect) {
        // Judged by where the finger was before the camera springs home.
        let moves = point.map { goes(carried: carried, at: $0, screen: screen) } ?? false
        let into = point == nil ? nil : gap
        putDown = .now
        withAnimation(spring(0.4, bounce: 0.25)) {
            lifted = nil
            carriedBy = .zero
            gap = nil
        }
        if moves, !move(camera, carried: carried) { return }
        guard let into else { return }
        var placed = false
        withAnimation(spring(0.4, bounce: 0.25)) { placed = finds.place(camera.id, into.side, into.other) }
        if placed, !moves { UISelectionFeedbackGenerator().selectionChanged() }
    }

    private func shift(_ camera: CameraSpec, by places: Int) {
        guard finds.shift(camera.id, by: places) else { return }
        let row = finds.row(with: camera.id)
        UIAccessibility.post(notification: .announcement, argument: "Number \((row.firstIndex(of: camera) ?? 0) + 1) of \(row.count)")
    }

    /// Picks a camera up. An open Duo stays where it is: closing it is what makes it the camera.
    private func use(_ camera: CameraSpec) {
        guard let cameras else { return }
        cameras.select(camera.id)
        guard cameras.camera.id == camera.id else { return }
        if let backToCamera {
            close()
            backToCamera()
        } else {
            Feedback.button()
            if closeUp != nil { putBack(camera) }
            say("\(camera.name) is in your hand. Close the phone to shoot.")
        }
    }

    /// Between the bag and the shelf. Returns whether it went.
    @discardableResult private func move(_ camera: CameraSpec, carried: Bool) -> Bool {
        var gone = true
        withAnimation(spring(0.4, bounce: 0.25)) {
            if carried { gone = finds.shelve(camera.id) } else { finds.carry(camera.id) }
        }
        guard gone else {
            say("One camera always stays in the bag.")
            return false
        }
        UISelectionFeedbackGenerator().selectionChanged()
        // The camera in hand put away: the next one in the bag is picked up in its place.
        if carried, let cameras, cameras.camera.id == camera.id {
            cameras.step(1)
            say("\(cameras.camera.name) is in your hand now.")
        }
        return true
    }

    private func remove(_ camera: CameraSpec) {
        guard !removing, let design = HandmadeCamera(camera) else { return }
        removing = true
        Task {
            defer { removing = false }
            do {
                try await WorkshopShelf.shared.removeCamera(design)
                // Taken off the bag's list here and now, and not only when word of the change gets round.
                if let left = try? await WorkshopShelf.shared.carriedDesigns() {
                    if let cameras { cameras.installHandmade(left) } else { finds.installHandmade(left) }
                }
                // The close-up puts itself away once its camera has gone. By now it may be showing another.
                trial.workshop.bagChanged()
            } catch { say("Couldn’t remove this camera.") }
        }
    }

    private func say(_ words: String) {
        note = words
        UIAccessibility.post(notification: .announcement, argument: words)
        Task {
            try? await Task.sleep(for: .seconds(3))
            if note == words { note = nil }
        }
    }
}

extension EnvironmentValues {
    /// The bag's own screen, so a camera let go knows where the edges are.
    @Entry var bagScreen = CGRect.zero
}

/// A strip of red tape in the gap a carried camera would be put down in.
private struct GapMark: View {
    let side: CameraOrder.Side

    var body: some View {
        RoundedRectangle(cornerRadius: 2).fill(LabelTape.Tape.red.color)
            .frame(width: 6)
            .padding(.vertical, 6)
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1.5)
            // Half the space between two cameras.
            .offset(x: side == .before ? -12 : 12)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One camera lying in the bag or on the shelf: the thing itself, with its name under it.
private struct BagCamera: View {
    let camera: CameraSpec
    let cameras: CameraModel?
    let width: CGFloat
    let place: Int
    let badge: String?
    let carried: Bool
    let inHand: Bool
    let tuned: Bool
    let lifted: Bool
    let carriedBy: CGSize
    var tap: () -> Void
    var carry: (CGSize, CGPoint, CGRect) -> Void
    var letGo: (CGPoint?, CGRect) -> Void
    var move: () -> Void
    var shift: (Int) -> Void
    @Environment(\.bagScreen) private var screen

    private var handmade: Bool { camera.workshopRevision != nil }

    private var spoken: String {
        var words = [camera.name]
        if !handmade { words.append(camera.era) }
        if let badge { words.append(badge) }
        if inHand { words.append("in hand") }
        if tuned { words.append("set up your way") }
        return words.joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: 7) {
            BagPicture(camera: camera, cameras: cameras, width: width, place: place)
                // A camera left at home is a little out of the light.
                .opacity(carried || lifted ? 1 : 0.8)
                .saturation(carried || lifted ? 1 : 0.6)
            BagWords(camera: camera, badge: badge, inHand: inHand, tuned: tuned, usable: cameras != nil)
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
        .gesture(HoldAndCarry(changed: { carry($0, $1, screen) }, ended: { letGo($0, screen) }))
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("bag-\(camera.id)")
        .accessibilityLabel(spoken)
        .accessibilityValue(carried ? "In the bag" : "On the shelf")
        .accessibilityHint("Lifts out this camera")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap() }
        .accessibilityAction(named: carried ? "Leave on the shelf" : "Put in the bag") { move() }
        .accessibilityAction(named: "Move earlier") { shift(-1) }
        .accessibilityAction(named: "Move later") { shift(1) }
    }
}

/// What is written under a camera: its name and year, then which pack it came in, with room kept beside that
/// for the USE label. Where the type is too large for one line, the room is underneath.
struct BagWords: View {
    let camera: CameraSpec
    let badge: String?
    let inHand: Bool
    let tuned: Bool
    let usable: Bool
    /// How far the area round USE that answers a finger reaches past the words, above and below.
    static let lap: CGFloat = 8

    private var handmade: Bool { camera.workshopRevision != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(camera.name).font(.custom("AvenirNextCondensed-Bold", size: 15)).lineLimit(2).minimumScaleFactor(0.6)
                if tuned { Image(systemName: "slider.horizontal.3").font(.system(size: 11, weight: .bold)) }
                Spacer(minLength: 0)
                if badge != nil { year }
            }
            .padding(.horizontal, 4)
            if usable {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) { mark; Spacer(minLength: 0); useRoom }
                        .padding(.vertical, -Self.lap)
                    VStack(alignment: .leading, spacing: 0) {
                        mark
                        useRoom.frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.bottom, -Self.lap)
                }
            } else {
                mark
            }
        }
        .foregroundStyle(CameraBagView.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var mark: some View {
        if let badge {
            Text(badge.uppercased())
                .modifier(Taped(tape: handmade ? .red : camera.cameraPack == nil ? .black : .blue, size: 10, lean: -0.8))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
        } else {
            year.padding(.leading, 4)
        }
    }

    @ViewBuilder private var year: some View {
        if !handmade { Text(camera.era).font(.custom("AvenirNextCondensed-DemiBold", size: 13)).fixedSize() }
    }

    /// The label itself is laid over this, so the two are always the same size.
    private var useRoom: some View {
        UseCameraLabel(id: camera.id, name: camera.name, inHand: inHand) {}.hidden()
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

/// How far things at the top of the open Duo's screen keep from its camera hole, whichever corner turning
/// the phone has put it in.
struct HoleRoom: Equatable {
    enum Side { case none, leading, middle, trailing }
    private(set) var side = Side.none
    /// Added to the margin on that side.
    private(set) var leading: CGFloat = 0
    private(set) var trailing: CGFloat = 0
    /// Where it is clear underneath.
    private(set) var below: CGFloat = 0

    init(around hole: CGRect?, in size: CGSize, margin: CGFloat) {
        // One further down slides past as the page scrolls.
        guard let hole, !hole.isEmpty, hole.minY < 110, hole.intersects(CGRect(origin: .zero, size: size)) else { return }
        below = hole.maxY + 10
        if hole.midX < size.width / 3 {
            side = .leading
            leading = max(0, hole.maxX + 10 - margin)
        } else if hole.midX > size.width * 2 / 3 {
            side = .trailing
            trailing = max(0, size.width - hole.minX + 10 - margin)
        } else {
            side = .middle
        }
    }

    @MainActor init(_ geometry: GeometryProxy, margin: CGFloat) {
        var hole: CGRect?
        if Device.hasHinge {
            hole = geometry.cameraHole
            // Where it is on an open Duo held sideways, for a system that will not say.
            if hole == nil, geometry.size.width > geometry.size.height { hole = CGRect(x: 41, y: 30, width: 55, height: 52) }
        }
        self.init(around: hole, in: geometry.size, margin: margin)
    }
}
