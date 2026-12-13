import SwiftUI

/// The work bench for fixing a print, laid out on a cutting mat: every look at once as a sheet of test
/// prints, then rulers to slide for the light and the crop. Nothing here touches the original.
struct EditBench: View {
    let record: PhotoRecord
    let model: ScrapbookModel
    @Binding var tweak: Tweak
    @State private var draft = Edits()

    private static let shapes: [(String, Double?)] = [("As shot", nil), ("Square", 1), ("4:3", 4.0 / 3), ("3:2", 1.5), ("16:9", 16.0 / 9)]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    heading("Print it as")
                    Spacer()
                    Button("Reset") {
                        draft = Edits()
                        tweak = Tweak()
                        model.stopTrying()
                        Task { await model.change(record.id) { $0.edits = nil; $0.lookID = $0.cameraID; $0.finish = nil; $0.finishSeed = nil } }
                    }
                    .font(.custom("AvenirNext-Medium", size: 12)).foregroundStyle(.white.opacity(0.75)).underline()
                    .buttonStyle(.plain).accessibilityLabel("Undo all edits")
                    // Nothing to undo until something has been changed.
                    .opacity(record.edits != nil || record.lookID != record.cameraID || record.finish != nil ? 1 : 0)
                }
                // The same photo as each camera would have taken it, all on the mat at once. Pick one by eye.
                // Ten across on an upright iPad, where five would each be as big as a postcard.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: Device.isPad && Device.padUpright ? 10 : 5), spacing: 8) {
                    ForEach(ScrapbookModel.looks(for: record)) { camera in
                        let chosen = camera.id == record.lookID
                        Button {
                            Task { await model.change(record.id) { $0.lookID = camera.id } }
                        } label: {
                            VStack(spacing: 3) {
                                Color(white: 0.8).aspectRatio(4 / 3, contentMode: .fit)
                                    .overlay {
                                        if let preview = model.lookPreviews[record.id]?[camera.id] {
                                            Image(decorative: preview, scale: 1).resizable().scaledToFill()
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
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Look: \(camera.name)")
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                    // Each camera still to be found has a place waiting for its look: an empty corner mount.
                    ForEach(0..<(CameraCatalog.all.count - ScrapbookModel.looks(for: record).count), id: \.self) { _ in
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
                .task(id: "\(record.id) \(String(describing: record.edits))") { await model.loadLookPreviews(for: record) }
                // What the chosen camera does to a picture, in a line, since ten small pictures cannot all say it.
                if let camera = CameraCatalog.all.first(where: { $0.id == record.lookID }) {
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
                // Two by two, so that the whole bench is in view at once and nothing has to be scrolled to:
                // scrolling past four full-width rulers kept catching one of them instead.
                Grid(horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        ruler("Brightness", \.brightness, ends: ("darker", "brighter"))
                        ruler("Punch", \.contrast, ends: ("softer", "punchier"))
                    }
                    GridRow {
                        ruler("Warmth", \.warmth, ends: ("cooler", "warmer"))
                        ruler("Look", \.effect, ends: ("less", "more"))
                    }
                }

                heading("Paper")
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
                    Text("or pinch and drag the picture").font(.custom("AvenirNext-Medium", size: 11)).foregroundStyle(.white.opacity(0.65))
                }
                HStack(spacing: 8) {
                    Button {
                        draft.quarterTurns = (draft.quarterTurns + 1) % 4
                        commit()
                    } label: {
                        Image(systemName: "rotate.right").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 34, height: 34).background(.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Turn")
                    ForEach(Self.shapes, id: \.0) { name, shape in
                        let chosen = draft.aspect == shape
                        Button { draft.aspect = shape; commit() } label: {
                            VStack(spacing: 3) {
                                // A little outline of the paper in that shape.
                                RoundedRectangle(cornerRadius: 1.5)
                                    .stroke(.white.opacity(chosen ? 1 : 0.55), lineWidth: chosen ? 2 : 1.2)
                                    .aspectRatio(shape ?? 1.25, contentMode: .fit)
                                    .frame(width: 30, height: 20)
                                Text(name).font(.custom("AvenirNextCondensed-DemiBold", size: 11)).foregroundStyle(.white.opacity(chosen ? 1 : 0.7))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Shape: \(name)").accessibilityAddTraits(chosen ? .isSelected : [])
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
        .onChange(of: record.id) { _, _ in draft = record.edits ?? Edits() }
        // The crop can also be changed with the fingers on the print itself.
        .onChange(of: record.edits) { _, edits in draft = edits ?? Edits() }
    }

    private func heading(_ text: String) -> some View {
        Text(text).textCase(.uppercase)
            .font(.custom("AvenirNextCondensed-Heavy", size: 13)).tracking(3)
            .foregroundStyle(Color(red: 1.0, green: 0.86, blue: 0.45))
            .accessibilityAddTraits(.isHeader)
    }

    private func ruler(_ name: String, _ value: WritableKeyPath<Edits, Double>, range: ClosedRange<Double> = -1...1, resting: Double = 0,
                       ends: (String, String), hint: Bool = false) -> some View {
        RulerDial(name: name, value: Binding(get: { draft[keyPath: value] }, set: { draft[keyPath: value] = $0 }), range: range, resting: resting, ends: ends, hint: hint,
                  changed: {
                      // The real print, redrawn under the finger.
                      model.tryOut(record.id, edits: draft)
                  }, commit: commit)
    }

    private func commit() {
        let edits = draft
        Task { await model.change(record.id) { $0.applyEdits(edits, from: record.edits) } }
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
    var commit: () -> Void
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
                .contentShape(Rectangle())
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
        .accessibilityValue(readout)
        .accessibilityAdjustableAction { direction in
            let step = span / 20
            value = min(range.upperBound, max(range.lowerBound, value + (direction == .increment ? step : -step)))
            changed()
            commit()
        }
    }
}
