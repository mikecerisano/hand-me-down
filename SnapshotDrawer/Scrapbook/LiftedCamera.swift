import SceneKit
import SwiftUI

/// One visit to a camera. The rulers stay where they are left, so what is kept is how the camera was set up
/// when it was opened, for putting it back.
struct TuningVisit {
    let before: Edits
    var edits: Edits

    init(_ saved: Edits? = nil) {
        before = saved?.light ?? Edits()
        edits = before
    }

    var changed: Bool { edits.light != before }
    mutating func putBack() { edits = before }

    /// Leaves the camera set up as the rulers are now.
    @MainActor func keep(for id: String, in settings: CameraDefaults) {
        guard edits.light != settings.edits(for: id) ?? Edits() else { return }
        settings.set(edits, for: id)
    }
}

/// Makes the test prints the drawer's own bench cannot: those of a handmade camera, which needs its recipe
/// with it, and those from before the first picture has been taken, on a sample scene. Only ever the newest.
@MainActor @Observable final class SampleBench {
    private(set) var shown: (camera: String, image: CGImage)?
    private(set) var failed: String?
    @ObservationIgnored private var wanted: Job?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let samples = Thumbnailer()

    private struct Job {
        let camera: CameraSpec
        let edits: Edits
        let picture: PhotoRecord?
        let model: ScrapbookModel
    }

    /// One of the Workshop's own scenes, already in the app.
    static var scene: URL? { Bundle.main.url(forResource: "workshop-pier.png", withExtension: "bin") }

    /// The picture as if this camera had taken it, or the sample scene if there is none.
    static func record(for camera: CameraSpec, from picture: PhotoRecord?) -> PhotoRecord {
        var record = PhotoRecord(id: picture?.id ?? UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)),
                                 capturedAt: picture?.capturedAt ?? .distantPast, cameraID: camera.id, lookID: camera.id,
                                 flashFired: picture?.flashFired ?? false, dateStampOn: false,
                                 originalFilename: picture?.originalFilename ?? "sample.png")
        record.workshopData = camera.workshopRevision?.data
        record.finderLight = picture?.finderLight
        record.film = picture == nil ? SceneLight.engine : picture?.film
        return record
    }

    func image(for camera: String) -> CGImage? { shown?.camera == camera ? shown?.image : nil }

    func draw(_ camera: CameraSpec, edits: Edits, from picture: PhotoRecord?, by model: ScrapbookModel) {
        wanted = Job(camera: camera, edits: edits, picture: picture, model: model)
        failed = nil
        guard work == nil else { return }
        work = Task {
            while let next = wanted {
                wanted = nil
                let image = await render(next)
                guard !Task.isCancelled else { return }
                if let newer = wanted, newer.camera.id != next.camera.id { continue }
                if let image { shown = (next.camera.id, image) } else if wanted == nil { failed = next.camera.id }
            }
            work = nil
        }
    }

    func stop() {
        work?.cancel()
        work = nil
        wanted = nil
        shown = nil
        failed = nil
    }

    private func render(_ job: Job) async -> CGImage? {
        var record = Self.record(for: job.camera, from: job.picture)
        if job.picture != nil { return await job.model.testPrint(from: record, camera: job.camera.id, edits: job.edits) }
        guard let scene = Self.scene else { return nil }
        record.edits = job.edits.light.isUntouched ? nil : job.edits.light
        return await samples.render(record: record, originalAt: scene, longEdge: 1000, from: 1000, keepDeveloped: true)
    }
}

/// A camera lifted out of the bag: the thing itself, large, beside the newest picture as it takes it and the
/// rulers that set how it takes every picture from now on. A swipe lifts out the next one along.
struct LiftedCamera: View {
    let model: ScrapbookModel
    let cameras: CameraModel?
    var use: (CameraSpec) -> Void
    /// Between the bag and the shelf.
    var move: (CameraSpec) -> Void
    var openWorkshop: (CameraSpec) -> Void
    var remove: (CameraSpec) -> Void
    /// Told which camera was up last.
    var close: (CameraSpec) -> Void
    @State private var camera: CameraSpec
    @State private var visit = TuningVisit()
    @State private var bench = SampleBench()
    @State private var hands = Hands()
    /// The cameras a swipe goes through: the row this one lay in when it was lifted out. One moved to the
    /// other place stays in it, so several can be put away one after another.
    @State private var row: [String] = []
    /// Whether that row was the bag's.
    @State private var fromBag = true
    /// True while the picture is held down, to see the camera as it came.
    @State private var comparing = false
    /// Which way the last swipe went.
    @State private var forwards = true
    /// False for the moment it takes the camera to come up out of the bag.
    @State private var up = false
    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.3, bounce: 0.25))) private var pull = Pull()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.backToCamera) private var backToCamera
    private var finds: Finds { .shared }

    private struct Pull: Equatable {
        /// Whether the push under way set off sideways. Nil between pushes.
        var sideways: Bool?
        var x: CGFloat = 0
    }

    /// When a ruler was last moved, so nothing slow begins under the finger.
    @MainActor fileprivate final class Hands {
        private var moved: ContinuousClock.Instant?
        var busy: Bool { moved.map { ContinuousClock.now - $0 < .milliseconds(700) } ?? false }
        func move() { moved = .now }
    }

    init(camera: CameraSpec, model: ScrapbookModel, cameras: CameraModel?, use: @escaping (CameraSpec) -> Void,
         move: @escaping (CameraSpec) -> Void, openWorkshop: @escaping (CameraSpec) -> Void,
         remove: @escaping (CameraSpec) -> Void, close: @escaping (CameraSpec) -> Void) {
        _camera = State(initialValue: camera)
        self.model = model
        self.cameras = cameras
        self.use = use
        self.move = move
        self.openWorkshop = openWorkshop
        self.remove = remove
        self.close = close
    }

    private var handmade: Bool { camera.workshopRevision != nil }
    private var inHand: Bool { cameras?.camera.id == camera.id }
    /// The drawer's own bench prints the newest picture as any built-in camera takes it.
    private var usesSampleBench: Bool { handmade || model.testPicture == nil }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                // Dark enough that the bag behind does not show through the words.
                Color(red: 0.07, green: 0.045, blue: 0.025).opacity(0.97).ignoresSafeArea()
                if size.width > size.height { wide(size, HoleRoom(geometry, margin: 22)) }
                else { tall(size, HoleRoom(geometry, margin: (size.width - Self.column(size)) / 2)) }
            }
            .frame(width: size.width, height: size.height)
        }
        .onAppear {
            row = finds.row(with: camera.id).map(\.id)
            fromBag = finds.isCarried(camera.id)
            settle()
            withAnimation(.spring(duration: 0.4, bounce: 0.25)) { up = true }
        }
        .onChange(of: model.sampleSource) { _, _ in
            comparing = false
            model.clearTuningDraft()
            draw()
        }
        // A handmade camera can be changed or taken away while the Workshop is up.
        .onChange(of: finds.handmade.map(\.id)) { _, _ in
            if handmade, finds.resolve(camera.id) == nil { close(camera) }
        }
        .onDisappear {
            model.clearTuningDraft()
            bench.stop()
        }
        .accessibilityAction(.escape) { back() }
        .statusBarHidden()
    }

    // MARK: Layout

    /// Side by side: the camera, and what it does to a picture.
    private func wide(_ size: CGSize, _ room: HoleRoom) -> some View {
        let left = size.width * 0.5
        return HStack(alignment: .top, spacing: 26) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    held(width: min(left - 40, max(180, (size.height - 230) * 678 / 466), 560))
                    words
                    actions
                }
                .frame(maxWidth: .infinity)
                .padding(.top, room.side == .leading || room.side == .middle ? max(18, room.below) : 18).padding(.bottom, 18)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: left)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    header
                        // BACK is clear of a hole in the far corner; the print under it is not.
                        .padding(.bottom, room.side == .trailing || room.side == .middle ? max(0, room.below - 70) : 0)
                    picture.frame(maxWidth: min(480, max(210, (size.height - 380) * 4 / 3)))
                    settings
                }
                .padding(.vertical, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, 22)
    }

    private static func column(_ size: CGSize) -> CGFloat { min(620, size.width - 36) }

    /// How wide the camera and its test print are on an upright screen: small enough that the first rulers
    /// show under them without scrolling. Everything else down to those rulers, at the usual size of type,
    /// comes to 353 points.
    static func upright(_ size: CGSize, sample: Bool) -> (body: CGFloat, print: CGFloat) {
        let column = column(size)
        let body = column * (size.height < 700 ? 0.5 : 0.7)
        let tallest = size.height - 353 - body * 466 / 678 - (sample ? 40 : 0)
        // The paper is 8 points wider than the picture all round.
        return (body, min(column, 460, max(220, (tallest - 16) * 4 / 3 + 16)))
    }

    private func tall(_ size: CGSize, _ room: HoleRoom) -> some View {
        let column = Self.column(size)
        let widths = Self.upright(size, sample: model.testPicture == nil)
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                header.padding(.leading, room.leading)
                held(width: widths.body)
                words
                actions
                picture.frame(maxWidth: widths.print)
                settings
            }
            .frame(width: column)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 14)
            .padding(.top, room.side == .middle ? max(14, room.below) : 14)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var header: some View {
        HStack {
            Button("‹ BACK") { back() }
                .buttonStyle(LabelTape(size: 12, lean: -0.8, minimumHitHeight: 44))
            Spacer()
        }
    }

    // MARK: The camera

    private var arrival: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .move(edge: forwards ? .trailing : .leading).combined(with: .opacity), removal: .opacity)
    }

    private func held(width: CGFloat) -> some View {
        HeldCamera(camera: camera, cameras: cameras, width: width, hands: hands)
            .id(camera.id)
            .transition(arrival)
            .rotationEffect(.degrees(reduceMotion ? 0 : pull.x / 60))
            .offset(x: pull.x)
            .scaleEffect(up || reduceMotion ? 1 : 0.5)
            .contentShape(Rectangle())
            .onTapGesture { useIt() }
            .gesture(DragGesture(minimumDistance: 12)
                .updating($pull) { drag, pull, _ in
                    // One that sets off up or down is somebody scrolling, and is left alone.
                    let sideways = pull.sideways ?? (abs(drag.translation.width) > abs(drag.translation.height))
                    pull.sideways = sideways
                    if sideways { pull.x = drag.translation.width }
                }
                .onEnded { drag in
                    guard abs(drag.translation.width) > 60, abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    turn(drag.translation.width < 0 ? 1 : -1)
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(camera.name), \(era)")
            .accessibilityAddTraits(cameras == nil ? .isImage : [.isImage, .isButton])
            .accessibilityHint(cameras == nil ? "" : backToCamera == nil ? "Puts this camera in your hand" : "Shoots with this camera")
            .accessibilityAction { useIt() }
            .accessibilityIdentifier("lifted-camera")
            .accessibilityAction(named: "Next camera") { turn(1) }
            .accessibilityAction(named: "Previous camera") { turn(-1) }
    }

    private var era: String { handmade ? "Handmade" : camera.era }

    private var trait: String {
        let rest = camera.trait.dropFirst()
        return "\(camera.trait.prefix(1).uppercased())\(rest)."
    }

    /// Where a camera lies. One just moved to the other place has no number: a swipe still goes on through the
    /// row it came from, and a number would be its place in the other.
    static func place(at: Int, of count: Int, carried: Bool, fromBag: Bool) -> String {
        guard carried == fromBag else { return carried ? "Now in the bag" : "Now on the shelf" }
        return "\(at) of \(count) \(carried ? "in the bag" : "on the shelf")"
    }

    private var words: some View {
        let lying = finds.row(with: camera.id)
        let place = Self.place(at: (lying.firstIndex(of: camera) ?? 0) + 1, of: lying.count,
                               carried: finds.isCarried(camera.id), fromBag: fromBag)
        return HStack(alignment: .center, spacing: 6) {
            if canTurn { chevron("chevron.left", "Previous camera", -1) }
            VStack(spacing: 3) {
                Text(camera.name).font(.custom("AvenirNextCondensed-Bold", size: 26)).foregroundStyle(.white)
                    // Any larger, and a long name breaks in the middle between the arrows.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .accessibilityAddTraits(.isHeader)
                Text("\(era)  ·  \(place)")
                    .font(.custom("AvenirNext-DemiBold", size: 13)).foregroundStyle(.white.opacity(0.75))
                Text(trait)
                    .font(.custom("AvenirNext-Medium", size: 14)).foregroundStyle(.white.opacity(0.85))
                if camera.cameraPack != nil {
                    Text("Extra pack, free to try in this beta.")
                        .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(.white.opacity(0.75))
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            if canTurn { chevron("chevron.right", "Next camera", 1) }
        }
    }

    private var canTurn: Bool {
        Self.next(from: camera.id, by: 1, in: row, among: Set(finds.owned.map(\.id))) != nil
    }

    private func chevron(_ symbol: String, _ label: String, _ step: Int) -> some View {
        Button { turn(step) } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { useButton; shelfButton; firstButton }
            VStack(spacing: 6) {
                useButton
                HStack(spacing: 14) { shelfButton; firstButton }
            }
            VStack(spacing: 6) { useButton; shelfButton; firstButton }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var useButton: some View {
        if cameras != nil {
            let onDuo = backToCamera == nil
            let title = onDuo ? (inHand ? "IN HAND" : "USE THIS CAMERA") : (inHand ? "IN HAND: SHOOT" : "SHOOT WITH THIS")
            let spoken = inHand ? "In hand, \(camera.name)" : "Shoot with \(camera.name)"
            Button(title) { useIt() }
                .buttonStyle(LabelTape(tape: .green, size: 15, lean: -0.6, minimumHitHeight: 44))
                .accessibilityLabel(spoken)
                .accessibilityHint(onDuo ? "Close the phone to shoot." : inHand ? "Goes to the camera." : "")
                .accessibilityInputLabels(onDuo ? [title.capitalized, spoken] : [title.capitalized, "Shoot", spoken])
                .accessibilityIdentifier("lifted-use")
        }
    }

    /// As wide with either label, so it stays under the finger that has just pressed it.
    private var shelfButton: some View {
        let leave = "LEAVE ON THE SHELF", put = "PUT IN THE BAG"
        let title = finds.isCarried(camera.id) ? leave : put
        return Button { move(camera) } label: {
            ZStack {
                Text(leave).hidden()
                Text(put).hidden()
                Text(title)
            }
        }
        .buttonStyle(LabelTape(size: 12, lean: 0.6, minimumHitHeight: 44))
        .accessibilityLabel(title)
        .accessibilityIdentifier("lifted-move")
    }

    /// Whether PUT FIRST would change anything: not for the first in the bag, nor for one on the shelf.
    static func canPutFirst(_ id: String, inBag bag: [String]) -> Bool { bag.contains(id) && bag.first != id }

    /// Keeps its place while a camera is on the shelf, so the button beside it never moves.
    @ViewBuilder private var firstButton: some View {
        if finds.owned.count > 1 {
            let bag = finds.carried.map(\.id), works = Self.canPutFirst(camera.id, inBag: bag)
            Button("PUT FIRST") {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { _ = finds.shift(camera.id, by: -bag.count) }
                let browsing = Set(row)
                row = finds.owned.map(\.id).filter { browsing.contains($0) }
                UISelectionFeedbackGenerator().selectionChanged()
                UIAccessibility.post(notification: .announcement, argument: "\(camera.name) is first in the bag")
            }
            .buttonStyle(LabelTape(size: 12, lean: -0.5, minimumHitHeight: 44))
            .disabled(!works).opacity(works ? 1 : 0.4)
            .accessibilityHint("Makes it the first camera when you swipe.")
        }
    }

    // MARK: Its settings

    @ViewBuilder private var settings: some View {
        if handmade {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { workshopButton; shareButton; removeButton }
                VStack(spacing: 6) {
                    workshopButton
                    HStack(spacing: 14) { shareButton; removeButton }
                }
                VStack(spacing: 6) { workshopButton; shareButton; removeButton }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        } else {
            rulers
            buttons
            Text("The rulers stay where you leave them, for every picture from now on.")
                .font(.custom("AvenirNext-Medium", size: 12)).foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var workshopButton: some View {
        Button("OPEN IN WORKSHOP") { openWorkshop(camera) }
            .buttonStyle(LabelTape(tape: .blue, size: 13, lean: -0.6, minimumHitHeight: 44))
            .accessibilityLabel("Open \(camera.name) in Workshop")
            .accessibilityHint("Try or change this design.")
            .accessibilityIdentifier("shoot-" + String(camera.id.dropFirst("workshop.".count)))
    }

    private var shareButton: some View { ShareLifted(camera: camera).id(camera.id) }

    private var removeButton: some View {
        RemoveDesignButton(name: camera.name, draft: false, onDark: true) { remove(camera) }
    }

    private var rulers: some View {
        LightRulers(edits: $visit.edits, lookID: camera.id, changed: {
            hands.move()
            if comparing { showComparison(false) } else { draw() }
        }, commit: { keep() })
        // Two to a line, their names run into each other beyond this.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(12)
        .background(Color(red: 0.07, green: 0.27, blue: 0.22), in: RoundedRectangle(cornerRadius: 10))
    }

    private var buttons: some View {
        // Side by side where there is room; one above the other in a narrow column.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { resetButton; Spacer(); putBackButton }
            VStack(spacing: 10) { putBackButton; resetButton }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var resetButton: some View {
        Button("AS IT CAME") {
            visit.edits = Edits()
            keep()
            showComparison(false)
        }
        .buttonStyle(LabelTape(size: 13, lean: -0.6, minimumHitHeight: 44))
        .disabled(visit.edits.light.isUntouched).opacity(visit.edits.light.isUntouched ? 0.4 : 1)
        .accessibilityLabel("Put every ruler back to rest")
        .accessibilityInputLabels(["As It Came", "Put every ruler back to rest"])
    }

    /// Undoes this visit. A camera that was opened as it came has AS IT CAME for that already.
    @ViewBuilder private var putBackButton: some View {
        if !visit.before.isUntouched {
            Button("PUT IT BACK") {
                visit.putBack()
                keep()
                showComparison(false)
            }
            .buttonStyle(LabelTape(tape: .green, size: 13, lean: 0.6, minimumHitHeight: 44))
            .disabled(!visit.changed).opacity(visit.changed ? 1 : 0.4)
            .accessibilityLabel("Put every ruler back to where you found it")
            .accessibilityInputLabels(["Put It Back", "Put every ruler back to where you found it"])
        }
    }

    // MARK: Its test print

    /// The test picture: as this camera takes it with the rulers where they are, or as it came while held.
    @ViewBuilder private var picture: some View {
        let failed = usesSampleBench ? bench.failed == camera.id : model.unavailablePreview == camera.id
        if failed, model.testPicture == nil {
            VStack(spacing: 8) {
                Image(systemName: "photo").font(.system(size: 30)).foregroundStyle(.white.opacity(0.5))
                Text("Take a picture first: settings are tried out on your newest one.")
                    .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 150)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        } else if failed {
            VStack(spacing: 12) {
                Text("Couldn’t make a test print from the latest photo.")
                    .font(.custom("AvenirNext-Medium", size: 14)).multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.8))
                Button("TRY AGAIN") { showComparison(false) }
                    .buttonStyle(LabelTape(tape: .blue, size: 12, lean: -0.6, minimumHitHeight: 44))
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 150)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        } else {
            VStack(spacing: 6) {
                testPrint(usesSampleBench ? bench.image(for: camera.id) : model.tuningImage(for: camera.id))
                if model.testPicture == nil {
                    Text("Just a sample. Take a picture and your newest one goes here.")
                        .font(.custom("AvenirNext-Medium", size: 12)).foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func testPrint(_ shown: CGImage?) -> some View {
        Color(white: 0.15).aspectRatio(4 / 3, contentMode: .fit)
            .overlay {
                // One not yet drawn comes up out of the dark, never popping in while the camera is still arriving.
                if let shown { Image(decorative: shown, scale: 1).resizable().scaledToFit().transition(.opacity) } else { ProgressView().tint(.white) }
            }
            .animation(.easeOut(duration: 0.25), value: shown == nil)
            // The paper stops at its own edge: it must not run on into the margin beside the screen.
            .padding(8).background(Color(red: 0.957, green: 0.941, blue: 0.902), ignoresSafeAreaEdges: [])
            .shadow(color: .black.opacity(0.5), radius: 8, y: 5)
            .overlay(alignment: .bottomLeading) {
                // A handmade camera has no rulers here, so there is nothing to compare.
                if !handmade {
                    Text(comparing ? "AS IT CAME" : "HOLD TO COMPARE").modifier(Taped(tape: comparing ? .red : .black, size: 10, lean: -1))
                        .dynamicTypeSize(...DynamicTypeSize.xLarge).padding(14)
                        .accessibilityHidden(true)
                }
            }
            // Held, the camera as it came; let go, as the rulers have it.
            .onLongPressGesture(minimumDuration: 0.15, perform: {}, onPressingChanged: { if !handmade { showComparison($0) } })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.testPicture == nil ? "Sample picture from the \(camera.name)" : "Test print from the \(camera.name)")
            .accessibilityValue(shown == nil ? "Loading" : comparing ? "Factory settings" : "Shown")
            .accessibilityActions {
                if !handmade {
                    Button(comparing ? "Show my adjustments" : "Compare with factory settings") { showComparison(!comparing) }
                }
            }
            .accessibilityIdentifier("tuner-picture")
    }

    // MARK: Doing things

    /// Starts afresh with whichever camera is up now.
    private func settle() {
        visit = TuningVisit(CameraDefaults.shared.edits(for: camera.id))
        comparing = false
        model.clearTuningDraft()
        draw()
    }

    private func draw(comparisonChanged: Bool = false) {
        let edits = comparing ? Edits() : visit.edits
        if usesSampleBench { bench.draw(camera, edits: edits, from: model.testPicture, by: model) }
        else { model.tune(camera.id, edits: edits, comparisonChanged: comparisonChanged) }
    }

    private func showComparison(_ enabled: Bool) {
        comparing = enabled
        draw(comparisonChanged: true)
    }

    private func keep() {
        if !handmade { visit.keep(for: camera.id, in: .shared) }
    }

    private func back() {
        keep()
        close(camera)
    }

    private func useIt() {
        keep()
        use(camera)
    }

    /// The camera `step` places along, round and round, passing over any that have gone since.
    static func next(from id: String, by step: Int, in row: [String], among there: Set<String>) -> String? {
        let left = row.filter { $0 == id || there.contains($0) }
        guard left.count > 1, let at = left.firstIndex(of: id) else { return nil }
        return left[((at + step) % left.count + left.count) % left.count]
    }

    private func turn(_ step: Int) {
        let owned = finds.owned
        guard let id = Self.next(from: camera.id, by: step, in: row, among: Set(owned.map(\.id))),
              let next = owned.first(where: { $0.id == id }) else { return }
        keep()
        forwards = step > 0
        Feedback.swap()
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.35, bounce: 0.2)) { camera = next }
        settle()
        UIAccessibility.post(notification: .announcement, argument: next.name)
    }
}

/// Sends a handmade camera to somebody. Apart from the page, so its recipe is not read again as the camera is
/// pushed about.
private struct ShareLifted: View {
    let camera: CameraSpec

    var body: some View {
        // The print it would take carries its recipe, which is all that is shared.
        if let share = CameraShareButton(SampleBench.record(for: camera, from: nil), label: { Text("SHARE CAMERA") }) {
            share.buttonStyle(LabelTape(tape: .blue, size: 13, lean: 0.5, minimumHitHeight: 44))
        }
    }
}

/// The camera held up: its small picture at once, then the real body, whose metal answers to the hand.
private struct HeldCamera: View {
    let camera: CameraSpec
    let cameras: CameraModel?
    let width: CGFloat
    let hands: LiftedCamera.Hands
    @State private var sharp: UIImage?
    @State private var built = false
    @State private var uncovered = false
    @State private var stages = StageFinder()

    var body: some View {
        ZStack {
            if let revision = camera.workshopRevision {
                HandmadePicture(id: camera.id, tile: camera.workshopTile, revision: revision, width: width, closeUp: true)
            } else {
                if built, let cameras { FoundCamera(camera: camera, model: cameras, width: width) }
                if !uncovered { cover.transition(.opacity) }
            }
        }
        .frame(width: width, height: width * 466 / 678)
        .background { StageMark(finder: stages).accessibilityHidden(true) }
        .task {
            guard camera.workshopRevision == nil else { return }
            sharp = await BagPictures.shared.closeUp(of: camera.id)
            guard cameras != nil else { return }
            // Building a body holds everything up for a moment. Wait until this one has come to rest,
            // and never start on one that is only being swiped past.
            try? await Task.sleep(for: .milliseconds(450))
            // Nor under a finger on a ruler, nor before the last camera has quite gone.
            while !Task.isCancelled, hands.busy || !stages.found.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            guard !Task.isCancelled else { return }
            built = true
            // The picture stays until the body has really been drawn. If it never is, the picture will do.
            var steady = 0
            for _ in 0..<200 where steady < 2 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                steady = stages.drawn ? steady + 1 : 0
            }
            if steady == 2 { withAnimation(.easeOut(duration: 0.25)) { uncovered = true } }
        }
    }

    @ViewBuilder private var cover: some View {
        if let picture = sharp ?? BagPictures.shared.picture(of: camera.id) {
            Image(uiImage: picture).resizable().shadow(color: .black.opacity(0.5), radius: 10, y: 6)
        } else {
            CameraShape(camera: camera, width: width)
        }
    }
}

/// Finds the scene view of the body held up, to know when it has been drawn.
@MainActor private final class StageFinder {
    weak var mark: UIView?

    /// Those on this side of the page alone: the cameras in the bag behind have their own.
    var found: [SCNView] {
        var page = mark
        while let view = page, !(view is UIScrollView) { page = view.superview }
        guard let page else { return [] }
        var stages: [SCNView] = [], looking = [page]
        while let view = looking.popLast() {
            if let stage = view as? SCNView { stages.append(stage) } else { looking += view.subviews }
        }
        return stages
    }

    /// A body's view listens to SceneKit from when it is laid out until its first frame, and no longer.
    var drawn: Bool {
        let stages = found
        guard stages.count == 1, let stage = stages.first else { return false }
        return stage.window != nil && stage.scene != nil && stage.bounds.width > 10 && stage.delegate == nil
    }
}

private struct StageMark: UIViewRepresentable {
    let finder: StageFinder

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        finder.mark = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { finder.mark = view }
}
