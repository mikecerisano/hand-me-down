import SwiftUI

/// Keep small corrections inside the frame. On a bigger turn let the paper
/// follow the fingers too, so a wide print doesn't zoom in as it turns upright.
struct PrintTwist {
    var initial = 0.0
    var delta = 0.0
    var angle: Double { initial + delta }
    var paper: Double {
        let weight = min(1, max(0, (abs(delta) - 12) / 33))
        return angle * weight
    }
    var inside: Double { angle - paper }

    func paperScale(in size: CGSize) -> Double {
        guard paper != 0, size.width > 0, size.height > 0 else { return 1 }
        return 1 / Edits.fillScale(degrees: paper, aspect: size.width / size.height)
    }

    mutating func update(degrees: Double) {
        guard degrees.isFinite else { return }
        let total = initial + degrees
        let nearest = (total / 90).rounded() * 90
        // Fine levelling needs a small dead zone. A deliberate quarter turn
        // is harder to land exactly, especially on a small phone.
        let tolerance = nearest == 0 ? 1.5 : (angle == nearest ? 14.0 : 10.0)
        delta = abs(total - nearest) < tolerance ? nearest - initial : degrees
    }

    func translated(_ drag: CGSize, aspect: Double) -> CGSize {
        let radians = angle * .pi / 180
        let scale = Edits.fillScale(degrees: inside, aspect: aspect)
        return CGSize(width: (drag.width * cos(radians) + drag.height * sin(radians)) / scale,
                      height: (drag.height * cos(radians) - drag.width * sin(radians)) / scale)
    }
}

/// What letting go of a pushed print does. At the bench it is clamped to the mat, and with the pen
/// out it is being written on, so then a push can neither deal the next print nor put this one away.
enum PrintRelease: Equatable {
    case deal(Int), putDown, liftPen, springBack

    static func decide(_ push: CGSize, atBench: Bool, writing: Bool) -> Self {
        let sideways = abs(push.width) > 90 && abs(push.width) > abs(push.height)
        let down = !sideways && push.height > 110
        if writing { return down ? .liftPen : .springBack }
        if atBench { return .springBack }
        return sideways ? .deal(push.width < 0 ? 1 : -1) : down ? .putDown : .springBack
    }

    /// A tap on the dark beside the print. The first finishes the words, the next puts the print back. At the
    /// bench it is only a near miss, for a corner or a label, and does nothing.
    static func besideTap(atBench: Bool, writing: Bool) -> Self {
        writing ? .liftPen : atBench ? .springBack : .putDown
    }

    /// How far a clamped print gives under the finger: a little at first, and never more than a few points.
    static func give(_ push: CGSize) -> CGSize {
        func soften(_ distance: CGFloat) -> CGFloat { 12 * distance / (abs(distance) + 60) }
        return CGSize(width: soften(push.width), height: soften(push.height))
    }
}

/// One print picked up off the desk. Swipe it sideways for the next one, flick it down to put it back,
/// write on its white space, and turn it over by the corner mark.
struct PrintViewer: View {
    let model: ScrapbookModel
    let filter: String?
    let starredOnly: Bool
    var close: () -> Void
    @State private var current: UUID
    @State private var drag = CGSize.zero
    @State private var lifted = false
    @State private var saveMessage: String?
    @State private var confirmingDelete = false
    @State private var deleteTarget: PhotoRecord?
    /// The print to show the moment the one being deleted has left the drawer.
    @State private var following: UUID?
    @State private var flipped = false
    /// Focus can leave after a swipe or a tap on the filmstrip has changed the current print.
    @State private var pendingCaptions: [UUID: UUID] = [:]
    @State private var writingOn: UUID?
    private var writing: Bool { writingOn == current }
    @Environment(\.scenePhase) private var scenePhase
    @State private var moviePaused = false
    @State private var videoCaption = false
    @State private var captionTarget: UUID?
    @State private var draftCaption = ""
    @FocusState private var penDown: Bool
    /// Copies saved to Photos while the viewer has been open, and the little hop a print makes as it is saved.
    @State private var saved = SavedCopies()
    private var saving: [UUID: ScrapbookModel.CopyKind] { model.saving }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hop = false
    /// Cropping with the fingers: where the picture has been pushed and pinched to, until the print is redrawn.
    @State private var pan = CGSize.zero
    @State private var pinch: CGFloat = 1
    @State private var printSize = CGSize.zero
    /// True while the "as shot" label is held down.
    @State private var comparing = false
    @State private var cropping = false
    /// The part of the whole picture the print showed when the fingers took hold of it. Held until the
    /// redrawn print arrives, because the record itself moves on to the new crop at once.
    @State private var panWindow: CGRect?
    @State private var twist = PrintTwist()
    @State private var pinching = false
    @State private var dragging = false
    /// Which side of the bench is up, where there is room for only one.
    @State private var tab = BenchTab.look
    /// Spoken steps of the rulers, waiting to be saved as one change.
    @State private var pause = NudgePause()
    /// The print held nearer the eye, and the fingers holding it there.
    @State private var closer = Closer()
    @State private var hold: CloserHold?
    /// Whether each gesture still has its fingers. These clear themselves when the phone takes a touch away,
    /// which ends a gesture without a word, so nothing is left half held.
    @GestureState private var pushHeld = false
    @GestureState private var pinchHeld = false
    @GestureState private var slideHeld = false
    /// The touch under way has looked closer, so letting go of it deals nothing.
    @State private var lookedClose = false
    /// Where the print lies in the viewer, before it is moved or enlarged.
    @State private var printFrame = CGRect.zero
    /// Which way the last print was dealt, so the next one that way is ready first.
    @State private var heading = 1
    /// Between prints, where motion is reduced: one fades out and the next fades in.
    @State private var faded = false
    @Environment(\.dynamicTypeSize) private var textSize
    private nonisolated static let space = "print viewer"

    /// True when this print has just come from the slot: it is already in view, centred, and glides over
    /// to make room for the bench, where otherwise a print rises from the desk.
    private let fromSlot: Bool
    @State private var arriving: Bool
    @State private var leaving = false
    /// The room there is without the keyboard, so the bench doesn't change sides when the pen comes out.
    @State private var fullSize: CGSize?

    /// The bench is out only when asked for. A print picked up is first simply looked at.
    @State private var editing: Bool

    init(start: PhotoRecord, model: ScrapbookModel, filter: String?, starredOnly: Bool, fromSlot: Bool = false, close: @escaping () -> Void) {
        self.model = model
        self.filter = filter
        self.starredOnly = starredOnly
        self.close = close
        self.fromSlot = fromSlot
        _editing = State(initialValue: fromSlot || DebugOverrides.editing)
        #if DEBUG
        _flipped = State(initialValue: UserDefaults.standard.bool(forKey: "backFirst"))
        #endif
        _current = State(initialValue: start.id)
        _arriving = State(initialValue: fromSlot)
    }

    private var pile: PrintPile { model.pile(camera: filter, starred: starredOnly) }
    private var records: [PhotoRecord] { pile.records }
    /// One that has just lost its star has left the pile, but is still in hand.
    private var record: PhotoRecord? {
        let pile = pile
        return pile.record(current) ?? model.records.first { $0.id == current } ?? following.flatMap { pile.record($0) }
    }

    /// Everything on the screen, before what happens to it.
    private var stage: some View {
        GeometryReader { geometry in
            let room = fullSize ?? geometry.size
            let plan = BenchPlan(room: room, largeText: textSize >= .xxLarge)
            ZStack {
                Color.clear
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { fullSize = $0 }
                    .ignoresSafeArea(.keyboard)
                    .allowsHitTesting(false).accessibilityHidden(true)
                Color.black.opacity(lifted ? 0.93 : 0).ignoresSafeArea()
                    .onTapGesture { tapBeside() }
                if let record {
                    // The print and its neighbours; the bench comes out beside or under them when EDIT is pressed.
                    let layout = plan.beside ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 10))
                    layout {
                        held(record, plan: plan, room: room, width: geometry.size.width)
                        if atBench(record) { bench(for: record, plan: plan, room: room) }
                    }
                    .padding(.horizontal, plan.oneRow ? 22 : 16)
                    .padding(.top, plan.beside ? 14 : 6).padding(.bottom, 12)
                }
                // Kept until the fingers lift, even when they have pinched the print back to its own size.
                if Closer.needsHands(closer, hold) { closeHands }
            }
            .coordinateSpace(name: Self.space)
            // Never taller than the screen: taller, the whole viewer slid down and left a strip of desk undimmed.
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        // Once this print is in, and nobody is working on it, the ones either side are drawn ready to be dealt.
        .task(id: model.large[current] != nil && !editing ? current : nil) {
            guard model.large[current] != nil, !editing else { return }
            await model.prepare(around: current, heading: heading, in: records)
        }
        // At its full size only while it is looked at that closely.
        .task(id: closer.wantsDetail ? record.map { PrintCache.key($0) } : nil) {
            if closer.wantsDetail, let record { await model.loadSharp(for: record) } else { model.dropSharp() }
        }
        .accessibilityAction(.escape) { stepBack() }
        .onChange(of: pushHeld) { _, held in if !held { pushTakenAway() } }
        .onChange(of: pinchHeld) { _, held in if !held { pinchTakenAway() } }
        .onChange(of: slideHeld) { _, held in
            if !held, hold?.sliding == true { letGoSlide() }
        }
    }

    /// What has to follow when the print in hand is changed or taken away. Apart from `body` for the compiler's sake.
    private var attended: some View {
        stage
        // The next print is on the screen already. The rest of the viewer catches up with it.
        .onChange(of: record?.id) { _, shown in
            guard let shown, shown == following else { return }
            following = nil
            current = shown
        }
        // Work done at the bench is always seen: a print lying face down is turned up for it.
        .onChange(of: model.trying?.edits) { _, edits in
            if edits != nil { turnUpForBench() }
        }
        .onChange(of: record.map { PrintInHand($0) }) { before, now in
            if PrintInHand.edited(from: before, to: now) { turnUpForBench() }
        }
    }

    var body: some View {
        attended
        .onAppear {
            Feedback.print()
            model.lastViewed = current
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: fromSlot ? 0.6 : 0.42, bounce: fromSlot ? 0.15 : 0.28)) {
                lifted = true
                arriving = false
            }
        }
        #if DEBUG
        // `-shareTest <path>` writes what SHARE would send for the first print to that file.
        .task {
            guard let path = UserDefaults.standard.string(forKey: "shareTest"), let record else { return }
            await model.loadLarge(for: record)
            guard let image = model.shareImage(for: record) else { return }
            try? PrintOnPaper(record: record, image: image).png().write(to: URL(fileURLWithPath: path))
            try? PrintOnPaper(record: record, image: image).small().write(to: URL(fileURLWithPath: path + ".heic"))
        }
        // `-finishTest <name>` puts the first print on that paper.
        .task {
            guard let name = UserDefaults.standard.string(forKey: "finishTest"), let record else { return }
            await model.change(record.id) { $0.finish = name }
        }
        // `-shapeTest "<look id>,<width over height>"` prints the first picture as that camera in that shape.
        .task {
            guard let parts = UserDefaults.standard.string(forKey: "shapeTest")?.split(separator: ","), parts.count == 2,
                  let aspect = Double(parts[1]), let record else { return }
            await model.change(record.id) { var e = Edits(); e.aspect = aspect; $0.edits = e; $0.lookID = String(parts[0]) }
        }
        // `-panTest "x,y"` crops the first print square and close, then pushes the picture that far in its
        // frame and leaves it there, so the moving picture can be looked at in a screenshot.
        .task {
            guard let text = UserDefaults.standard.string(forKey: "panTest"), let record else { return }
            let parts = text.split(separator: ",").compactMap { Double($0) }
            await model.loadPictureSize(for: record)
            await model.change(record.id) { var e = Edits(); e.aspect = 1; e.zoom = 1.6; $0.edits = e }
            try? await Task.sleep(for: .seconds(3))
            guard let cropped = model.records.first(where: { $0.id == record.id }), parts.count == 2 else { return }
            await model.loadWhole(for: cropped)
            takeHold(cropped)
            pan = CGSize(width: parts[0], height: parts[1])
        }
        #endif
        .onChange(of: current) { _, id in
            model.lastViewed = id
            model.stopTrying()
            wholePrint(animated: false)
            moviePaused = false
            saveMessage = nil
            flipped = false
            finishWriting()
            pan = .zero
            pinch = 1
            panWindow = nil
            twist = PrintTwist()
            comparing = false
            // A crop begun on one print must never land on the next.
            cropping = false
            pinching = false
            dragging = false
        }
        .onChange(of: model.large[current].map { ObjectIdentifier($0.image) }) { _, _ in
            settleCrop()
        }
        // Undo can restore the cached print before its replacement renders.
        // In that case there is no new image identity to clear the gesture.
        .onChange(of: record?.edits) { _, _ in
            if let record, model.large[current]?.key == PrintCache.key(record) { settleCrop() }
        }
        // Lifting the pen, by any means, keeps what was written.
        .onChange(of: draftCaption) { _, words in
            if words.count > 60 { draftCaption = String(words.prefix(60)) }
        }
        .onChange(of: penDown) { _, down in
            if !down { finishWriting() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { finishWriting() }
            // The phone may end the app before the wait is over.
            if phase != .active { pause.flush() }
        }
        .onDisappear {
            lifted = false
            finishWriting()
            // Folding the phone takes the question away unanswered. The words are kept, as a photo's are.
            finishVideoCaption()
            model.stopTrying()
            model.dropSharp()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            model.releasePreviews(keeping: current)
        }
        .alert("Caption", isPresented: $videoCaption) {
            TextField("A few words", text: $draftCaption)
            Button("Save") { finishVideoCaption() }
            Button("Cancel", role: .cancel) { captionTarget = nil }
        } message: {
            Text("Leave it empty to clear it.")
        }
        .alert(DeleteWords.question(deleteTarget.map { [$0] } ?? []), isPresented: $confirmingDelete, presenting: deleteTarget) { target in
            Button(DeleteWords.answer([target]), role: .destructive) {
                guard let record, record.id == target.id else { return }
                let next = ScrapbookModel.nextAfterDeleting(record.id, in: records)
                following = next
                Task {
                    let deleted = await model.delete(record)
                    following = nil
                    // Usually the next print has come up already, or another has been turned to.
                    guard deleted, current == record.id else { return }
                    if let next { current = next } else { close() }
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: { _ in
            Text(DeleteWords.recovery(count: 1))
        }
    }

    /// The print with everything that moves it: the push, the pinch, the hop, and coming up off the desk.
    private func posed(_ record: PhotoRecord, thumbnail: CGImage?) -> some View {
        Group {
            if record.isVideo {
                MoviePage(record: record, thumbnail: thumbnail, model: model,
                          isCurrent: !leaving && !confirmingDelete && !videoCaption, paused: $moviePaused)
            } else {
                HeldPrint(record: record, image: image(of: record, thumbnail: thumbnail),
                          flipped: flipped, comparing: comparing, pan: comparing ? .zero : pan, pinch: comparing ? 1 : pinch,
                          twist: comparing ? PrintTwist() : twist,
                          whole: model.wholeImage(for: record), window: comparing ? nil : panWindow,
                          strip: AnyView(strip(for: record)), printSize: $printSize)
                    // Drawn ahead for any print that has been cropped, so it is there the moment a finger moves it.
                    .task(id: canMove(record) ? PrintCache.key(record) : nil) {
                        if canMove(record) { await model.loadWhole(for: record) }
                    }
                    .task(id: PrintCache.key(record)) { await model.loadLarge(for: record) }
                    .task(id: record.id) { await model.loadPictureSize(for: record) }
                    .task(id: flipped ? PrintMemory.Input(record) : nil) {
                        if flipped { await model.remember(record.id) }
                    }
                    // The back has nothing on it to press, so a tap anywhere turns it face up again.
                    // Face up there is no such tap at all, or it would win over the two that look closer.
                    .gesture(TapGesture().onEnded { flip() }, isEnabled: flipped)
                    .accessibilityAction(named: "Turn over") { flip() }
            }
        }
        .overlay(alignment: .topLeading) {
            // A still print wears its star on the picture; a video playing here has it laid over its corner.
            if record.starred == true && record.isVideo {
                PencilStar().frame(width: 30, height: 30).padding(22).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            if !record.isVideo, !flipped { pictureForVoiceOver(record) }
        }
        .overlay(alignment: .bottom) {
            if !record.isVideo, flipped { turnBackForVoiceOver }
        }
        .id(record.id)
        .scaleEffect(closer.scale)
        .offset(closer.offset)
        .offset(y: hop ? -22 : 0)
        .scaleEffect(hop ? 1.04 : 1)
        .scaleEffect(twist.paperScale(in: printSize))
        .rotationEffect(.degrees(Double(drag.width) / 26 + twist.paper))
        .offset(x: drag.width, y: drag.height)
        .scaleEffect(lifted || (fromSlot && !leaving) || reduceMotion ? 1 : 0.55)
        .opacity(faded ? 0 : lifted || (fromSlot && !leaving && !reduceMotion) ? 1 : 0)
    }

    private func print(of record: PhotoRecord, width: CGFloat, thumbnail: CGImage?) -> some View {
        posed(record, thumbnail: thumbnail)
        // The repeating paper watermark is much larger than the card. Keep
        // touch and accessibility bounds on the print, clear of the rulers.
        .contentShape([.interaction, .accessibility], Rectangle())
        .gesture(push(record, width: width))
        .simultaneousGesture(pinchAndTwist(record))
        // Two taps bring the spot tapped nearer. The bench keeps the picture for cropping.
        .gesture(SpatialTapGesture(count: 2).onEnded { tap in
            let spot = CGSize(width: tap.location.x - printFrame.width / 2, height: tap.location.y - printFrame.height / 2)
            settleCloser(closer.tapped(at: spot, print: printFrame.size, room: fullSize ?? printFrame.size))
        }, isEnabled: !record.isVideo && !editing && !flipped && !writing)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(record.isVideo ? "Video" : "Photo") taken \(record.capturedAt.formatted(date: .abbreviated, time: .shortened))")
        .accessibilityValue(editing ? rotationDescription(record) : "")
    }

    private func push(_ record: PhotoRecord, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($pushHeld) { _, held, _ in held = true }
            .onChanged { value in
                if !dragging { lookedClose = false }
                dragging = true
                // Once a touch has looked closer it moves nothing else, even back at full size.
                if lookedClose || hold != nil || closer.isClose {
                    lookedClose = true
                    drag = .zero
                    return
                }
                // A cropped picture moves inside its frame under the finger, and so does one being pinched.
                // A whole one has nowhere to go: at the bench it only gives a little, and otherwise the push deals the next print.
                if cropping || pinching || (canMove(record) && !writing) {
                    takeHold(record)
                    cropping = true
                    drag = .zero
                    pan = value.translation
                } else if writing || atBench(record) {
                    drag = PrintRelease.give(value.translation)
                } else {
                    drag = CGSize(width: value.translation.width, height: max(-24, value.translation.height))
                }
            }
            .onEnded { value in
                dragging = false
                if lookedClose {
                    settlePush()
                    return
                }
                if cropping {
                    // Two fingers end one after the other: the crop is made once, when the last lifts.
                    if !pinching { finishCrop(record) }
                    return
                }
                switch PrintRelease.decide(value.translation, atBench: atBench(record), writing: writing) {
                case .deal(let offset): step(offset, width: width)
                case .putDown: putBack()
                case .liftPen:
                    finishWriting()
                    withAnimation(.spring(duration: 0.3, bounce: 0.4)) { drag = .zero }
                case .springBack:
                    withAnimation(.spring(duration: 0.3, bounce: 0.4)) { drag = .zero }
                }
            }
    }

    private func pinchAndTwist(_ record: PhotoRecord) -> some Gesture {
        MagnifyGesture().simultaneously(with: RotateGesture(minimumAngleDelta: .degrees(1)))
            .updating($pinchHeld) { _, held, _ in held = true }
            .onChanged { value in
                guard !record.isVideo, !flipped, !comparing, !writing else { return }
                guard editing else {
                    if let pinch = value.first {
                        lookCloser(pinch.magnification, at: CGSize(width: pinch.startLocation.x - printFrame.width / 2,
                                                                   height: pinch.startLocation.y - printFrame.height / 2))
                    }
                    return
                }
                let scale = value.first?.magnification ?? 1
                let degrees = value.second?.rotation.degrees ?? 0
                guard pinching || abs(scale - 1) > 0.03 || abs(degrees) > 1.5 else { return }
                takeHold(record)
                pinching = true
                cropping = true
                drag = .zero
                let zoom = record.edits?.zoom ?? 1
                if value.first != nil {
                    pinch = abs(scale - 1) < 0.015 ? 1 : min(4 / zoom, max(1 / zoom, scale))
                }
                if value.second != nil {
                    // Don't tilt a straight print for a small wobble during a zoom.
                    let wobble = abs(scale - 1) > 0.03 && abs(degrees) < 4 && twist.delta == 0
                    if !wobble {
                        let previous = twist.angle
                        twist.update(degrees: degrees)
                        if twist.angle != previous, twist.angle.truncatingRemainder(dividingBy: 90) == 0 {
                            Feedback.released()
                        }
                    }
                }
            }
            .onEnded { _ in
                if hold != nil { letGoCloser() }
                guard pinching else { return }
                pinching = false
                if !dragging { finishCrop(record) }
            }
    }

    /// A push the phone cut short: the print goes back to its place, or keeps the crop it had reached.
    /// One that ended in the ordinary way has been dealt with already.
    private func pushTakenAway() {
        guard dragging else { return }
        dragging = false
        if cropping {
            if !pinching, let record { finishCrop(record) }
        } else {
            settlePush()
        }
    }

    private func pinchTakenAway() {
        if hold?.pinching == true { letGoCloser() }
        guard pinching else { return }
        pinching = false
        if !dragging, let record { finishCrop(record) }
    }

    private func settlePush() {
        guard drag != .zero else { return }
        withAnimation(.spring(duration: 0.3, bounce: 0.4)) { drag = .zero }
    }

    private func image(of record: PhotoRecord, thumbnail: CGImage?) -> CGImage? {
        let print = model.large[record.id]?.image ?? thumbnail
        if comparing { return model.asShot(for: record) ?? print }
        if let trying = model.trying, trying.id == record.id { return trying.image }
        return (closer.isClose ? model.sharpImage(for: record) : nil) ?? print
    }

    private func rotationDescription(_ record: PhotoRecord) -> String {
        let edits = record.edits ?? Edits()
        let degrees = Double(edits.quarterTurns * 90) + edits.straighten
        return "Rotation \(degrees.formatted(.number.precision(.fractionLength(0...1))))°"
    }

    /// The white space under the picture, in hand: a corner to turn the print over by, the words, and a pen.
    /// Tap the words to write there, as you would on the real thing.
    private func strip(for record: PhotoRecord) -> some View {
        let paper = Paper.stock(for: record)
        let narrow = printSize.width < 240
        return HStack(spacing: 0) {
            Button { flip() } label: {
                Image(systemName: "arrow.uturn.right").font(.system(size: 13, weight: .bold))
                    .frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Turn over")
            if writing {
                TextField("A few words", text: $draftCaption)
                    .focused($penDown).submitLabel(.done)
                    .multilineTextAlignment(.center)
                    .tint(Color(red: 0.12, green: 0.16, blue: 0.45))
                    .onSubmit { finishWriting() }
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Write on the print")
            } else if record.showsCaption {
                Button { startWriting(record) } label: {
                    Text(PrintCard.caption(for: record, compact: narrow))
                        .lineLimit(narrow ? 2 : 1).multilineTextAlignment(.center).minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Caption").accessibilityValue(PrintCard.caption(for: record))
                .accessibilityHint("Tap to write on the print.")
            } else {
                Spacer(minLength: 0)
            }
            // On a narrow portrait the words themselves remain the writing button.
            if writing || (record.showsCaption && !narrow) {
                Button { writing ? finishWriting() : startWriting(record) } label: {
                    Image(systemName: writing ? "checkmark" : "pencil").font(.system(size: 14, weight: .bold))
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(writing ? "Finish writing" : "Write").accessibilityHidden(!writing)
            }
            if !writing {
                Button {
                    Task { await model.toggleCaption(on: record.id) }
                } label: {
                    Image(systemName: record.showsCaption ? "eye" : "eye.slash")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(record.showsCaption ? "Hide caption" : "Show caption")
                .accessibilityHint("Also applies when sharing this print.")
            }
        }
        .buttonStyle(.plain)
        // Written in the same hand, on the same paper, as the print shows in the drawer.
        .font(.custom(paper.font, size: 17 * (paper.font.hasPrefix("Courier") ? 0.82 : paper.font.hasPrefix("Snell") ? 1.15 : 1)))
        .foregroundStyle(paper.ink)
    }

    /// The tools and the bench making way for the keyboard. Only for that change: laid over the whole print
    /// instead, it took the spring out of a turn or a push that finished the words.
    private var makingRoom: Animation? { reduceMotion ? nil : .easeOut(duration: 0.22) }

    private func startWriting(_ record: PhotoRecord) {
        draftCaption = record.caption ?? ""
        withAnimation(makingRoom) { writingOn = record.id }
        penDown = true
    }

    private func settleCrop() {
        // Not out from under fingers that are already making the next crop.
        if !cropping {
            pan = .zero
            pinch = 1
            panWindow = nil
            twist = PrintTwist()
        }
    }

    private func finishWriting() {
        guard let id = writingOn else { return }
        // The keyboard may still hold the last of the words, and only hands them over as it lets go.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(makingRoom) { writingOn = nil }
        penDown = false
        saveCaption(on: id)
    }

    /// A video's words are written in an alert. Its target is cleared by either answer.
    private func finishVideoCaption() {
        guard let id = captionTarget else { return }
        captionTarget = nil
        saveCaption(on: id)
    }

    private func saveCaption(on id: UUID) {
        let words = String(draftCaption.prefix(60)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let original = model.records.first(where: { $0.id == id }), words != (original.caption ?? "") else { return }
        if !words.isEmpty { Feedback.write() }
        let revision = UUID()
        pendingCaptions[id] = revision
        Task {
            await model.write(words, on: id)
            if pendingCaptions[id] == revision { pendingCaptions[id] = nil }
        }
    }

    // MARK: The print, its labels and the bench

    /// The print in hand with everything round it but the bench.
    private func held(_ record: PhotoRecord, plan: BenchPlan, room: CGSize, width: CGFloat) -> some View {
        // Nothing is laid over a print held near the eye. The labels keep their places, so it does not move.
        let away = closer.isClose
        // An upright phone with the bench out: the picture and the bench share the screen between them.
        let tight = atBench(record) && !plan.oneRow
        let slidesIn = arriving && !reduceMotion
        return VStack(spacing: 6) {
            // The keyboard takes the lower half, so a print being written on has what is left to itself.
            if !writing {
                topLabels(record, plan: plan).modifier(PutAside(aside: away || !lifted))
            }
            message.modifier(PutAside(aside: away || !lifted))
            VStack(spacing: 0) {
                if !record.isVideo, !writing { behind(record).modifier(PutAside(aside: away || !lifted)) }
                PrintThumbnail(record: record, model: model) { thumbnail in
                    print(of: record, width: width, thumbnail: thumbnail)
                }
                .id(record.id)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { printFrame = $0 }
                .zIndex(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Where it sat under the slot: centred on the whole screen and a little higher.
            .offset(x: slidesIn && plan.beside ? 179 : 0, y: slidesIn ? (plan.beside ? -10 : room.height * 0.18) : 0)
            .zIndex(1)
            if !writing {
                if !tight { neighbours(record, plan: plan).modifier(PutAside(aside: away || !lifted)) }
                if !plan.oneRow, !tight { bottomLabels(record).modifier(PutAside(aside: away || !lifted)) }
            }
        }
        // A print held close passes over the labels, which are out of the way.
        .zIndex(away ? 1 : 0)
    }

    private func bench(for record: PhotoRecord, plan: BenchPlan, room: CGSize) -> some View {
        let shown = lifted && (plan.beside || !writing)
        let mat = EditBench(record: record, model: model, plan: plan, tab: $tab, busy: writing || cropping, pause: pause)
        return Group {
            if plan.beside {
                mat.frame(width: 336).frame(maxHeight: .infinity)
            } else if plan.tabbed {
                // Always the same height, so the print stays put as the tabs change. Folded flat rather than
                // taken away while writing, so it keeps its place and its rulers.
                mat.frame(height: writing ? 0 : plan.tabbedHeight)
            } else {
                AtMost(height: writing ? 0 : room.height * 0.55) { mat }.layoutPriority(1)
            }
        }
        .opacity(shown && !faded ? 1 : 0)
        .allowsHitTesting(shown)
        .accessibilityHidden(!plan.beside && writing)
        .offset(x: lifted || !plan.beside || reduceMotion ? 0 : (fromSlot ? 340 : 50), y: lifted || plan.beside || reduceMotion ? 0 : 50)
        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: plan.beside ? .trailing : .bottom).combined(with: .opacity))
    }

    @ViewBuilder private var message: some View {
        if let saveMessage, !writing {
            VStack(spacing: 2) {
                Text(saveMessage).font(.custom("AvenirNext-DemiBold", size: 14)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                if saveMessage == PhotoSaveResult.noAccess.message {
                    Button("OPEN SETTINGS") { OrientationLock.openSettings() }
                        .buttonStyle(LabelTape(tape: .blue, size: 13, lean: 0.5))
                }
            }
        }
    }

    /// Tucked behind the top of the print: the negative it was made from. Turned over, a handmade camera's
    /// print has the camera itself there.
    @ViewBuilder private func behind(_ record: PhotoRecord) -> some View {
        if flipped, CameraRecipeFile(record) != nil {
            PrintCameraLabels(record: record, model: model, leave: { close() })
                .padding(.bottom, 4)
        } else {
            let busy = dragging || pinching || flipped || hop
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                holdLabel(record).padding(.trailing, 12)
            }
            .frame(width: max(170, printSize.width))
            .padding(.bottom, -9)
            .opacity(busy ? 0 : 1)
            .allowsHitTesting(!busy)
            .accessibilityHidden(busy)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: busy)
        }
    }

    /// The other prints, and on a wide mat with the bench out, the shapes this one can be cut to.
    private func neighbours(_ record: PhotoRecord, plan: BenchPlan) -> some View {
        let pile = pile
        return HStack(spacing: 12) {
            if atBench(record), plan.shapeUnderPrint {
                ShapeControls(record: record, model: model, row: true)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(CuttingMat())
                    .frame(width: ShapeControls.offersFullFrame(record) ? 320 : 278)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
            // A push or a pinch moves only the print, and must not deal out a long strip again on every frame.
            Filmstrip(model: model, pile: pile, current: record.id) { current = $0 }.equatable()
            if let index = pile.positions[record.id], !atBench(record) {
                Text("\(index + 1) of \(pile.records.count)")
                    .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1).fixedSize()
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: Labels

    /// Above the print. Everything is up here where there is room for it; an upright phone keeps what is most
    /// wanted under the print, by the thumb.
    @ViewBuilder private func topLabels(_ record: PhotoRecord, plan: BenchPlan) -> some View {
        let editing = atBench(record)
        Group {
            if editing {
                Fitted(spacing: plan.oneRow ? 12 : 8) {
                    drawerLabel
                    Spacer(minLength: 0)
                    if plan.oneRow { shareLabel(record) }
                    saveLabel(record, short: false)
                    MoreCopies(record: record, model: model, saved: saved) { save(record, as: $0) }
                } short: {
                    drawerLabel
                    Spacer(minLength: 0)
                    if plan.oneRow { shareLabel(record) }
                    saveLabel(record, short: true)
                    MoreCopies(record: record, model: model, saved: saved) { save(record, as: $0) }
                } pinned: {
                    // The way out of the bench never slides off the edge.
                    editLabel
                }
            } else if plan.oneRow {
                Fitted(spacing: 14) {
                    drawerLabel
                    allLabels(record, short: false)
                    Spacer(minLength: 0)
                } short: {
                    drawerLabel
                    allLabels(record, short: true)
                    Spacer(minLength: 0)
                } pinned: {
                    deleteLabel(record)
                }
            } else {
                Fitted(spacing: 12) {
                    drawerLabel
                    Spacer(minLength: 0)
                    starLabel(record)
                } short: {
                    drawerLabel
                    Spacer(minLength: 0)
                    starLabel(record)
                } pinned: {
                    deleteLabel(record).padding(.leading, 6)
                }
            }
        }
        // Clear of the camera's hole at the top left of an open Duo.
        .padding(.leading, Device.hasHinge && !Device.isPad && plan.beside ? 62 : 0)
    }

    @ViewBuilder private func allLabels(_ record: PhotoRecord, short: Bool) -> some View {
        starLabel(record)
        firstLabel(record)
        saveLabel(record, short: short)
        shareLabel(record)
        if !record.isVideo {
            MoreCopies(record: record, model: model, saved: saved) { save(record, as: $0) }
        }
    }

    private func bottomLabels(_ record: PhotoRecord) -> some View {
        Fitted(spacing: 12) {
            firstLabel(record)
            saveLabel(record, short: false)
        } short: {
            firstLabel(record)
            saveLabel(record, short: true)
        } pinned: {
            shareLabel(record)
            if !record.isVideo { MoreCopies(record: record, model: model, saved: saved) { save(record, as: $0) } }
        }
    }

    /// A photo is edited, and written on where it is white. Film has no white space, so a video has a label for that.
    @ViewBuilder private func firstLabel(_ record: PhotoRecord) -> some View {
        if record.isVideo {
            Button("CAPTION") {
                draftCaption = record.caption ?? ""
                captionTarget = record.id
                videoCaption = true
            }
            .buttonStyle(LabelTape(tape: .blue, size: 13, lean: -0.6)).accessibilityLabel("Caption")
        } else {
            editLabel
        }
    }

    private var drawerLabel: some View {
        Button("‹ DRAWER") { putBack() }.buttonStyle(LabelTape(size: 13, lean: -0.8))
            .accessibilityLabel("Back to the drawer")
            .accessibilityInputLabels(["Drawer", "Back to the drawer"])
    }

    private var editLabel: some View {
        Button(editing ? "DONE" : "EDIT") {
            Feedback.button()
            toggleBench()
        }
        .buttonStyle(LabelTape(tape: editing ? .green : .blue, size: 13, lean: 0.7))
        .accessibilityLabel(editing ? "Done editing" : "Edit this picture")
        .accessibilityInputLabels(editNames)
    }

    /// What Voice Control answers to: the word on the label first.
    private var editNames: [LocalizedStringKey] { editing ? ["Done", "Done editing"] : ["Edit", "Edit this picture"] }

    private func toggleBench() {
        wholePrint()
        // The bench works on the picture, so it never comes out over the back of one.
        let opening = !editing
        guard reduceMotion else {
            withAnimation(.spring(duration: 0.4, bounce: 0.2)) {
                editing = opening
                if opening { flipped = false }
            }
            return
        }
        // The print changes place and size while it cannot be seen, so nothing slides.
        guard !faded else { return }
        withAnimation(.easeOut(duration: 0.12)) { faded = true } completion: {
            editing = opening
            if opening { flipped = false }
            withAnimation(.easeIn(duration: 0.15)) { faded = false }
        }
    }

    private func saveLabel(_ record: PhotoRecord, short: Bool) -> some View {
        let complete = saved.has(record, as: .finished)
        return Button(saving[record.id] == .finished ? "SAVING…" : complete ? "SAVED  ✓" : short ? "SAVE" : "SAVE TO PHOTOS") {
            save(record, as: .finished)
        }
        .buttonStyle(LabelTape(tape: .green, size: short ? 13 : 15, lean: 0.6))
        .accessibilityLabel("Save to Photos")
        .accessibilityValue(saving[record.id] == .finished ? "Saving" : complete ? "Saved" : "")
        .disabled(complete || saving[record.id] != nil)
    }

    private func save(_ record: PhotoRecord, as kind: ScrapbookModel.CopyKind) {
        let id = record.id
        pause.flush()
        guard saving[id] == nil else { return }
        saveMessage = nil
        Task {
            // Words and ruler steps just finished reach the drawer before this runs, so the copy has them too.
            let latest = model.records.first { $0.id == id } ?? record
            let result = await model.saveToPhotos(latest, as: kind)
            guard result == .saved else {
                if current == id && lifted { saveMessage = result.message }
                else { model.storageError = result.message }
                UIAccessibility.post(notification: .announcement, argument: result.message)
                return
            }
            saved.add(latest, as: kind)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let message = switch kind {
            case .finished: "Saved to Photos"
            case .original: "Unfiltered photo saved to Photos"
            case .paper: "Print saved to Photos"
            }
            UIAccessibility.post(notification: .announcement, argument: message)
            // An older export can finish after a swipe or another edit.
            guard !reduceMotion, current == id, kind != .original,
                  let visible = self.record, saved.has(visible, as: kind) else { return }
            withAnimation(.spring(duration: 0.18, bounce: 0.2)) { hop = true } completion: {
                withAnimation(.spring(duration: 0.45, bounce: 0.55)) { hop = false }
            }
        }
    }

    private func shareLabel(_ record: PhotoRecord) -> some View {
        SinglePrintShareButton(record: record, model: model)
            .disabled(writing || pendingCaptions[record.id] != nil || pause.waiting)
            .buttonStyle(LabelTape(size: 13, lean: -0.5))
            .accessibilityLabel(record.isVideo ? "Share video" : "Share")
    }

    private func starLabel(_ record: PhotoRecord) -> some View {
        Button(record.starred == true ? "UNSTAR" : "STAR") {
            let next = starredOnly && record.starred == true ? ScrapbookModel.nextAfterUnstarring(record.id, in: records) : nil
            Task {
                guard await model.setStar(record.id, to: record.starred != true), current == record.id else { return }
                if starredOnly && record.starred == true {
                    if let next { current = next } else { close() }
                }
            }
        }.buttonStyle(LabelTape(tape: .green, size: 13))
    }

    private func deleteLabel(_ record: PhotoRecord) -> some View {
        Button("DELETE") { deleteTarget = record; confirmingDelete = true }
            .buttonStyle(LabelTape(tape: .red, size: 13, lean: 1)).accessibilityLabel("Delete")
            .disabled(saving[record.id] != nil)
    }

    // Always there: hold it down to see the picture as the phone saw it, before any camera got at it.
    // (It used to come and go with whether anything had been changed, which only looked like a fault.)
    private func holdLabel(_ record: PhotoRecord) -> some View {
        Negative(picture: model.large[record.id]?.image)
            .brightness(comparing ? 0.12 : 0)
            // It shows a little less than a finger needs. The rest is above it.
            .frame(minHeight: 44, alignment: .bottom)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 600, pressing: { down in
                comparing = down
                if down { Task { await model.loadAsShot(for: record) } }
            }, perform: { })
            .accessibilityElement()
            .accessibilityLabel("Show the original")
            .accessibilityValue(comparing ? "On" : "Off")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                comparing.toggle()
                if comparing { Task { await model.loadAsShot(for: record) } }
            }
    }

    // MARK: Looking closer

    /// The picture alone, for VoiceOver: zoomed to look at, or on the bench to crop.
    private func pictureForVoiceOver(_ record: PhotoRecord) -> some View {
        Color.clear
            .frame(width: max(0, printSize.width - 16), height: max(0, printSize.height - 60))
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Picture")
            .accessibilityAddTraits(.isImage)
            .accessibilityValue(voiceOverValue(record))
            .accessibilityZoomAction { action in
                let nearer = action.direction == .zoomIn
                if atBench(record) { crop(record, nearer ? .closer : .wider) }
                else { settleCloser(closer.pinched(by: nearer ? 1.5 : 1 / 1.5, at: .zero)) }
            }
            .accessibilityActions {
                if atBench(record) {
                    ForEach(CropStep.allCases, id: \.self) { step in
                        Button(step.name) { crop(record, step) }
                    }
                }
            }
    }

    /// The way back to the front for VoiceOver. The corner mark that turns the print over is on the side now hidden.
    private var turnBackForVoiceOver: some View {
        Color.clear.frame(height: 44)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Turn over")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { flip() }
    }

    private func voiceOverValue(_ record: PhotoRecord) -> String {
        if atBench(record), let picture = pictureSize(record) { return record.framingEdits.cropWords(in: picture) }
        return closer.isClose ? "Zoom \(Double(closer.scale).formatted(FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))))" : ""
    }

    /// Once a print is close the whole screen moves it.
    private var closeHands: some View {
        // Out to the glass on every side. A Duo's cover keeps a wide strip by the camera, and a finger of a pinch
        // that came down there was not counted, which left the other to slide the print about.
        Color.clear.contentShape(Rectangle()).ignoresSafeArea()
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                .updating($slideHeld) { _, held, _ in held = true }
                .onChanged { value in
                    if hold == nil { hold = CloserHold(closer) }
                    hold?.slide(value.translation)
                    follow()
                }
                .onEnded { _ in letGoSlide() }
                .simultaneously(with: MagnifyGesture()
                    .updating($pinchHeld) { _, held, _ in held = true }
                    .onChanged { pinch in
                        lookCloser(pinch.magnification, at: CGSize(width: pinch.startLocation.x - printFrame.midX,
                                                                   height: pinch.startLocation.y - printFrame.midY))
                    }
                    .onEnded { _ in letGoCloser() }))
            .simultaneousGesture(tapsBack)
            .accessibilityHidden(true)
            .overlay(alignment: .bottom) {
                Button("WHOLE PRINT") { wholePrint() }
                    .buttonStyle(LabelTape(size: 13, lean: -0.6))
                    .padding(.bottom, 14)
                    .modifier(PutAside(aside: !closer.isClose))
            }
    }

    /// Two taps anywhere, or one beside the print, bring it back whole. The single tap waits to see that it is
    /// not the first of two, or the second would land on the desk and put the print away.
    private var tapsBack: some Gesture {
        TapGesture(count: 2)
            .exclusively(before: SpatialTapGesture(coordinateSpace: .named(Self.space)))
            .onEnded { taps in
                switch taps {
                case .first: wholePrint()
                case .second(let tap):
                    if !closer.frame(of: printFrame).contains(tap.location) { wholePrint() }
                }
            }
    }

    /// `middle` is the print's own, in whatever the fingers are measured against. On the print that is its size.
    /// `spot` is where the fingers came down, from the middle of the print.
    private func lookCloser(_ magnification: CGFloat, at spot: CGSize) {
        guard hold != nil || abs(magnification - 1) > 0.02 else { return }
        if hold == nil {
            hold = CloserHold(closer)
            lookedClose = true
            drag = .zero
        }
        hold?.pinch(magnification, at: spot)
        follow()
    }

    private func follow() {
        if let hold { closer = hold.closer(print: printFrame.size, room: fullSize ?? printFrame.size) }
    }

    private func letGoCloser() {
        hold?.endPinch(closer)
        rest()
    }

    private func letGoSlide() {
        hold?.endSlide(closer)
        rest()
    }

    private func rest() {
        guard hold?.idle != false else { return }
        hold = nil
        settleCloser(closer.rested(print: printFrame.size, room: fullSize ?? printFrame.size))
    }

    private func settleCloser(_ next: Closer) {
        let next = next.scale < 1 ? Closer() : next
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.32, bounce: 0.15)) { closer = next }
    }

    private func wholePrint(animated: Bool = true) {
        hold = nil
        guard closer != Closer() else { return }
        if animated { settleCloser(Closer()) } else { closer = Closer() }
    }

    private func pictureSize(_ record: PhotoRecord) -> CGSize? {
        guard let size = model.pictureSizes[record.id] else { return nil }
        let turned = (record.edits?.quarterTurns ?? 0) % 2 == 1
        return turned ? CGSize(width: size.height, height: size.width) : size
    }

    /// A video has no bench, even when the last photo left it out.
    private func atBench(_ record: PhotoRecord) -> Bool { editing && !record.isVideo }

    private func canMove(_ record: PhotoRecord) -> Bool {
        // Only at the bench. A print merely being looked at is flicked on to the next, cropped or not.
        guard editing, !record.isVideo, !flipped, let picture = pictureSize(record) else { return false }
        return record.framingEdits.hasRoomToMove(in: picture)
    }

    /// Notes what the print shows as the fingers take hold, and has the whole picture drawn if it is not yet.
    private func takeHold(_ record: PhotoRecord) {
        guard !cropping, let picture = pictureSize(record) else { return }
        // A second push begun before the first has been redrawn starts from where the first left the
        // picture, which the record already knows. Starting from the old print made it jump back.
        pan = .zero
        pinch = 1
        twist = PrintTwist(initial: record.edits?.straighten ?? 0)
        let rect = record.framingEdits.cropRect(in: picture)
        panWindow = CGRect(x: rect.minX / picture.width, y: rect.minY / picture.height, width: rect.width / picture.width, height: rect.height / picture.height)
        if model.wholeImage(for: record) == nil { Task { await model.loadWhole(for: record) } }
    }

    private func finishCrop(_ record: PhotoRecord) {
        cropping = false
        crop(record, pinch: Double(pinch), drag: pan)
    }

    /// Makes the crop the fingers have just shown. The picture stays where it was pushed until the redrawn print arrives.
    private func crop(_ record: PhotoRecord, pinch amount: Double, drag: CGSize) {
        let before = record.framingEdits
        // The picture area is the print less its paper border and writing space.
        let paper = Paper.stock(for: record)
        let shown = CGSize(width: max(1, printSize.width - paper.side * 2), height: max(1, printSize.height - paper.top - 44))
        guard let picture = pictureSize(record) else {
            withAnimation(.spring(duration: 0.3)) { pan = .zero; pinch = 1; twist = PrintTwist() } completion: { if !cropping { panWindow = nil } }
            return
        }
        let translation = twist.translated(drag, aspect: shown.width / shown.height)
        var after = before.gestured(pinch: amount, drag: translation, shown: shown, picture: picture)
        after.twist(by: twist.delta)
        if after == before {
            // Nothing changed, so no redrawn print is coming to let go of the moving picture: let go here.
            withAnimation(.spring(duration: 0.3, bounce: 0.3)) { pan = .zero; pinch = 1; twist.delta = 0 } completion: { if !cropping { panWindow = nil } }
        } else {
            Task { await model.change(record.id, as: "crop") { $0.applyEdits(after, from: record) } }
        }
    }

    /// One small step of the crop, for VoiceOver, and where it leaves the picture.
    private func crop(_ record: PhotoRecord, _ step: CropStep) {
        guard let picture = pictureSize(record) else { return }
        let after = record.framingEdits.stepped(step, in: picture)
        let turned = after.quarterTurns == record.framingEdits.quarterTurns ? picture : CGSize(width: picture.height, height: picture.width)
        let words = after == record.framingEdits ? "That is as far as it goes" : after.cropWords(in: turned)
        UIAccessibility.post(notification: .announcement, argument: words)
        guard after != record.framingEdits else { return }
        Task { await model.change(record.id, as: "crop") { $0.applyEdits(after, from: record) } }
    }

    private func flip() {
        finishWriting()
        wholePrint()
        // VoiceOver leaves the original showing. It must not still be there when the print is turned back.
        comparing = false
        withAnimation(turning) { flipped.toggle() }
        Feedback.print()
    }

    private var turning: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.55, bounce: 0.25) }

    private func turnUpForBench() {
        guard editing, flipped else { return }
        withAnimation(turning) { flipped = false }
    }

    /// Deals the next print: this one slides off the way it was pushed and the next comes in behind it.
    private func step(_ offset: Int, width: CGFloat) {
        guard let index = records.firstIndex(where: { $0.id == current }), records.indices.contains(index + offset) else {
            // The end of the pile: it springs back.
            withAnimation(.spring(duration: 0.35, bounce: 0.5)) { drag = .zero }
            return
        }
        let start = current
        heading = offset
        Feedback.print()
        if reduceMotion {
            fade(to: offset, from: start)
            return
        }
        withAnimation(.easeIn(duration: 0.16)) {
            drag = CGSize(width: CGFloat(-offset) * width, height: 0)
        } completion: {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                // Found afresh: the pile may have changed while the print was sliding.
                guard current == start, !confirmingDelete, let now = records.firstIndex(where: { $0.id == current }),
                      records.indices.contains(now + offset) else { drag = .zero; return }
                current = records[now + offset].id
                flipped = false
                drag = CGSize(width: CGFloat(offset) * width, height: 0)
            }
            withAnimation(.spring(duration: 0.4, bounce: 0.22)) { drag = .zero }
        }
    }

    /// The same deal without the slide: one print fades and the next takes its place.
    private func fade(to offset: Int, from start: UUID) {
        withAnimation(.easeOut(duration: 0.12)) { faded = true } completion: {
            drag = .zero
            if current == start, !confirmingDelete, let now = records.firstIndex(where: { $0.id == current }),
               records.indices.contains(now + offset) {
                current = records[now + offset].id
            }
            withAnimation(.easeIn(duration: 0.15)) { faded = false }
        }
    }

    private func tapBeside() {
        if closer.isClose, !writing { wholePrint(); return }
        switch PrintRelease.besideTap(atBench: editing && record?.isVideo == false, writing: writing) {
        case .liftPen: finishWriting()
        case .putDown: putBack()
        case .deal, .springBack: break
        }
    }

    /// What VoiceOver's scrub does: puts away whatever is nearest, one thing at a time.
    private func stepBack() {
        if writing { finishWriting() }
        else if closer.isClose { wholePrint() }
        else if flipped { flip() }
        else if editing, record?.isVideo == false { toggleBench() }
        else { putBack() }
    }

    private func putBack() {
        Feedback.print()
        withAnimation(.easeIn(duration: 0.22)) {
            leaving = true
            lifted = false
            drag = .zero
        } completion: {
            close()
        }
    }
}

/// The neighbouring pictures in a row under the print, for jumping straight to one.
private struct Filmstrip: View, Equatable {
    let model: ScrapbookModel
    let pile: PrintPile
    let current: UUID
    let choose: (UUID) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static func == (one: Self, other: Self) -> Bool { one.pile === other.pile && one.current == other.current }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(pile.records) { record in
                        let chosen = record.id == current
                        PrintThumbnail(record: record, model: model) { thumbnail in
                            Button { choose(record.id) } label: {
                                Color(white: 0.3).aspectRatio(4 / 3, contentMode: .fit)
                                    .overlay {
                                        if let image = thumbnail {
                                            Image(decorative: image, scale: 1).resizable().scaledToFill()
                                        }
                                    }
                                    .clipped()
                                    .padding(2).background(Color(red: 0.957, green: 0.941, blue: 0.902))
                                    .frame(height: 42)
                                    .overlay(alignment: .topLeading) {
                                        if record.starred == true { PencilStar().frame(width: 15, height: 15).allowsHitTesting(false) }
                                    }
                                    .overlay(alignment: .bottomTrailing) {
                                        if record.isVideo {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                                .padding(4).background(.black.opacity(0.65), in: Circle()).padding(3)
                                                .allowsHitTesting(false).accessibilityHidden(true)
                                        }
                                    }
                                    .opacity(chosen ? 1 : 0.55)
                                    .offset(y: chosen ? -5 : 0)
                                    .shadow(color: .black.opacity(0.5), radius: chosen ? 4 : 1, y: chosen ? 3 : 1)
                                    .animation(.spring(duration: 0.25, bounce: 0.3), value: chosen)
                            }
                        }
                        .buttonStyle(.plain)
                        .id(record.id)
                        .accessibilityLabel("Go to the \(record.isVideo ? "video" : "photo") taken \(record.capturedAt.formatted(date: .abbreviated, time: .shortened))")
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
            }
            .frame(height: 58)
            .mask(EdgeFade())
            .onChange(of: current, initial: true) { _, id in
                withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}

/// A print that can be turned over. While it is being redrawn after a change it goes on showing the last
/// picture, so the paper never goes blank in your hand.
private struct HeldPrint: View {
    let record: PhotoRecord
    var image: CGImage?
    var flipped: Bool
    var comparing: Bool
    var pan = CGSize.zero
    var pinch: CGFloat = 1
    var twist = PrintTwist()
    var whole: CGImage?
    var window: CGRect?
    var strip: AnyView?
    @Binding var printSize: CGSize
    @State private var held: CGImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = image ?? held
        // Where motion is reduced one side fades into the other, and nothing swings round.
        let half: Double = reduceMotion ? 0 : 180
        ZStack {
            PrintCard(record: record, image: shown, large: true, pan: pan, pinch: pinch, twist: twist, whole: whole, window: window, strip: strip, showsStar: true,
                      showsLookBadge: !comparing && !flipped && shown != nil)
                // The hidden back can be wider than the front in a narrow editor.
                .onGeometryChange(for: CGSize.self) { $0.size } action: { printSize = $0 }
                .opacity(flipped ? 0 : 1)
                .accessibilityHidden(flipped)
                .allowsHitTesting(!flipped)
            PrintBack(record: record, shape: shown.map { CGFloat($0.width) / CGFloat($0.height) } ?? 4 / 3)
                .rotation3DEffect(.degrees(half), axis: (x: 0, y: 1, z: 0))
                .opacity(flipped ? 1 : 0)
                .accessibilityHidden(!flipped)
                .allowsHitTesting(flipped)
        }
        .rotation3DEffect(.degrees(flipped ? half : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .onChange(of: image.map { ObjectIdentifier($0) }, initial: true) { _, _ in
            if let image { held = image }
        }
    }
}

/// The back of a print: off-white paper with the lab's mark repeated across it, and notes in pen.
private struct PrintBack: View {
    let record: PhotoRecord
    var shape: CGFloat

    var body: some View {
        ZStack {
            Color(red: 0.97, green: 0.96, blue: 0.92)
            // The paper maker's mark, printed faintly on the diagonal across the whole back.
            Canvas { context, size in
                let line = context.resolve(Text(String(repeating: "HANDMEDOWN PAPER      ", count: 6))
                    .font(.system(size: 11, weight: .semibold)).tracking(2)
                    .foregroundStyle(Color(red: 0.55, green: 0.62, blue: 0.75).opacity(0.28)))
                context.translateBy(x: size.width / 2, y: size.height / 2)
                context.rotate(by: .degrees(-24))
                let rows = Int(hypot(size.width, size.height) / 70) + 1
                for row in -rows...rows {
                    context.draw(line, at: CGPoint(x: row.isMultiple(of: 2) ? -40 : -110, y: row * 35))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                if record.showsCaption, let title = record.caption ?? record.memoryTitle {
                    Text(title)
                        .font(.custom("Noteworthy-Bold", size: 24))
                        .foregroundStyle(Color(red: 0.12, green: 0.16, blue: 0.45).opacity(0.9))
                }
                Spacer()
                VStack(alignment: .leading, spacing: 4) {
                    Text((record.handmade?.name ?? CameraCatalog.camera(id: record.cameraID).name).uppercased())
                    if let number = record.printNumber { Text(number == 1 ? "FIRST PRINT" : "NO. \(number)") }
                    Text(record.flashFired ? "FLASH FIRED" : "FLASH OFF")
                    Text(record.taken(date: .abbreviated, time: .shortened).uppercased())
                    if let place = record.placeName { Text(place.uppercased()) }
                    if let count = record.peopleCount { Text(count == 1 ? "1 PERSON" : "\(count) PEOPLE") }
                }
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(white: 0.38))
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .aspectRatio(shape, contentMode: .fit)
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
    }
}

/// A video in the viewer: the frame of film itself comes to life. It plays through once when it comes to the
/// front and stops at its end, ready to be played again. Tap it to stop and start. No player controls of the
/// phone's own, only the edge of the film, which can be pulled along to find a moment.
struct MoviePage: View {
    let record: PhotoRecord
    let thumbnail: CGImage?
    let model: ScrapbookModel
    let isCurrent: Bool
    @Binding var paused: Bool
    @State private var url: URL?
    @State private var failed = false
    /// Somebody has asked for this clip to play, so it is heard even on a silenced phone.
    @State private var aloud = false
    /// It has begun by itself. A press comes only after that.
    @State private var begun = false

    var body: some View {
        PrintCard(record: record, image: thumbnail, large: true)
            .overlay {
                ZStack {
                    if failed {
                        Label("Can’t play video. Tap to retry.", systemImage: "exclamationmark.triangle")
                            .padding(10).foregroundStyle(.white).background(.black.opacity(0.75))
                    } else if let url {
                        FilmGate(url: url, length: record.duration ?? 0, playing: isCurrent && !paused, aloud: $aloud,
                                 ended: { paused = true }, failed: { failed = true; paused = true })
                        if paused {
                            Image(systemName: "play.fill")
                                .font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                                .padding(20).background(.black.opacity(0.45), in: Circle())
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { paused.toggle() }
                .padding(.horizontal, 14).padding(.top, 7).padding(.bottom, 44)
            }
            .accessibilityAction(named: paused ? "Play" : "Pause") { paused.toggle() }
            .onChange(of: paused) { _, stopped in
                guard !stopped else { return }
                failed = false
                if begun { aloud = true }
            }
            .onChange(of: url != nil && isCurrent && !paused) { _, playing in
                if playing { begun = true }
            }
            .task(id: record.id) {
                let source = await model.url(for: record)
                if !Task.isCancelled { url = source }
            }
    }
}
