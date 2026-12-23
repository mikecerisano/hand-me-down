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

/// VoiceOver moves a ruler one small step at a time. Steps close together are one change: saved once, and
/// undone once. Each kind of change waits under its own name.
@MainActor @Observable final class NudgePause {
    private let wait: Duration
    private var held: (name: String, work: @MainActor () -> Void)?
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// True while a step has been shown but not yet saved.
    var waiting: Bool { held != nil }

    init(wait: Duration = .milliseconds(1200)) { self.wait = wait }

    /// Takes the place of an earlier step under the same name, which `work` must already include.
    func later(_ name: String, _ work: @escaping @MainActor () -> Void) {
        if held?.name != name { flush() }
        held = (name, work)
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            flush()
        }
    }

    /// Makes the waiting change at once.
    func flush() {
        let waiting = held
        drop()
        waiting?.work()
    }

    func drop() {
        timer?.cancel()
        timer = nil
        held = nil
    }

    /// A finished change is about to be made under this name, and has any waiting steps in it.
    func overtaken(by name: String) {
        if held?.name == name { drop() } else { flush() }
    }
}

/// The work bench for fixing a print, laid out on a cutting mat: every look at once as a sheet of test
/// prints, then rulers to slide for the light, the paper, and the shape. Where there is not room for all of
/// it, one side of the mat shows at a time. Nothing here touches the original.
struct EditBench: View {
    let record: PhotoRecord
    let model: ScrapbookModel
    let plan: BenchPlan
    @Binding var tab: BenchTab
    /// While the pen is out, or fingers are on the picture, nothing can be taken back.
    var busy = false
    /// The viewer's, so that it can finish a waiting step before it saves the print.
    let pause: NudgePause
    @State private var draft = Edits()
    @State private var choices = LookChoices()
    @Environment(\.dynamicTypeSize) private var textSize
    private var large: Bool { textSize >= .xxLarge }

    private struct SampleSheet: Equatable {
        let key: String
        let choices: LookChoices
        let cameras: [CameraSpec]
        let out: Bool
    }

    /// The same photo as each camera would have taken it.
    private var cameras: [CameraSpec] { ScrapbookModel.looks(for: record, choices: choices) }
    /// The test prints put away, which leaves the rest of the mat much shorter. The line under them still says which it is.
    @AppStorage("looksTucked") private var looksTucked = false
    private var looksOut: Bool { plan.tabbed || !looksTucked }

    var body: some View {
        Group {
            if plan.tabbed { tabbed } else { whole }
        }
        .task(id: SampleSheet(key: PrintCache.key(record), choices: choices, cameras: cameras, out: looksOut)) {
            guard looksOut else { return }
            await model.loadLookPreviews(for: record, choices: choices)
        }
        .onAppear { draft = record.edits ?? Edits() }
        .onChange(of: record.id) { _, _ in
            pause.flush()
            draft = record.edits ?? Edits()
            choices = LookChoices()
        }
        // The crop can also be changed with the fingers on the print itself.
        .onChange(of: record.edits) { _, edits in
            pause.flush()
            draft = edits ?? Edits()
        }
        .onDisappear { pause.flush() }
    }

    // MARK: Everything out at once

    private var whole: some View {
        let count = cameras.count
        let across = BenchPlan.across(count, wide: !plan.beside)
        // Smaller test prints before anything has to scroll.
        return ViewThatFits(in: .vertical) {
            wholeContent(across: across)
            wholeContent(across: across + 1)
            ScrollView(showsIndicators: false) { wholeContent(across: across) }
                .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: plan.beside ? CGFloat.infinity : nil, alignment: .top)
        .background(CuttingMat())
    }

    private func wholeContent(across: Int) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 0) {
                looksLabel
                Spacer(minLength: 0)
                resetLabel()
                UndoLabels(record: record, model: model, busy: busy) { pause.flush() }
            }
            // Room for a finger without pushing the test prints down the mat.
            .padding(.vertical, -9)
            if looksOut { looks(across: across) }
            trait
            HStack(alignment: .firstTextBaseline) {
                heading("Light")
                Spacer()
                slideHint
            }
            rulers(columns: 2)
            HStack {
                heading("Paper")
                Spacer()
                dateStampLabel
            }
            .frame(minHeight: 30)
            .padding(.vertical, record.appliedSpec.hasDateStamp ? -7 : 0)
            PaperRow(record: record, model: model)
            if !plan.shapeUnderPrint {
                ShapeControls(record: record, model: model, title: true)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    // MARK: One side at a time

    private var tabbed: some View {
        VStack(spacing: 0) {
            // Along the bottom, so the tabs are part of the mat.
            HStack(alignment: .bottom, spacing: 0) {
                BenchTabs(tab: $tab)
                UndoLabels(record: record, model: model, busy: busy) { pause.flush() }
            }
            .frame(minHeight: BenchPlan.tabRow, alignment: .bottom)
            ViewThatFits(in: .vertical) {
                side(squeeze: 0)
                side(squeeze: 1)
                side(squeeze: 2)
                // Large words, or a great many looks. The bar down the side says there is more.
                ScrollView { side(squeeze: large ? 0 : 1) }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicatorsFlash(onAppear: true)
                    .environment(\.colorScheme, .dark)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(CuttingMat())
        }
    }

    /// The side of the mat that is up. The more it is squeezed, the smaller the test prints, and the rulers go
    /// two to a row. Large words always have a row to themselves.
    private func side(squeeze: Int) -> some View {
        let ownRows = large || squeeze == 0
        return VStack(alignment: .leading, spacing: BenchPlan.sideGap) {
            // A ruler to a row needs all the height there is, so there Reset sits in the corner.
            if tab != .light || large || !ownRows { sideHeader }
            switch tab {
            case .look: looks(across: (plan.oneRow && !plan.beside ? 10 : 5) + squeeze)
            case .light:
                if ownRows, !large {
                    rulers(columns: 1).overlay(alignment: .topTrailing) { corner }
                } else {
                    rulers(columns: ownRows ? 1 : 2)
                }
            case .paper: PaperRow(record: record, model: model, roomy: true)
            case .shape: ShapeControls(record: record, model: model, levels: true, pause: pause)
            }
        }
        .padding(.horizontal, BenchPlan.matSide).padding(.vertical, BenchPlan.matEdge)
    }

    private var sideHeader: some View {
        HStack(spacing: 8) {
            switch tab {
            case .look: trait
            case .light: slideHint
            case .paper: dateStampLabel
            case .shape: EmptyView()
            }
            Spacer(minLength: 0)
            // Its 44 points reach past the line it sits on, so the mat does not shift when it appears.
            resetLabel().padding(.vertical, -5)
        }
        .frame(minHeight: BenchPlan.sideHeader)
    }

    /// Level with the first ruler's name.
    @ViewBuilder private var corner: some View {
        // Its 44 points reach up to the top of the mat and no further, where the tabs begin.
        if record.canResetPrint { resetLabel(raised: 3).offset(y: -BenchPlan.matEdge) } else { slideHint.padding(.top, 2) }
    }

    // MARK: What is on it

    @ViewBuilder private func resetLabel(raised: CGFloat = 0) -> some View {
        // Nothing to undo until something has been changed.
        if record.canResetPrint {
            Button {
                pause.drop()
                draft = record.initialFraming
                model.stopTrying()
                Task { await model.change(record.id, as: "reset") { choices.reset(&$0) } }
            } label: {
                Text("Reset").font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(.white.opacity(0.8)).underline()
                    .lineLimit(1).fixedSize().offset(y: -raised)
                    .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Undo all edits").accessibilityInputLabels(["Reset", "Undo all edits"])
            .disabled(busy)
        }
    }

    private var slideHint: some View {
        Text("‹  slide  ›").font(.custom("AvenirNext-Medium", size: 11)).foregroundStyle(.white.opacity(0.65)).accessibilityHidden(true)
    }

    /// What the chosen camera does to a picture, in a line, since small pictures cannot all say it.
    @ViewBuilder private var trait: some View {
        if let camera = cameras.first(where: { $0.id == record.lookID }) {
            Text("\(camera.name), \(camera.era): \(camera.trait)")
                .font(.custom("AvenirNext-Medium", size: 12)).foregroundStyle(.white.opacity(0.8))
                .lineLimit(plan.beside && !plan.tabbed ? 1 : 2).minimumScaleFactor(0.75)
                .id(camera.id).transition(.opacity)
        }
    }

    private var looksLabel: some View {
        Button { withAnimation(.snappy) { looksTucked.toggle() } } label: {
            HStack(spacing: 8) {
                heading("Print it as")
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(Color(red: 1.0, green: 0.86, blue: 0.45))
                    .rotationEffect(.degrees(looksTucked ? -90 : 0))
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Print it as")
        .accessibilityValue(looksTucked ? "Hidden" : "Shown")
        .accessibilityHint(looksTucked ? "Shows the looks" : "Hides the looks")
    }

    private func looks(across: Int) -> some View {
        SheetLayout(columns: across, spacing: 8) {
            ForEach(cameras) { look($0) }
        }
    }

    private func look(_ camera: CameraSpec) -> some View {
        let chosen = camera.id == record.lookID
        return Button {
            guard !chosen else { return }
            pause.flush()
            model.stopTrying()
            Task {
                await model.change(record.id, as: "look") { print in
                    choices.select(camera.id, on: &print)
                }
            }
        } label: {
            LookSample(camera: camera, preview: model.lookPreviews[record.id]?[camera.id], chosen: chosen)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Look: \(camera.name)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func rulers(columns: Int) -> some View {
        LightRulers(edits: $draft, lookID: record.lookID, columns: columns,
                    changed: { model.tryOut(record.id, edits: draft) }, commit: commit,
                    stepped: { pause.later("light", lightChange()) })
    }

    @ViewBuilder private var dateStampLabel: some View {
        if record.appliedSpec.hasDateStamp {
            Button {
                Task { await model.change(record.id, as: "date stamp") { $0.dateStampOn.toggle() } }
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

    private func heading(_ text: String) -> some View { BenchHeading(text: text) }

    private func commit() {
        pause.overtaken(by: "light")
        lightChange()()
    }

    /// Holds the print and the light as they are now, so that waiting cannot put them on another print.
    private func lightChange() -> @MainActor () -> Void {
        let edits = draft, record = record, model = model
        return { Task { await model.change(record.id, as: "light") { $0.applyEdits(edits, from: record) } } }
    }
}

struct BenchHeading: View {
    let text: String
    var body: some View {
        Text(text).textCase(.uppercase)
            .font(.custom("AvenirNextCondensed-Heavy", size: 13)).tracking(3)
            .foregroundStyle(Color(red: 1.0, green: 0.86, blue: 0.45))
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Back a step, and forward again.
private struct UndoLabels: View {
    let record: PhotoRecord
    let model: ScrapbookModel
    let busy: Bool
    /// Finishes anything still waiting to be saved, so that is what gets undone.
    let settle: () -> Void

    var body: some View {
        let history = model.histories[record.id]
        HStack(spacing: 0) {
            arrow("arrow.uturn.backward", "Undo", history?.toUndo) { await model.undo(record.id) }
                .keyboardShortcut("z", modifiers: .command)
            arrow("arrow.uturn.forward", "Redo", history?.toRedo) { await model.redo(record.id) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
    }

    private func arrow(_ icon: String, _ word: String, _ step: String?, _ act: @escaping @MainActor () async -> Void) -> some View {
        Button {
            settle()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { await act() }
        } label: {
            Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                .opacity(step == nil ? 0.28 : 1)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(step == nil || busy)
        .accessibilityLabel(word)
        .accessibilityValue(step ?? "")
    }
}

/// Equal columns, filled a row at a time. All of it is measured, so that what does not fit is known.
struct SheetLayout: Layout {
    var columns: Int
    var spacing: CGFloat

    private func measure(_ width: CGFloat, _ subviews: Subviews) -> (cell: CGFloat, rows: [CGFloat]) {
        let columns = max(1, columns)
        let cell = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let rows = stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0
        }
        return (cell, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        guard width.isFinite else { return CGSize(width: 300, height: 0) }
        let rows = measure(width, subviews).rows
        return CGSize(width: width, height: rows.reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (cell, rows) = measure(bounds.width, subviews)
        var y = bounds.minY
        for (row, height) in rows.enumerated() {
            for column in 0..<max(1, columns) {
                let index = row * max(1, columns) + column
                guard index < subviews.count else { break }
                subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (cell + spacing), y: y),
                                      proposal: ProposedViewSize(width: cell, height: height))
            }
            y += height + spacing
        }
    }
}

struct LookSample: View {
    let camera: CameraSpec
    let preview: CGImage?
    let chosen: Bool

    var body: some View {
        let showGate = camera.fixedAspect != nil
        VStack(spacing: 3) {
            Color(white: showGate ? 0.09 : 0.8).aspectRatio(4 / 3, contentMode: .fit)
                .overlay {
                    if let preview {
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
                .minimumScaleFactor(0.6)
        }
        .contentShape(Rectangle())
    }
}

/// The same camera's print, cut, kept or stuck another way.
private struct PaperRow: View {
    let record: PhotoRecord
    let model: ScrapbookModel
    var roomy = false

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Paper.Finish.allCases) { scrap($0) }
        }
        .padding(.top, roomy ? 10 : 0)
    }

    private func scrap(_ finish: Paper.Finish) -> some View {
        let chosen = (record.finish ?? "fresh") == finish.rawValue
        let paper = Paper.stock(for: record.lookID, finish: finish)
        return Button {
            // Pressed again, the same paper is handled differently: another fold, another ring.
            let seed = UInt8.random(in: 0...255)
            Task {
                await model.change(record.id, as: "paper") {
                    $0.finish = finish == .fresh ? nil : finish.rawValue
                    $0.finishSeed = finish == .fresh ? nil : seed
                }
            }
        } label: {
            VStack(spacing: 5) {
                // A scrap of the stock itself, with a grey patch where the picture goes.
                Color(white: finish == .black ? 0.55 : 0.62)
                    .padding(.horizontal, min(paper.side, 9) * 0.6).padding(.top, min(paper.top, 9) * 0.6).padding(.bottom, 7)
                    .background(PaperSheet(paper: paper, seed: 3))
                    .overlay { if paper.worn > 0.5 { PaperWear(paper: paper, seed: 9).clipShape(PaperEdge(paper: paper, seed: 3)) } }
                    .overlay(alignment: .top) { if paper.taped { MaskingTape(seed: 2, large: false).scaleEffect(0.7).offset(y: -5) } }
                    .frame(height: roomy ? 58 : 32)
                    .shadow(color: .black.opacity(chosen ? 0.55 : 0.35), radius: chosen ? 4 : 1.5, y: chosen ? 3 : 1)
                    .scaleEffect(chosen ? 1.06 : 1).rotationEffect(.degrees(chosen ? -2 : 0))
                    .opacity(chosen ? 1 : 0.8)
                    .animation(.spring(duration: 0.3, bounce: 0.35), value: chosen)
                Text(finish.name)
                    .font(.custom(chosen ? "AvenirNextCondensed-Bold" : "AvenirNextCondensed-DemiBold", size: 12)).tracking(0.5)
                    .foregroundStyle(chosen ? Color(red: 0.91, green: 0.78, blue: 0.29) : .white.opacity(0.75))
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Paper: \(finish.name)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The turn and the shape of the print. On the bench it has a line saying what else can be done; in its own
/// mat under the print it is one row with that line beneath.
struct ShapeControls: View {
    let record: PhotoRecord
    let model: ScrapbookModel
    var title = false
    /// One row, and a line under it saying what the fingers can do.
    var row = false
    /// A ruler to level by, where the picture may be too small to twist.
    var levels = false
    /// Where spoken steps of that ruler wait to become one change.
    var pause: NudgePause?
    @State private var draft = Edits()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let shapes: [(name: String, upright: String, shape: Double?)] = [
        ("As shot", "As shot", nil), ("Square", "Square", 1), ("4:3", "3:4", 4.0 / 3), ("3:2", "2:3", 1.5), ("16:9", "9:16", 16.0 / 9)
    ]

    /// Whether this camera trims its pictures, so that the whole of one can be asked for.
    static func offersFullFrame(_ record: PhotoRecord) -> Bool { record.appliedSpec.fixedAspect != nil }

    var body: some View {
        VStack(alignment: row ? .center : .leading, spacing: row ? 0 : 8) {
            if !row { line }
            HStack(spacing: row ? 2 : 8) {
                turnLabel
                ForEach(Self.shapes, id: \.name) { option in shape(option) }
                if row, let size = model.pictureSizes[record.id], Self.offersFullFrame(record) { fullLabel(size, small: true) }
            }
            if row { hint(lines: 1) }
            if levels { leveller }
        }
        .onAppear { draft = record.edits ?? Edits() }
        .onChange(of: record.id) { _, _ in draft = record.edits ?? Edits() }
        .onChange(of: record.edits) { _, edits in draft = edits ?? Edits() }
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline) {
            if title { BenchHeading(text: "Shape"); Spacer() }
            if let size = model.pictureSizes[record.id], Self.offersFullFrame(record) {
                fullLabel(size, small: false)
            } else {
                hint(lines: 2)
            }
        }
        // The button comes once the picture has been measured. Its room is kept, so nothing moves under a finger.
        .frame(minHeight: Self.offersFullFrame(record) ? 32 : nil)
    }

    private func hint(lines: Int) -> some View {
        Text(standHint ?? "Pinch, drag or twist the picture")
            .font(.custom("AvenirNext-Medium", size: 12)).foregroundStyle(.white.opacity(0.7))
            .lineLimit(lines).minimumScaleFactor(0.8)
    }

    private var turnLabel: some View {
        Button {
            draft.turn(originalSize: model.pictureSizes[record.id])
            commit("turn")
        } label: {
            Image(systemName: "rotate.right").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(.white.opacity(0.12), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Turn")
        .accessibilityHint("Turn clockwise 90 degrees, or twist the picture with two fingers.")
    }

    private func fullLabel(_ size: CGSize, small: Bool) -> some View {
        let full = fullFrame(for: size)
        let selected = draft == full
        let tint = selected ? Color(red: 0.91, green: 0.78, blue: 0.29) : Color.white
        return Button {
            draft = full
            commit("shape")
        } label: {
            if small {
                VStack(spacing: 2) {
                    Image(systemName: selected ? "checkmark" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 13, weight: .bold)).frame(width: 30, height: 28)
                    Text("Full").font(.custom("AvenirNextCondensed-DemiBold", size: 11)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            } else {
                Label("Full frame", systemImage: selected ? "checkmark" : "arrow.up.left.and.arrow.down.right")
                    .font(.custom("AvenirNext-DemiBold", size: 12))
                    .foregroundStyle(tint)
                    .frame(minHeight: 44).contentShape(Rectangle())
                    .padding(.vertical, -6)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Full frame")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Show the whole original with this camera’s colours.")
    }

    private func shape(_ option: (name: String, upright: String, shape: Double?)) -> some View {
        let gate = record.appliedSpec.fixedAspect
        let restored = restoredFrame
        let chosen = option.shape.map { draft.isShaped($0) && draft != restored } ?? (draft == restored)
        // A lit shape shows what the print has; the others show what a tap would give.
        let next = option.shape.map { draft.nextAspect($0, picture: model.pictureSizes[record.id]) }
        let aspect: Double = option.shape == nil ? restored.aspect ?? gate ?? pictureAspect ?? 1.25
            : (chosen ? draft.aspect : next) ?? 1
        let title = option.shape == nil && gate != nil ? "Camera" : aspect < 1 ? option.upright : option.name
        return Button {
            if let next { draft.aspect = next } else { draft = restored }
            commit("shape")
        } label: {
            VStack(spacing: 2) {
                // A little outline of the paper in that shape, which stands up when the crop does.
                RoundedRectangle(cornerRadius: 1.5)
                    .stroke(.white.opacity(chosen ? 1 : 0.55), lineWidth: chosen ? 2 : 1.2)
                    .aspectRatio(CGFloat(max(aspect, 1 / aspect)), contentMode: .fit)
                    .frame(width: 28, height: 20)
                    .rotationEffect(.degrees(aspect < 1 ? -90 : 0))
                    .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.3), value: aspect < 1)
                    .frame(width: 30, height: 28)
                Text(title).font(.custom("AvenirNextCondensed-DemiBold", size: 11)).foregroundStyle(.white.opacity(chosen ? 1 : 0.7))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Shape: \(title)").accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityHint(chosen ? standHint ?? "" : "")
    }

    private var leveller: some View {
        RulerDial(name: "Level", value: Binding(get: { draft.straighten }, set: { draft.twist(by: $0 - draft.straighten) }),
                  range: -40...40, ends: ("left", "right"), degrees: true,
                  changed: { model.tryOut(record.id, edits: draft) }, commit: { commit("level") },
                  stepped: { if let pause { pause.later("level", change("level")) } else { commit("level") } })
            .padding(.top, 4)
    }

    private var restoredFrame: Edits {
        var frame = draft
        frame.restoreFrame(aspect: record.lookID == record.cameraID ? record.captureAspect : nil)
        return frame
    }

    /// The whole picture's shape as it is turned now, once its size is known.
    private var pictureAspect: Double? {
        guard let size = model.pictureSizes[record.id] else { return nil }
        return Double(draft.quarterTurns.isMultiple(of: 2) ? size.width / size.height : size.height / size.width)
    }

    /// What another tap on the lit shape does. A square looks the same both ways, so it says nothing.
    private var standHint: String? {
        guard let aspect = draft.aspect, draft != restoredFrame,
              Self.shapes.contains(where: { option in option.shape.map { $0 != 1 && draft.isShaped($0) } ?? false }) else { return nil }
        return aspect < 1 ? "Tap the shape again to lay it down" : "Tap the shape again to stand it up"
    }

    private func fullFrame(for size: CGSize) -> Edits {
        var full = draft
        full.showFullFrame(of: size)
        return full
    }

    private func commit(_ name: String) {
        pause?.overtaken(by: name)
        change(name)()
    }

    private func change(_ name: String) -> @MainActor () -> Void {
        let edits = draft, record = record, model = model
        return { Task { await model.change(record.id, as: name) { $0.applyEdits(edits, from: record) } } }
    }
}

/// Keep the controls, direction and detents identical in the bag and on a print.
struct LightRulers: View {
    @Binding var edits: Edits
    let lookID: String
    /// Two to a row, or one, which gives each ruler twice the travel and its words room to grow.
    var columns = 2
    let changed: () -> Void
    var commit: () -> Void = {}
    /// After one spoken step, where several are to count as one change. Otherwise each is finished at once.
    var stepped: (() -> Void)?

    var body: some View {
        if columns == 1 {
            VStack(spacing: 1) {
                brightness
                punch
                shadows
                highlights
                warmth
                effect
            }
        } else {
            Grid(horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow { brightness; punch }
                GridRow { shadows; highlights }
                GridRow { warmth; effect }
            }
        }
    }

    private var brightness: some View { ruler("Brightness", $edits.brightness, ("darker", "brighter")) }
    private var punch: some View { ruler("Punch", $edits.contrast, ("softer", "punchier")) }
    private var shadows: some View { ruler("Shadows", $edits.shadows, ("deeper", "lighter")) }
    private var highlights: some View { ruler("Highlights", $edits.highlights, ("softer", "brighter")) }
    private var warmth: some View { ruler("Warmth", $edits.warmth, ("cooler", "warmer")) }
    private var effect: some View {
        let control = PackCamera(rawValue: lookID)?.lookControl
        return ruler(control?.name ?? "Look", $edits.effect, control?.ends ?? ("less", "more"))
    }

    private func ruler(_ name: String, _ value: Binding<Double>, _ ends: (String, String)) -> some View {
        RulerDial(name: name, value: value, ends: ends, changed: changed, commit: commit, stepped: stepped)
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
    /// Marked in whole degrees, and long enough to stop at each one.
    var degrees = false
    var changed: () -> Void = {}
    var commit: () -> Void = {}
    /// After one spoken step, where several are to count as one change. Otherwise each is finished at once.
    var stepped: (() -> Void)?
    @State private var start: Double?
    /// Whether the push under way set off sideways. Nil between pushes.
    @State private var sideways: Bool?
    /// Clears itself when a scroll or the phone takes the touch away, which ends a gesture without a word.
    @GestureState private var held = false
    /// The long mark last passed under the needle, so each one is felt once as it goes by.
    @State private var lastMark = 0

    private var span: Double { range.upperBound - range.lowerBound }
    private var marks: Int { degrees ? Int(span) : 40 }
    /// Which of the long marks, one in five, a value lies nearest.
    private func mark(_ value: Double) -> Int { Int(((value - range.lowerBound) / span * Double(marks / 5)).rounded()) }
    /// One spoken step, a twentieth of the ruler. Steps are counted from rest, so going
    /// up and back down lands exactly on it, even after a finger left the ruler between marks.
    nonisolated static func nudged(_ value: Double, by steps: Int, in range: ClosedRange<Double> = -1...1, resting: Double = 0,
                                   parts: Double = 20) -> Double {
        let span = range.upperBound - range.lowerBound
        let mark = ((value - resting) / span * parts).rounded() + Double(steps)
        return min(range.upperBound, max(range.lowerBound, resting + mark * span / parts))
    }
    /// Ends a push once, however it ended, and keeps where the ruler had got to.
    private func letGo() {
        let moved = sideways == true
        sideways = nil
        start = nil
        if moved { commit() }
    }
    private var readout: String {
        if degrees { return "\(abs(value).formatted(.number.precision(.fractionLength(0...1))))°" }
        let amount = Int(((value - resting) / span * 200).rounded())
        return amount == 0 ? "0" : amount > 0 ? "+\(amount)" : "\(amount)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(name).font(.custom("AvenirNext-Medium", size: 13)).foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1).minimumScaleFactor(0.6).layoutPriority(1)
                Text(value == resting ? "as taken" : "\(readout) \(value > resting ? ends.1 : ends.0)").font(.custom("AvenirNext-Bold", size: 12))
                    .foregroundStyle(value == resting ? .white.opacity(0.7) : Color(red: 0.91, green: 0.78, blue: 0.29))
                    .lineLimit(1).minimumScaleFactor(0.5)
                Spacer(minLength: 0)
            }
            GeometryReader { geometry in
                let perPoint = span / (geometry.size.width * (degrees ? 4 : 1.3))
                Canvas { context, size in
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
                    .updating($held) { _, held, _ in held = true }
                    .onChanged { drag in
                        // Only a sideways push moves the ruler. One that sets off up or down is somebody
                        // scrolling past, and is left alone for the whole of that push.
                        if sideways == nil { sideways = abs(drag.translation.width) > abs(drag.translation.height) }
                        guard sideways == true else { return }
                        if start == nil { start = value; lastMark = mark(value) }
                        var next = min(range.upperBound, max(range.lowerBound, (start ?? value) - drag.translation.width * perPoint))
                        // The ruler catches at rest, as a detent would, so zero is easy to find again.
                        if abs(next - resting) < (degrees ? 0.4 : span * 0.012) { next = resting }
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
                    .onEnded { _ in letGo() })
                .onChange(of: held) { _, held in if !held { letGo() } }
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
            switch direction {
            case .increment: value = Self.nudged(value, by: 1, in: range, resting: resting, parts: degrees ? span : 20)
            case .decrement: value = Self.nudged(value, by: -1, in: range, resting: resting, parts: degrees ? span : 20)
            @unknown default: return
            }
            changed()
            if let stepped { stepped() } else { commit() }
        }
        .accessibilityAction(named: "Back to as taken") {
            value = resting
            changed()
            commit()
        }
    }
}
