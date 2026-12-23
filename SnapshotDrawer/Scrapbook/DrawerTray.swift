import SwiftUI

/// What the front of the drawer offers, and what each place says. The places never change: STAR, one spare,
/// SHARE, SAVE and DELETE are where they were for one print or fifty. Only the spare holds something different.
struct TrayPlan: Equatable {
    enum Place: CaseIterable { case star, spare, share, save, delete }

    let count: Int
    /// One print held, rather than prints picked.
    let held: Bool
    let allVideos: Bool
    /// Whether the star would be put on rather than taken off.
    let stars: Bool
    /// Copies still to be saved of these very prints, once that has been tried.
    let left: Int?
    let plainLeft: Int?
    /// Saving now: nothing in the tray may be pressed. The drawer itself can still be looked through.
    let busy: Bool
    /// One of them is on its way to Photos from somewhere else, so it cannot be thrown away yet.
    let leaving: Bool

    @MainActor init(_ records: [PhotoRecord], held: Bool, batch: PhotoSaveBatch?, busy: Bool, leaving: Bool) {
        count = records.count
        self.held = held
        allVideos = !records.isEmpty && records.allSatisfy(\.isVideo)
        stars = records.isEmpty || ScrapbookModel.starChoice(records)
        // What was saved of some other prints says nothing about these.
        let receipt = batch.flatMap { $0.selection == Set(records.map(\.id)) ? $0 : nil }
        left = receipt?.retryCount(for: .prints)
        plainLeft = receipt?.retryCount(for: .originals)
        self.busy = busy
        self.leaving = leaving
    }

    func title(_ place: Place) -> String {
        switch place {
        case .star: stars ? "STAR" : "UNSTAR"
        case .spare where held: "+ MORE"
        case .spare: plainLeft.map { $0 == 0 ? "NO FILTER ✓" : "RETRY \($0)" } ?? "NO FILTER"
        case .share: "SHARE"
        case .save: left.map { $0 == 0 ? "SAVED ✓" : "RETRY \($0)" } ?? "SAVE"
        case .delete: "DELETE"
        }
    }

    func works(_ place: Place) -> Bool {
        guard count > 0, !busy else { return false }
        return switch place {
        case .star, .share: true
        case .spare: held || (!allVideos && plainLeft != 0)
        case .save: left != 0
        case .delete: !leaving
        }
    }

    func spoken(_ place: Place) -> String {
        switch place {
        case .star: title(.star)
        case .spare: held ? "Select more" : "Save unfiltered photos to Photos"
        case .share: held ? (allVideos ? "Share video" : "Share print") : "Share selection"
        case .save: held ? "Save this \(allVideos ? "video" : "print") to Photos" : "Save the picked ones to Photos"
        case .delete: held ? "DELETE" : "Delete the picked ones"
        }
    }

    /// What Voice Control answers to: the word on the label first, without its tick or count.
    func called(_ place: Place) -> [String] {
        let word = switch place {
        case .spare: held ? "More" : "No filter"
        case .save: "Save"
        default: title(place).capitalized
        }
        return [word, spoken(place)]
    }

    func spokenValue(_ place: Place) -> String {
        if place == .spare, !held, allVideos { return "Only for photos" }
        let unsaved = place == .save ? left : place == .spare && !held ? plainLeft : nil
        return unsaved.map { $0 == 0 ? "Saved" : "Retry \($0) unsaved items" } ?? ""
    }

    /// What it does, for a place that can do it.
    func hint(_ place: Place) -> String {
        switch place {
        case .spare where !held && !allVideos: "Saves JPEGs without the camera look, crop or adjustments. Videos stay as recorded."
        case .save: "Saves photos with their current look and edits."
        default: ""
        }
    }

    var summary: String {
        held ? "Tap anywhere to put it back" : count == 0 ? "Tap or sweep to pick" : "\(count) picked"
    }
}

/// Prints can be deleted while a save goes on or after it. One that has gone is neither a failure nor owed.
extension PhotoSaveBatch {
    /// Still to be saved, and still in the drawer.
    func unsaved(in records: [PhotoRecord]) -> [PhotoRecord] {
        let left = remaining
        return left.isEmpty ? [] : records.filter { left.contains($0.id) }
    }

    /// Nothing more to be done: every copy was made, or the prints without one have gone.
    func isSettled(in records: [PhotoRecord]) -> Bool {
        !hasUnfinishedCopies || (!remaining.isEmpty && unsaved(in: records).isEmpty)
    }

    /// How it went, for the prints still here. Nil when there is nothing worth saying.
    func message(in records: [PhotoRecord]) -> String? {
        if remaining.isEmpty || !unsaved(in: records).isEmpty { return message }
        return saved.isEmpty ? nil : "Saved \(saved.count) to Photos."
    }
}

/// A save goes on after the drawer is closed. This is what comes back up when it is opened again.
@MainActor enum HeldSave {
    enum Reopening: Equatable { case nothing, held(UUID), picking(Set<UUID>) }

    /// The print the last save was begun for, if it was being held and not picked.
    static var print: UUID?

    static func reopening(_ batch: PhotoSaveBatch?, held: UUID?) -> Reopening {
        // One that finished after the drawer was closed has nothing more to say.
        guard let batch, batch.hasUnfinishedCopies else { return .nothing }
        guard let held, batch.selection == [held] else { return .picking(batch.selection) }
        return .held(held)
    }
}

/// The front of the drawer, which comes up under a held print or while prints are being picked.
struct DrawerTray: View {
    let records: [PhotoRecord]
    let plan: TrayPlan
    /// How a save is going, or how it went.
    let message: String?
    let needsSettings: Bool
    let wide: Bool
    /// Kept clear at each end for the phone's camera hole.
    var ends: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    /// Ends a save under way after the one in hand. Nil when there is nothing to stop.
    var stop: (() -> Void)? = nil
    /// Saves what an earlier save missed, when that was of other prints than these.
    var saveRest: (() -> Void)? = nil
    let printer: PhotoStripPrinter
    let press: (TrayPlan.Place) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// With large text a narrow screen cannot hold five words side by side.
    private var rows: [[TrayPlan.Place]] {
        let places = TrayPlan.Place.allCases
        return typeSize >= .xxLarge && !wide ? [Array(places.prefix(3)), Array(places.dropFirst(3))] : [places]
    }

    var body: some View {
        VStack(spacing: 6) {
            if let message { note(message) }
            if wide {
                HStack(spacing: 14) {
                    words.frame(width: 170, alignment: .leading)
                    wells
                }
            } else {
                words.frame(maxWidth: .infinity)
                wells
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .padding(.leading, max(wide ? 24 : 10, ends.leading)).padding(.trailing, max(wide ? 24 : 10, ends.trailing))
        .padding(.top, 11).padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background { front }
        .accessibilityElement(children: .contain)
    }

    private var words: some View {
        VStack(alignment: wide ? .leading : .center, spacing: 1) {
            Text(plan.summary).font(.custom("AvenirNext-DemiBold", size: 15)).foregroundStyle(.white)
            if !plan.held, plan.count == 0 {
                Text("Press a date for the whole day.").font(.custom("AvenirNext-Medium", size: 12.5)).foregroundStyle(.white.opacity(0.9))
            }
        }
        .multilineTextAlignment(wide ? .leading : .center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ message: String) -> some View {
        VStack(spacing: 0) {
            Text(message).font(.custom("AvenirNext-DemiBold", size: 14)).monospacedDigit().foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if needsSettings {
                Button("OPEN SETTINGS") { OrientationLock.openSettings() }
                    .buttonStyle(LabelTape(tape: .blue, size: 13, lean: 0.5))
            }
            if let stop { StopSaving(stop: stop) }
            if let saveRest {
                Button("SAVE THE REST", action: saveRest).buttonStyle(LabelTape(tape: .green, size: 13, lean: 0.5))
            }
        }
    }

    private var wells: some View {
        VStack(spacing: 6) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: wide ? 10 : 5) { ForEach(row, id: \.self) { well($0) } }
            }
        }
    }

    private func well(_ place: TrayPlan.Place) -> some View {
        let works = plan.works(place)
        return Group {
            if place == .share {
                DrawerShareButton(records: records, printer: printer) { face(place) }
            } else {
                Button { press(place) } label: { face(place) }
            }
        }
        .buttonStyle(WellPress())
        .disabled(!works)
        .opacity(works ? 1 : 0.5)
        .accessibilityLabel(plan.spoken(place))
        .accessibilityInputLabels(plan.called(place))
        .accessibilityValue(plan.spokenValue(place))
        .accessibilityHint(plan.hint(place))
    }

    private func face(_ place: TrayPlan.Place) -> some View {
        VStack(spacing: 5) {
            if !typeSize.isAccessibilitySize {
                TrayPicture(place: place, held: plan.held).frame(width: 46, height: 36)
            }
            Text(plan.title(place))
                .font(.custom("AvenirNextCondensed-Heavy", size: 11.5)).tracking(wide ? 1.2 : 0.4)
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.7), radius: 0, y: 1)
                .padding(.horizontal, wide ? 8 : 3).padding(.vertical, 4)
                .background {
                    ZStack {
                        tape(place).color
                        LinearGradient(colors: [.white.opacity(0.22), .clear, .black.opacity(0.18)], startPoint: .top, endPoint: .bottom)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                }
                .shadow(color: .black.opacity(0.4), radius: 2, y: 1.5)
        }
        .padding(.horizontal, 2).padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background {
            // A place cut into the wood, shaded by its own top edge.
            RoundedRectangle(cornerRadius: 8)
                .fill(LinearGradient(colors: [.black.opacity(0.5), .black.opacity(0.28)], startPoint: .top, endPoint: .bottom))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(0.35), lineWidth: 1) }
                .shadow(color: .white.opacity(0.18), radius: 0, y: 1)
        }
        .contentShape(Rectangle())
    }

    private func tape(_ place: TrayPlan.Place) -> LabelTape.Tape {
        switch place {
        case .star, .save: .green
        case .spare: plan.held ? .blue : .black
        case .share: .blue
        case .delete: .red
        }
    }

    private var front: some View {
        LinearGradient(colors: [Color(red: 0.53, green: 0.35, blue: 0.19), Color(red: 0.43, green: 0.27, blue: 0.14)], startPoint: .top, endPoint: .bottom)
            .overlay(alignment: .top) { Rectangle().fill(Color(red: 1, green: 0.92, blue: 0.8).opacity(0.3)).frame(height: 1.5) }
            .shadow(color: .black.opacity(0.45), radius: 9, y: -4)
            .ignoresSafeArea(edges: [.horizontal, .bottom])
            .accessibilityHidden(true)
    }
}

/// The way out of a long save. What has been saved stays saved, and the rest can be saved later.
struct StopSaving: View {
    let stop: () -> Void

    var body: some View {
        Button("STOP", action: stop)
            .buttonStyle(LabelTape(tape: .red, size: 13, lean: -0.5))
            .accessibilityLabel("Stop saving")
            .accessibilityHint("Keeps the copies already saved to Photos.")
    }
}

private struct WellPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(duration: 0.2, bounce: 0.4), value: configuration.isPressed)
    }
}

/// What happens to a print put in each place, drawn small: a starred print, a pile, an envelope, an album
/// and a bin. The strip of negatives is the picture before any camera got at it.
private struct TrayPicture: View {
    let place: TrayPlan.Place
    let held: Bool

    var body: some View {
        Group {
            switch place {
            case .star:
                ZStack {
                    paper(Color(red: 0.95, green: 0.92, blue: 0.82)).frame(width: 34, height: 30).rotationEffect(.degrees(-5))
                    PencilStar().frame(width: 25, height: 25)
                }
            case .spare: if held { pile } else { drawing(Self.negatives) }
            case .share: drawing(Self.envelope)
            case .save: drawing(Self.album)
            case .delete: drawing(Self.bin)
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1.5)
        .accessibilityHidden(true)
    }

    private func paper(_ tint: Color) -> some View { Rectangle().fill(tint).shadow(color: .black.opacity(0.35), radius: 0.8, y: 0.5) }

    private var pile: some View {
        ZStack {
            ForEach([-13.0, -2, 9], id: \.self) { lean in
                paper(Color(red: 0.97, green: 0.95, blue: 0.91))
                    .overlay { Color(red: 0.44, green: 0.56, blue: 0.58).padding(3) }
                    .frame(width: 32, height: 25).rotationEffect(.degrees(lean))
            }
        }
    }

    private func drawing(_ draw: @escaping (GraphicsContext) -> Void) -> some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 58, y: size.height / 46)
            draw(context)
        }
    }

    private nonisolated static func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, corner: CGFloat = 0) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: corner)
    }

    private nonisolated static func line(_ points: [CGPoint], closed: Bool = false) -> Path {
        Path { path in
            path.addLines(points)
            if closed { path.closeSubpath() }
        }
    }

    private nonisolated static func envelope(_ context: GraphicsContext) {
        let card = Color(red: 0.85, green: 0.71, blue: 0.51), fold = Color(red: 0.64, green: 0.49, blue: 0.29)
        context.fill(box(6, 9, 46, 31, corner: 1.5), with: .color(card))
        context.stroke(line([CGPoint(x: 6, y: 39), CGPoint(x: 26, y: 23)]), with: .color(fold), lineWidth: 1)
        context.stroke(line([CGPoint(x: 52, y: 39), CGPoint(x: 32, y: 23)]), with: .color(fold), lineWidth: 1)
        let flap = line([CGPoint(x: 6.5, y: 9.5), CGPoint(x: 29, y: 27), CGPoint(x: 51.5, y: 9.5)], closed: true)
        context.fill(flap, with: .color(Color(red: 0.91, green: 0.79, blue: 0.60)))
        context.stroke(flap, with: .color(fold), lineWidth: 1)
        context.fill(Path(ellipseIn: CGRect(x: 24.5, y: 20.5, width: 9, height: 9)), with: .color(LabelTape.Tape.red.color))
    }

    private nonisolated static func album(_ context: GraphicsContext) {
        context.fill(box(8, 5, 42, 37, corner: 2.5), with: .color(Color(red: 0.14, green: 0.45, blue: 0.31)))
        context.fill(box(8, 5, 7, 37, corner: 2), with: .color(Color(red: 0.05, green: 0.25, blue: 0.16)))
        context.fill(box(20, 11, 25, 20), with: .color(Color(red: 0.97, green: 0.95, blue: 0.91)))
        context.fill(box(22, 13, 21, 16), with: .color(Color(red: 0.62, green: 0.76, blue: 0.80)))
        context.fill(line([CGPoint(x: 22, y: 29), CGPoint(x: 29, y: 20), CGPoint(x: 34, y: 25), CGPoint(x: 37, y: 22), CGPoint(x: 43, y: 29)], closed: true),
                     with: .color(Color(red: 0.36, green: 0.51, blue: 0.40)))
        context.fill(Path(ellipseIn: CGRect(x: 36, y: 14.5, width: 4.5, height: 4.5)), with: .color(Color(red: 0.95, green: 0.78, blue: 0.35)))
        context.fill(box(26, 35, 13, 1.8), with: .color(Color(red: 0.85, green: 0.77, blue: 0.55)))
    }

    private nonisolated static func negatives(_ context: GraphicsContext) {
        context.fill(box(3, 9, 52, 28, corner: 1), with: .color(Color(red: 0.29, green: 0.16, blue: 0.10)))
        for x in stride(from: CGFloat(6), to: 50, by: 16) { context.fill(box(x, 15.5, 14, 15), with: .color(Color(red: 0.80, green: 0.51, blue: 0.30))) }
        for x in stride(from: CGFloat(5), to: 53, by: 5.4) {
            for y: CGFloat in [11, 32.5] { context.fill(box(x, y, 2.8, 2.4, corner: 0.5), with: .color(Color(red: 0.93, green: 0.86, blue: 0.77))) }
        }
    }

    private nonisolated static func bin(_ context: GraphicsContext) {
        let tin = line([CGPoint(x: 14, y: 11), CGPoint(x: 44, y: 11), CGPoint(x: 40.5, y: 42), CGPoint(x: 17.5, y: 42)], closed: true)
        context.fill(tin, with: .color(Color(red: 0.60, green: 0.63, blue: 0.64)))
        let ribs: [(top: CGFloat, bottom: CGFloat)] = [(20, 21.8), (29, 29), (38, 36.2)]
        for (top, bottom) in ribs {
            context.stroke(line([CGPoint(x: top, y: 17), CGPoint(x: bottom, y: 39)]), with: .color(Color(red: 0.38, green: 0.41, blue: 0.42)), lineWidth: 2)
        }
        let mouth = Path(ellipseIn: CGRect(x: 13, y: 6.5, width: 32, height: 9))
        context.fill(mouth, with: .color(Color(red: 0.16, green: 0.18, blue: 0.19)))
        context.stroke(mouth, with: .color(Color(red: 0.74, green: 0.77, blue: 0.78)), lineWidth: 2)
    }
}
