import SwiftUI

/// Keep the last position of each distinct ruler while comparing looks on
/// one print. Only the chosen look and its value go into the saved record.
struct LookChoices: Equatable {
    private var printID: UUID?
    private var initialLook: String?
    private var positions: [LookRuler: Double] = [:]

    /// An imported print may wear a look that isn't in this bag. Let the
    /// person return to it after trying another sample on the same print.
    func startingLook(on record: PhotoRecord) -> String? {
        printID == record.id ? initialLook : nil
    }

    func effect(for id: String, on record: PhotoRecord) -> Double {
        let ruler = LookRuler(id)
        if ruler == LookRuler(record.lookID) { return record.edits?.effect ?? 0 }
        return printID == record.id ? positions[ruler] ?? 0 : 0
    }

    /// Reset clears the ruler positions. Keep the look the print arrived
    /// with on the mat, even if this bag doesn't contain its camera.
    mutating func reset(_ record: inout PhotoRecord) {
        initialLook = startingLook(on: record) ?? record.lookID
        printID = record.id
        positions.removeAll()
        record.edits = record.initialFraming.isUntouched ? nil : record.initialFraming
        record.dateStampOn = record.captureDateStamp ?? record.dateStampOn
        record.lookID = record.cameraID
        record.finish = nil
        record.finishSeed = nil
    }

    mutating func select(_ id: String, on record: inout PhotoRecord) {
        if printID != record.id {
            positions.removeAll()
            printID = record.id
            initialLook = record.lookID
        }
        var edits = record.edits ?? Edits()
        positions[LookRuler(record.lookID)] = edits.effect
        edits.effect = effect(for: id, on: record)
        record.lookID = id
        record.edits = edits.isUntouched ? nil : edits
    }
}

/// The work bench for fixing a print, laid out on a cutting mat: every look at once as a sheet of test
/// prints, then rulers to slide for the light and the crop. Nothing here touches the original.
struct EditBench: View {
    let record: PhotoRecord
    let model: ScrapbookModel
    @Binding var tweak: Tweak
    @State private var draft = Edits()
    @State private var choices = LookChoices()

    private struct SampleSheet: Equatable {
        let key: String
        let choices: LookChoices
        let cameras: [CameraSpec]
    }

    private static let shapes: [(String, Double?)] = [("As shot", nil), ("Square", 1), ("4:3", 4.0 / 3), ("3:2", 1.5), ("16:9", 16.0 / 9)]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    heading("Print it as")
                    Spacer()
                    Button("Reset") {
                        draft = record.initialFraming
                        tweak = Tweak()
                        model.stopTrying()
                        Task { await model.change(record.id) { choices.reset(&$0) } }
                    }
                    .font(.custom("AvenirNext-Medium", size: 12)).foregroundStyle(.white.opacity(0.75)).underline()
                    .buttonStyle(.plain).accessibilityLabel("Undo all edits")
                    // Nothing to undo until something has been changed.
                    .opacity(record.canResetPrint ? 1 : 0)
                }
                // The same photo as each camera would have taken it, all on the mat at once. Pick one by eye.
                // Ten across on an upright iPad, where five would each be as big as a postcard.
                let available = ScrapbookModel.looks(for: record, choices: choices)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: Device.isPad && Device.padUpright ? 10 : 5), spacing: 8) {
                    ForEach(available) { camera in
                        let chosen = camera.id == record.lookID
                        let showGate = camera.fixedAspect != nil
                        Button {
                            guard !chosen else { return }
                            model.stopTrying()
                            Task {
                                await model.change(record.id) { print in
                                    choices.select(camera.id, on: &print)
                                }
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Color(white: showGate ? 0.09 : 0.8).aspectRatio(4 / 3, contentMode: .fit)
                                    .overlay {
                                        if let preview = model.lookPreviews[record.id]?[camera.id] {
                                            Image(decorative: preview, scale: 1).resizable()
                                                .aspectRatio(contentMode: showGate ? .fit : .fill)
                                                .id(preview).transition(.opacity)
                                        }
                                    }
                                    .clipped()
                                .padding(chosen ? 4 : 2.5).background(Color(red: 0.957, green: 0.941, blue: 0.902))
                                // The chosen one is picked up off the mat: more paper round it, nearer the eye, the rest dimmed.
                                .shadow(color: .black.opacity(chosen ? 0.55 : 0.4), radius: chosen ? 5 : 1.5, y: chosen ? 4 : 1)
                                .scaleEffect(chosen ? 1.06 : 1).rotationEffect(.degrees(chosen ? -2 : 0))
                                .opacity(chosen ? 1 : 0.8)
                                .animation(.spring(duration: 0.3, bounce: 0.35), value: chosen)
                                Text(camera.name.split(separator: " ").first.map(String.init) ?? camera.name)
                                    .font(.custom(chosen ? "AvenirNextCondensed-Bold" : "AvenirNextCondensed-DemiBold", size: 12)).tracking(0.5)
                                    .foregroundStyle(chosen ? Color(red: 0.91, green: 0.78, blue: 0.29) : .white.opacity(0.75)).lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Look: \(camera.name)")
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                    // Each camera still to be found has a place waiting for its look: an empty corner mount.
                    ForEach(CameraCatalog.included.filter { !available.contains($0) }) { _ in
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 2)
                                .strokeBorder(.white.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .aspectRatio(4 / 3, contentMode: .fit)
                                .overlay { Text("?").font(.custom("AvenirNextCondensed-Bold", size: 15)).foregroundStyle(.white.opacity(0.35)) }
                                .padding(2.5)
                            Text("to find").font(.custom("AvenirNextCondensed-DemiBold", size: 12)).tracking(0.5)
                                .foregroundStyle(.white.opacity(0.35)).lineLimit(1)
                        }
                        .accessibilityElement().accessibilityLabel("A look still to find")
                    }
                }
                .task(id: SampleSheet(key: PrintCache.key(record), choices: choices, cameras: available)) {
                    await model.loadLookPreviews(for: record, choices: choices)
                }
                // What the chosen camera does to a picture, in a line, since ten small pictures cannot all say it.
                if let camera = available.first(where: { $0.id == record.lookID }) {
                    Text("\(camera.name), \(camera.era): \(camera.trait)")
                        .font(.custom("AvenirNext-Medium", size: 12)).foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, -4)
                        .id(camera.id).transition(.opacity)
                }

                HStack(alignment: .firstTextBaseline) {
                    heading("Light")
                    Spacer()
                    Text("‹  slide  ›").font(.custom("AvenirNext-Medium", size: 11)).foregroundStyle(.white.opacity(0.65)).accessibilityHidden(true)
                }
                LightRulers(edits: $draft, lookID: record.lookID,
                            changed: { model.tryOut(record.id, edits: draft) }, commit: commit)

                HStack {
                    heading("Paper")
                    Spacer()
                    if record.appliedSpec.hasDateStamp {
                        Button {
                            Task { await model.change(record.id) { $0.dateStampOn.toggle() } }
                        } label: {
                            Label(record.dateStampOn ? "Date stamp on" : "Date stamp off", systemImage: "calendar")
                                .font(.custom("AvenirNext-DemiBold", size: 13))
                                .foregroundStyle(record.dateStampOn ? Color(red: 1, green: 0.75, blue: 0.39) : .white)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(record.dateStampOn ? "Hide date stamp" : "Show date stamp")
                    }
                }
                // The same camera's print, cut, kept or stuck another way.
                HStack(spacing: 8) {
                    ForEach(Paper.Finish.allCases) { finish in
                        let chosen = (record.finish ?? "fresh") == finish.rawValue
                        let paper = Paper.stock(for: record.lookID, finish: finish)
                        Button {
                            // Pressed again, the same paper is handled differently: another fold, another ring.
                            let seed = UInt8.random(in: 0...255)
                            Task { await model.change(record.id) { $0.finish = finish == .fresh ? nil : finish.rawValue; $0.finishSeed = finish == .fresh ? nil : seed } }
                        } label: {
                            VStack(spacing: 5) {
                                // A scrap of the stock itself, with a grey patch where the picture goes.
                                Color(white: finish == .black ? 0.55 : 0.62)
                                    .padding(.horizontal, min(paper.side, 9) * 0.6).padding(.top, min(paper.top, 9) * 0.6).padding(.bottom, 7)
                                    .background(PaperSheet(paper: paper, seed: 3))
                                    .overlay { if paper.worn > 0.5 { PaperWear(paper: paper, seed: 9).clipShape(PaperEdge(paper: paper, seed: 3)) } }
                                    .overlay(alignment: .top) { if paper.taped { MaskingTape(seed: 2, large: false).scaleEffect(0.7).offset(y: -5) } }
                                    .frame(height: 32)
                                    .shadow(color: .black.opacity(chosen ? 0.55 : 0.35), radius: chosen ? 4 : 1.5, y: chosen ? 3 : 1)
                                    .scaleEffect(chosen ? 1.06 : 1).rotationEffect(.degrees(chosen ? -2 : 0))
                                    .opacity(chosen ? 1 : 0.8)
                                    .animation(.spring(duration: 0.3, bounce: 0.35), value: chosen)
                                Text(finish.name)
                                    .font(.custom(chosen ? "AvenirNextCondensed-Bold" : "AvenirNextCondensed-DemiBold", size: 12)).tracking(0.5)
                                    .foregroundStyle(chosen ? Color(red: 0.91, green: 0.78, blue: 0.29) : .white.opacity(0.75))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Paper: \(finish.name)")
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }

                HStack(alignment: .firstTextBaseline) {
                    heading("Shape")
                    Spacer()
                    if let size = model.pictureSizes[record.id], record.appliedSpec.fixedAspect != nil {
                        let full = fullFrame(for: size)
                        let selected = draft == full
                        Button {
                            draft = full
                            commit()
                        } label: {
                            Label("Full frame", systemImage: selected ? "checkmark" : "arrow.up.left.and.arrow.down.right")
                                .font(.custom("AvenirNext-DemiBold", size: 12))
                                .foregroundStyle(selected ? Color(red: 0.91, green: 0.78, blue: 0.29) : .white)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityHint("Show the whole original with this camera’s colours.")
                    } else {
                        Text("Pinch, drag or twist the picture").font(.custom("AvenirNext-Medium", size: 11)).foregroundStyle(.white.opacity(0.65))
                    }
                }
                HStack(spacing: 8) {
                    Button {
                        draft.turn(originalSize: model.pictureSizes[record.id])
                        commit()
                    } label: {
                        Image(systemName: "rotate.right").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 34, height: 34).background(.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Turn")
                    .accessibilityHint("Turn clockwise 90 degrees, or twist the picture with two fingers.")
                    ForEach(Self.shapes, id: \.0) { name, shape in
                        let gate = record.appliedSpec.fixedAspect
                        let restored = restoredFrame
                        let chosen = shape == nil ? draft == restored : draft.aspect == shape && draft != restored
                        let title = shape == nil && gate != nil ? "Camera" : name
                        Button {
                            if let shape { draft.aspect = shape } else { draft = restored }
                            commit()
                        } label: {
                            VStack(spacing: 3) {
                                // A little outline of the paper in that shape.
                                RoundedRectangle(cornerRadius: 1.5)
                                    .stroke(.white.opacity(chosen ? 1 : 0.55), lineWidth: chosen ? 2 : 1.2)
                                    .aspectRatio(shape ?? restored.aspect ?? gate ?? 1.25, contentMode: .fit)
                                    .frame(width: 30, height: 20)
                                Text(title).font(.custom("AvenirNextCondensed-DemiBold", size: 11)).foregroundStyle(.white.opacity(chosen ? 1 : 0.7))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Shape: \(title)").accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
        }
        // Where everything fits, the bench stays put under the finger.
        .scrollBounceBehavior(.basedOnSize)
        .background {
            // A cutting mat: deep green, ruled in a fine grid.
            ZStack {
                Color(red: 0.07, green: 0.27, blue: 0.22)
                Canvas { context, size in
                    var x: CGFloat = 0, column = 0
                    while x < size.width {
                        context.fill(Path(CGRect(x: x, y: 0, width: 0.7, height: size.height)), with: .color(.white.opacity(column % 5 == 0 ? 0.09 : 0.04)))
                        x += 14; column += 1
                    }
                    var y: CGFloat = 0, row = 0
                    while y < size.height {
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.7)), with: .color(.white.opacity(row % 5 == 0 ? 0.09 : 0.04)))
                        y += 14; row += 1
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
        }
        .onAppear { draft = record.edits ?? Edits() }
        .onChange(of: record.id) { _, _ in
            draft = record.edits ?? Edits()
            choices = LookChoices()
        }
        // The crop can also be changed with the fingers on the print itself.
        .onChange(of: record.edits) { _, edits in draft = edits ?? Edits() }
    }

    private var restoredFrame: Edits {
        var frame = draft
        frame.restoreFrame(aspect: record.lookID == record.cameraID ? record.captureAspect : nil)
        return frame
    }

    private func fullFrame(for size: CGSize) -> Edits {
        var full = draft
        full.showFullFrame(of: size)
        return full
    }

    private func heading(_ text: String) -> some View {
        Text(text).textCase(.uppercase)
            .font(.custom("AvenirNextCondensed-Heavy", size: 13)).tracking(3)
            .foregroundStyle(Color(red: 1.0, green: 0.86, blue: 0.45))
            .accessibilityAddTraits(.isHeader)
    }

    private func commit() {
        let edits = draft
        Task { await model.change(record.id) { $0.applyEdits(edits, from: record) } }
    }
}

/// Keep the controls, direction and detents identical in the bag and on a print.
struct LightRulers: View {
    @Binding var edits: Edits
    let lookID: String
    let changed: () -> Void
    var commit: () -> Void = {}

    var body: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 8) {
            GridRow {
                ruler("Brightness", $edits.brightness, ("darker", "brighter"))
                ruler("Punch", $edits.contrast, ("softer", "punchier"))
            }
            GridRow {
                ruler("Shadows", $edits.shadows, ("deeper", "lighter"))
                ruler("Highlights", $edits.highlights, ("softer", "brighter"))
            }
            GridRow {
                ruler("Warmth", $edits.warmth, ("cooler", "warmer"))
                let control = PackCamera(rawValue: lookID)?.lookControl
                ruler(control?.name ?? "Look", $edits.effect, control?.ends ?? ("less", "more"))
            }
        }
    }

    private func ruler(_ name: String, _ value: Binding<Double>, _ ends: (String, String)) -> some View {
        RulerDial(name: name, value: value, ends: ends, changed: changed, commit: commit)
    }
}

/// A ruler you slide under a fixed needle, like the scale on an enlarger. Tap twice to put it back to rest.
struct RulerDial: View {
    let name: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -1...1
    var resting = 0.0
    /// What sliding each way gives, in a word: shown beside the amount once the ruler has been moved.
    var ends = ("less", "more")
    /// Only the first ruler says how it works; the rest look the same and need not repeat it.
    var hint = false
    var changed: () -> Void = {}
    var commit: () -> Void = {}
    @State private var start: Double?
    /// Whether the push under way set off sideways. Nil between pushes.
    @State private var sideways: Bool?
    /// The long mark last passed under the needle, so each one is felt once as it goes by.
    @State private var lastMark = 0

    private var span: Double { range.upperBound - range.lowerBound }
    /// Which of the eight long marks a value lies nearest.
    private func mark(_ value: Double) -> Int { Int(((value - range.lowerBound) / span * 8).rounded()) }
    private var readout: String {
        let amount = Int(((value - resting) / span * 200).rounded())
        return amount == 0 ? "0" : amount > 0 ? "+\(amount)" : "\(amount)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(name).font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(.white.opacity(0.9)).lineLimit(1).fixedSize()
                Text(value == resting ? "as taken" : "\(readout) \(value > resting ? ends.1 : ends.0)").font(.custom("AvenirNext-Bold", size: 12))
                    .foregroundStyle(value == resting ? .white.opacity(0.7) : Color(red: 0.91, green: 0.78, blue: 0.29))
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if hint { Text("‹  slide  ›").font(.custom("AvenirNext-Medium", size: 11)).foregroundStyle(.white.opacity(0.65)) }
            }
            GeometryReader { geometry in
                let perPoint = span / (geometry.size.width * 1.3)
                Canvas { context, size in
                    let marks = 40
                    for mark in 0...marks {
                        let at = range.lowerBound + Double(mark) / Double(marks) * span
                        let x = size.width / 2 + (at - value) / perPoint
                        guard x >= 0, x <= size.width else { continue }
                        let major = mark % 5 == 0
                        let near = 1 - abs(x - size.width / 2) / (size.width / 2)
                        context.fill(Path(CGRect(x: x - 0.75, y: major ? 5 : 11, width: 1.5, height: major ? 17 : 11)),
                                     with: .color(.white.opacity((0.2 + 0.65 * near) * (major ? 1 : 0.55))))
                    }
                    let needle = Color(red: 0.91, green: 0.78, blue: 0.29)
                    context.fill(Path(roundedRect: CGRect(x: size.width / 2 - 1.5, y: 4, width: 3, height: size.height - 4), cornerRadius: 1.5), with: .color(needle))
                    context.fill(Path(ellipseIn: CGRect(x: size.width / 2 - 5, y: 0, width: 10, height: 10)), with: .color(needle))
                }
                // A 44-point touch area without pushing the next ruler off the screen.
                .contentShape(Rectangle().inset(by: -8))
                .gesture(DragGesture(minimumDistance: 8)
                    .onChanged { drag in
                        // Only a sideways push moves the ruler. One that sets off up or down is somebody
                        // scrolling past, and is left alone for the whole of that push.
                        if sideways == nil { sideways = abs(drag.translation.width) > abs(drag.translation.height) }
                        guard sideways == true else { return }
                        if start == nil { start = value; lastMark = mark(value) }
                        var next = min(range.upperBound, max(range.lowerBound, (start ?? value) - drag.translation.width * perPoint))
                        // The ruler catches at rest, as a detent would, so zero is easy to find again.
                        if abs(next - resting) < span * 0.012 { next = resting }
                        let passed = mark(next)
                        if passed != lastMark {
                            lastMark = passed
                            // Each long mark is a faint tick under the finger; rest is a firmer one.
                            if next == resting { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.9) }
                            else { UISelectionFeedbackGenerator().selectionChanged() }
                        } else if next == resting, value != resting {
                            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.9)
                        }
                        guard next != value else { return }
                        value = next
                        changed()
                    }
                    .onEnded { _ in
                        let moved = sideways == true
                        sideways = nil
                        start = nil
                        if moved { commit() }
                    })
                .onTapGesture(count: 2) {
                    value = resting
                    changed()
                    commit()
                }
            }
            .frame(height: 28)
        }
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(value == resting ? "As taken" : "\(readout) \(value > resting ? ends.1 : ends.0)")
        .accessibilityHint("Decrease for \(ends.0), increase for \(ends.1).")
        .accessibilityAdjustableAction { direction in
            let step = span / 20
            value = min(range.upperBound, max(range.lowerBound, value + (direction == .increment ? step : -step)))
            changed()
            commit()
        }
    }
}
