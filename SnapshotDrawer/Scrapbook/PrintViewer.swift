import AVKit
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
    @State private var flipped = false
    /// Focus can leave after a swipe or a tap on the filmstrip has changed the current print.
    @State private var pendingCaptions: [UUID: UUID] = [:]
    @State private var writingOn: UUID?
    private var writing: Bool { writingOn == current }
    @Environment(\.scenePhase) private var scenePhase
    @State private var videoCaption = false
    @State private var captionTarget: UUID?
    @State private var draftCaption = ""
    @FocusState private var penDown: Bool
    /// Prints saved to Photos while the viewer has been open, and the little hop one makes as it is saved.
    @State private var saved: [UUID: String] = [:]
    private var saving: [UUID: ScrapbookModel.CopyKind] { model.saving }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hop = false
    @State private var savedPlain: Set<UUID> = []
    @State private var tweak = Tweak()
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

    /// True when this print has just come from the slot: it is already in view, centred, and glides over
    /// to make room for the bench, where otherwise a print rises from the desk.
    private let fromSlot: Bool
    @State private var arriving: Bool
    @State private var leaving = false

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

    private var records: [PhotoRecord] { model.records.filter { (filter == nil || $0.cameraID == filter) && (!starredOnly || $0.starred == true) } }
    private var record: PhotoRecord? { model.records.first { $0.id == current } }

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width > geometry.size.height
            ZStack {
                Color.black.opacity(lifted ? 0.93 : 0).ignoresSafeArea()
                    .onTapGesture { putBack() }
                if let record {
                    // The print and its neighbours; the bench comes out beside them when EDIT is pressed.
                    let layout = wide ? AnyLayout(HStackLayout(spacing: 22)) : AnyLayout(VStackLayout(spacing: 14))
                    // An upright phone with the bench out: the picture and the bench share the screen between
                    // them. The other prints and everything not to do with editing wait until DONE.
                    let tight = editing && !wide && !Device.isPad && !record.isVideo
                    layout {
                        VStack(spacing: 12) {
                            PrintThumbnail(record: record, model: model) { thumbnail in
                                print(of: record, width: geometry.size.width, thumbnail: thumbnail)
                            }
                            .id(record.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            // Where it sat under the slot: centred on the whole screen and a little higher.
                            .offset(x: arriving && wide ? 179 : 0, y: arriving ? -24 : 0)
                            if !tight {
                                Filmstrip(model: model, records: records, current: $current)
                                    .opacity(lifted ? 1 : 0)
                                    .allowsHitTesting(lifted)
                            }
                            tools(for: record, tight: tight)
                        }
                        if !record.isVideo, editing {
                            EditBench(record: record, model: model, tweak: $tweak)
                                .transition(.move(edge: wide ? .trailing : .bottom).combined(with: .opacity))
                                .frame(width: wide ? 336 : nil)
                                // On an upright phone the bench has a little under half the screen, and scrolls inside that.
                                .frame(maxHeight: wide ? .infinity : Device.isPad ? 500 : max(230, geometry.size.height * 0.46))
                                .opacity(lifted ? 1 : 0)
                                .allowsHitTesting(lifted)
                                .offset(x: lifted || !wide ? 0 : (fromSlot ? 340 : 50), y: lifted || wide ? 0 : 50)
                        }
                    }
                    .padding(.horizontal, 22).padding(.vertical, 18)
                }
            }
            // Never taller than the screen: taller, the whole viewer slid down and left a strip of desk undimmed.
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .onAppear {
            Feedback.print()
            withAnimation(.spring(duration: fromSlot ? 0.6 : 0.42, bounce: fromSlot ? 0.15 : 0.28)) {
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
        .onChange(of: current) { _, _ in
            model.stopTrying()
            saveMessage = nil
            flipped = false
            finishWriting()
            tweak = Tweak()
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
        }
        .onDisappear {
            lifted = false
            finishWriting()
            model.stopTrying()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            model.releasePreviews(keeping: current)
        }
        .alert("Caption", isPresented: $videoCaption) {
            TextField("A few words", text: $draftCaption)
            Button("Save") {
                if let id = captionTarget { saveCaption(on: id) }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Leave it empty to clear it.")
        }
        .alert(DeleteWords.question(deleteTarget.map { [$0] } ?? []), isPresented: $confirmingDelete, presenting: deleteTarget) { target in
            Button(DeleteWords.answer([target]), role: .destructive) {
                guard let record, record.id == target.id else { return }
                let next = ScrapbookModel.nextAfterDeleting(record.id, in: records)
                Task {
                    guard await model.delete(record) else { return }
                    if let next { current = next } else { close() }
                }
            }
            Button("Cancel", role: .cancel) { }
        }
    }

    @ViewBuilder private func print(of record: PhotoRecord, width: CGFloat, thumbnail: CGImage?) -> some View {
        Group {
            if record.isVideo {
                MoviePage(record: record, thumbnail: thumbnail, model: model, isCurrent: true)
            } else {
                HeldPrint(record: record, image: comparing ? (model.asShot[record.id] ?? model.large[record.id]?.image ?? thumbnail)
                                                           : (model.trying.flatMap { $0.id == record.id ? $0.image : nil } ?? model.large[record.id]?.image ?? thumbnail),
                          flipped: flipped, comparing: comparing, tweak: comparing ? Tweak() : tweak, pan: comparing ? .zero : pan, pinch: comparing ? 1 : pinch,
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
                    .onTapGesture { if flipped { flip() } }
                    .accessibilityAction(named: "Turn over") { flip() }
            }
        }
        .overlay(alignment: .topLeading) {
            // A still print wears its star on the picture; a video playing here has it laid over its corner.
            if record.starred == true && record.isVideo {
                PencilStar().frame(width: 30, height: 30).padding(22).allowsHitTesting(false)
            }
        }
        .id(record.id)
        .offset(y: hop ? -22 : 0)
        .scaleEffect(hop ? 1.04 : 1)
        .scaleEffect(twist.paperScale(in: printSize))
        .rotationEffect(.degrees(Double(drag.width) / 26 + twist.paper))
        .offset(x: drag.width, y: drag.height)
        .scaleEffect(lifted || (fromSlot && !leaving) ? 1 : 0.55)
        .opacity(lifted || (fromSlot && !leaving) ? 1 : 0)
        // The repeating paper watermark is much larger than the card. Keep
        // touch and accessibility bounds on the print, clear of the rulers.
        .contentShape([.interaction, .accessibility], Rectangle())
        .gesture(DragGesture(minimumDistance: 12)
            .onChanged { value in
                dragging = true
                // A cropped picture moves inside its frame under the finger, and so does one being pinched.
                // A whole one has nowhere to go, so the same push deals the next print instead.
                if cropping || pinching || canMove(record) {
                    takeHold(record)
                    cropping = true
                    drag = .zero
                    pan = value.translation
                } else {
                    drag = CGSize(width: value.translation.width, height: max(-24, value.translation.height))
                }
            }
            .onEnded { value in
                dragging = false
                if cropping {
                    // Two fingers end one after the other: the crop is made once, when the last lifts.
                    if !pinching { finishCrop(record) }
                    return
                }
                let t = value.translation
                if abs(t.width) > 90, abs(t.width) > abs(t.height) {
                    step(t.width < 0 ? 1 : -1, width: width)
                } else if t.height > 110 {
                    putBack()
                } else {
                    withAnimation(.spring(duration: 0.3, bounce: 0.4)) { drag = .zero }
                }
            })
        .simultaneousGesture(MagnifyGesture().simultaneously(with: RotateGesture(minimumAngleDelta: .degrees(1)))
            .onChanged { value in
                guard editing, !record.isVideo, !flipped, !comparing, !writing else { return }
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
                guard pinching else { return }
                pinching = false
                if !dragging { finishCrop(record) }
            })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(record.isVideo ? "Video" : "Photo") taken \(record.capturedAt.formatted(date: .abbreviated, time: .shortened))")
        .accessibilityValue(editing ? rotationDescription(record) : "")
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

    private func startWriting(_ record: PhotoRecord) {
        draftCaption = record.caption ?? ""
        writingOn = record.id
        penDown = true
    }

    private func settleCrop() {
        tweak = Tweak()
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
        writingOn = nil
        penDown = false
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

    @ViewBuilder private func tools(for record: PhotoRecord, tight: Bool = false) -> some View {
        VStack(spacing: 8) {
            if let saveMessage {
                Text(saveMessage).font(.custom("AvenirNext-DemiBold", size: 14)).foregroundStyle(.white)
            }
            if tight {
                // At the bench on an upright phone: only what editing needs, in one row.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { drawerLabel; editLabel; holdLabel(record) }
                    HStack(spacing: 12) { editLabel; holdLabel(record) }
                }
            } else {
            // One row of labels where there is room, two where there is not.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { firstLabels(record); secondLabels(record) }
                VStack(spacing: 2) {
                    HStack(spacing: 14) { firstLabels(record) }
                    HStack(spacing: 14) { secondLabels(record) }
                }
                // An upright phone: the way back and the two things most wanted, then the rest.
                VStack(spacing: 2) {
                    HStack(spacing: 12) { firstLabels(record, part: .main) }
                    HStack(spacing: 12) { firstLabels(record, part: .rest); secondLabels(record) }
                }
                VStack(spacing: 2) {
                    HStack(spacing: 12) { firstLabels(record, part: .main) }
                    HStack(spacing: 12) { restLabels(record) }
                    HStack(spacing: 12) { secondLabels(record) }
                }
                // The narrowest phones.
                VStack(spacing: 2) {
                    HStack(spacing: 12) { firstLabels(record, part: .main) }
                    HStack(spacing: 12) { starLabel(record); shareLabel(record) }
                    HStack(spacing: 12) { originalLabel(record) }
                    HStack(spacing: 12) { secondLabels(record) }
                }
            }
            }
            if !tight, let index = records.firstIndex(where: { $0.id == current }) {
                Text("\(index + 1) of \(records.count)")
                    .font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(.white.opacity(0.75))
                    .accessibilityHidden(true)
            }
        }
        .opacity(lifted ? 1 : 0)
        .allowsHitTesting(lifted)
    }

    /// The one thing most people want, loud; the rest quiet; the bin out on its own at the end.
    private enum LabelPart { case all, main, rest }

    @ViewBuilder private func firstLabels(_ record: PhotoRecord, part: LabelPart = .all) -> some View {
        if part != .rest { mainLabels(record) }
        if part != .main { restLabels(record) }
    }

    private var drawerLabel: some View {
        Button("‹ DRAWER") { putBack() }.buttonStyle(LabelTape(size: 13, lean: -0.8, minimumHitHeight: 44)).accessibilityLabel("Done")
    }

    private var editLabel: some View {
        Button(editing ? "DONE" : "EDIT") {
            Feedback.button()
            withAnimation(.spring(duration: 0.4, bounce: 0.2)) { editing.toggle() }
        }
        .buttonStyle(LabelTape(tape: editing ? .green : .blue, size: 13, lean: 0.7, minimumHitHeight: 44))
        .accessibilityLabel(editing ? "Put the editing bench away" : "Edit this picture")
    }

    @ViewBuilder private func mainLabels(_ record: PhotoRecord) -> some View {
        drawerLabel
        if !record.isVideo { editLabel }
        let complete = saved[record.id] == PrintCache.key(record)
        Button(saving[record.id] == .finished ? "SAVING…" : complete ? "SAVED  ✓" : "SAVE TO PHOTOS") {
            save(record, as: .finished)
        }
        .buttonStyle(LabelTape(tape: .green, size: 15, lean: 0.6, minimumHitHeight: 44))
        .accessibilityLabel("Save to Photos")
        .accessibilityValue(saving[record.id] == .finished ? "Saving" : complete ? "Saved" : "")
        .disabled(complete || saving[record.id] != nil)
    }

    private func save(_ record: PhotoRecord, as kind: ScrapbookModel.CopyKind) {
        let id = record.id
        guard saving[id] == nil else { return }
        saveMessage = nil
        Task {
            let result = await model.saveToPhotos(record, plain: kind == .original)
            guard result == .saved else {
                if current == id && lifted { saveMessage = result.message }
                else { model.storageError = result.message }
                UIAccessibility.post(notification: .announcement, argument: result.message)
                return
            }
            if kind == .original { savedPlain.insert(id) } else { saved[id] = PrintCache.key(record) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let message = kind == .original ? "Original saved to Photos" : "Saved to Photos"
            UIAccessibility.post(notification: .announcement, argument: message)
            // An older export can finish after a swipe or another edit.
            guard !reduceMotion, current == id, kind == .finished,
                  let visible = self.record, PrintCache.key(visible) == saved[id] else { return }
            withAnimation(.spring(duration: 0.18, bounce: 0.2)) { hop = true } completion: {
                withAnimation(.spring(duration: 0.45, bounce: 0.55)) { hop = false }
            }
        }
    }

    @ViewBuilder private func restLabels(_ record: PhotoRecord) -> some View {
        starLabel(record)
        shareLabel(record)
        originalLabel(record)
    }

    private func shareLabel(_ record: PhotoRecord) -> some View {
        SinglePrintShareButton(record: record, model: model)
            .disabled(writing || pendingCaptions[record.id] != nil)
            .buttonStyle(LabelTape(size: 13, lean: -0.5, minimumHitHeight: 44))
            .accessibilityLabel(record.isVideo ? "Share video" : "Share")
    }

    @ViewBuilder private func starLabel(_ record: PhotoRecord) -> some View {
        Button(record.starred == true ? "UNSTAR" : "STAR") {
            let next = starredOnly && record.starred == true ? ScrapbookModel.nextAfterUnstarring(record.id, in: records) : nil
            Task {
                guard await model.setStar(record.id, to: record.starred != true), current == record.id else { return }
                if starredOnly && record.starred == true {
                    if let next { current = next } else { close() }
                }
            }
        }.buttonStyle(LabelTape(tape: .green, size: 13, minimumHitHeight: 44))
    }

    @ViewBuilder private func originalLabel(_ record: PhotoRecord) -> some View {
        // The picture as the phone saw it, with no look at all: so nothing is ever lost to a silly camera.
        if !record.isVideo {
            let complete = savedPlain.contains(record.id)
            Button(saving[record.id] == .original ? "SAVING…" : complete ? "SAVED  ✓" : "SAVE ORIGINAL") {
                save(record, as: .original)
            }
            .buttonStyle(LabelTape(size: 13, lean: 0.5, minimumHitHeight: 44))
            .accessibilityLabel("Save the original to Photos")
            .accessibilityValue(saving[record.id] == .original ? "Saving" : complete ? "Saved" : "")
            .disabled(complete || saving[record.id] != nil)
        }
    }

    @ViewBuilder private func secondLabels(_ record: PhotoRecord) -> some View {
        // A photo is written on and turned over by its own paper. Film has no white space, so a video keeps a label.
        if record.isVideo {
            Button("CAPTION") {
                draftCaption = record.caption ?? ""
                captionTarget = record.id
                videoCaption = true
            }
            .buttonStyle(LabelTape(tape: .blue, size: 13, lean: -0.6, minimumHitHeight: 44)).accessibilityLabel("Caption")
        }
        if flipped, let file = CameraRecipeFile(record) {
            ShareLink(item: file, preview: SharePreview("Original camera recipe and creator credit")) {
                Text("SHARE CAMERA")
            }
            .buttonStyle(LabelTape(tape: .blue, size: 13, lean: -0.5, minimumHitHeight: 44))
            .accessibilityLabel("Share original camera recipe")
            .accessibilityHint("Includes the camera settings and creator credit. Leaves out the photo.")
        } else if !record.isVideo {
            holdLabel(record)
        }
        Button("DELETE") { deleteTarget = record; confirmingDelete = true }.buttonStyle(LabelTape(tape: .red, size: 13, lean: 1, minimumHitHeight: 44)).accessibilityLabel("Delete")
            .disabled(saving[record.id] != nil)
            .padding(.leading, 30)
    }

    // Always there: hold it down to see the picture as the phone saw it, before any camera got at it.
    // (It used to come and go with whether anything had been changed, which only looked like a fault.)
    private func holdLabel(_ record: PhotoRecord) -> some View {
        Text("HOLD: ORIGINAL").modifier(Taped(size: 13, lean: 0.5))
            .opacity(comparing ? 0.7 : 1)
            .onLongPressGesture(minimumDuration: 600, pressing: { down in
                comparing = down
                if down { Task { await model.loadAsShot(for: record) } }
            }, perform: { })
            .accessibilityLabel("Show the original")
            .accessibilityValue(comparing ? "On" : "Off")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                comparing.toggle()
                if comparing { Task { await model.loadAsShot(for: record) } }
            }
    }

    private func pictureSize(_ record: PhotoRecord) -> CGSize? {
        guard let size = model.pictureSizes[record.id] else { return nil }
        let turned = (record.edits?.quarterTurns ?? 0) % 2 == 1
        return turned ? CGSize(width: size.height, height: size.width) : size
    }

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
            Task { await model.change(record.id) { $0.applyEdits(after, from: record) } }
        }
    }

    private func flip() {
        finishWriting()
        withAnimation(.spring(duration: 0.55, bounce: 0.25)) { flipped.toggle() }
        Feedback.print()
    }

    /// Deals the next print: this one slides off the way it was pushed and the next comes in behind it.
    private func step(_ offset: Int, width: CGFloat) {
        guard let index = records.firstIndex(where: { $0.id == current }), records.indices.contains(index + offset) else {
            // The end of the pile: it springs back.
            withAnimation(.spring(duration: 0.35, bounce: 0.5)) { drag = .zero }
            return
        }
        let start = current
        Feedback.print()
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
private struct Filmstrip: View {
    let model: ScrapbookModel
    let records: [PhotoRecord]
    @Binding var current: UUID

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(records) { record in
                        let chosen = record.id == current
                        PrintThumbnail(record: record, model: model) { thumbnail in
                            Button { current = record.id } label: {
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
                withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) }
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
    var tweak = Tweak()
    var pan = CGSize.zero
    var pinch: CGFloat = 1
    var twist = PrintTwist()
    var whole: CGImage?
    var window: CGRect?
    var strip: AnyView?
    @Binding var printSize: CGSize
    @State private var held: CGImage?

    var body: some View {
        let shown = image ?? held
        ZStack {
            PrintCard(record: record, image: shown, large: true, tweak: tweak, pan: pan, pinch: pinch, twist: twist, whole: whole, window: window, strip: strip, showsStar: true,
                      showsLookBadge: !comparing && !flipped && shown != nil)
                // The hidden back can be wider than the front in a narrow editor.
                .onGeometryChange(for: CGSize.self) { $0.size } action: { printSize = $0 }
                .opacity(flipped ? 0 : 1)
                .accessibilityHidden(flipped)
                .allowsHitTesting(!flipped)
            PrintBack(record: record, shape: shown.map { CGFloat($0.width) / CGFloat($0.height) } ?? 4 / 3)
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                .opacity(flipped ? 1 : 0)
                .accessibilityHidden(!flipped)
                .allowsHitTesting(flipped)
        }
        .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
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
                    Text(record.capturedAt.formatted(date: .abbreviated, time: .shortened).uppercased())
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
/// phone's own, only a thin line showing how far through it is.
private struct MoviePage: View {
    let record: PhotoRecord
    let thumbnail: CGImage?
    let model: ScrapbookModel
    let isCurrent: Bool
    @State private var player: AVPlayer?
    @State private var paused = false

    var body: some View {
        PrintCard(record: record, image: thumbnail, large: true)
            .overlay {
                // Exactly over the picture on the film: inside the sprocket edges, above the writing space.
                ZStack(alignment: .bottom) {
                    if let player {
                        FilmPlayer(player: player)
                        if paused {
                            Image(systemName: "play.fill")
                                .font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                                .padding(20).background(.black.opacity(0.45), in: Circle())
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { _ in
                            let length = player.currentItem?.duration.seconds ?? 0
                            let done = length.isFinite && length > 0 ? min(1, max(0, player.currentTime().seconds / length)) : 0
                            GeometryReader { bar in
                                Rectangle().fill(.white.opacity(0.85)).frame(width: bar.size.width * done)
                            }
                            .frame(height: 3).background(.black.opacity(0.35))
                        }
                        .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { toggle() }
                .padding(.horizontal, 14).padding(.top, 7).padding(.bottom, 44)
            }
            .accessibilityAction(named: paused ? "Play" : "Pause") { toggle() }
            .task(id: isCurrent) {
                guard isCurrent else { player?.pause(); return }
                if player == nil {
                    let url = await model.url(for: record)
                    guard !Task.isCancelled else { return }
                    let made = AVPlayer(url: url)
                    // Its end is its end: it stops there, wound back to the start, and waits to be played again.
                    made.actionAtItemEnd = .pause
                    player = made
                }
                guard let player else { return }
                if !paused { player.play() }
                for await _ in NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem).map({ _ in () }) {
                    paused = true
                    await player.seek(to: .zero)
                }
            }
            .onDisappear { player?.pause() }
    }

    private func toggle() {
        guard let player else { return }
        paused.toggle()
        if paused { player.pause() } else { player.play() }
    }
}

/// The moving picture alone, filling its frame.
private struct FilmPlayer: UIViewRepresentable {
    let player: AVPlayer

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isUserInteractionEnabled = false
        (view.layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}
