import SwiftUI

/// Everything the drawer can be asked to do, in one bar along the top, with the prints under it. On the left
/// is where you are and what is on show; on the right is what can be done.
struct DrawerBar: View {
    enum Press { case back, cameras, everything, tidy, undo, photos, bag, deleted, backups, about, select, pickAll }

    /// What the cameras' button shows.
    struct Showing: Equatable {
        /// Up to three cameras for the stack while nothing is left out.
        var cameras: [String] = []
        var camera: String?
        var starredOnly = false
        /// Said aloud, since the button is only a picture.
        var words = "Everything"
        var narrowed: Bool { camera != nil || starredOnly }
    }

    var wide: Bool
    /// An iPad has room for larger labels.
    var roomy = false
    var hasBack = false
    /// Nil when there is only one camera and nothing starred, so nothing to choose between.
    var showing: Showing?
    var camerasOpen = false
    var hasPrints = true
    var selecting = false
    var allPicked = false
    var hasTidy = false
    var undo: ScrapbookModel.PutBackOffer?
    var printing = false
    var backupNeedsAttention = false
    let press: (Press) -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var size: CGFloat { roomy ? 13 : 12 }
    private var gap: CGFloat { roomy ? 14 : wide ? 10 : 6 }

    var body: some View {
        // The ordinary bar is always measured, so SELECT and UNDO DELETE never move the prints up or down.
        ZStack(alignment: .top) {
            fitted(selecting: false, undoing: false).hidden()
            VStack(spacing: 0) {
                // UNDO DELETE stays much longer for VoiceOver: too long to take the place of anything.
                let below = !wide && voiceOver && undo != nil && !selecting
                fitted(selecting: selecting, undoing: undo != nil && !below)
                if below { HStack { Spacer(minLength: 0); undoLabel } }
            }
        }
        // Words this small stop growing before they run off a small phone.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func fitted(selecting: Bool, undoing: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: gap) {
                left(selecting: selecting, undoing: undoing); Spacer(minLength: 0); right(selecting: selecting, undoing: undoing, bag: true)
            }
            HStack(spacing: gap) {
                left(selecting: selecting, undoing: undoing); Spacer(minLength: 0); right(selecting: selecting, undoing: undoing, bag: false)
            }
            // The smallest phone with the largest words: the way out of a filter is in MORE as well.
            HStack(spacing: gap) {
                left(selecting: selecting, undoing: undoing); Spacer(minLength: 0); right(selecting: selecting, undoing: undoing, bag: false, clear: false)
            }
            VStack(spacing: 0) {
                HStack(spacing: gap) { left(selecting: selecting, undoing: undoing); Spacer(minLength: 0) }
                HStack(spacing: gap) { Spacer(minLength: 0); right(selecting: selecting, undoing: undoing, bag: false) }
            }
        }
    }

    // MARK: Where you are, and what is on show

    @ViewBuilder private func left(selecting: Bool, undoing: Bool) -> some View {
        if hasBack {
            Button("‹ CAMERA") { press(.back) }
                .buttonStyle(LabelTape(tape: .red, size: size + (wide ? 1 : 0), lean: 0.6))
                .accessibilityLabel("Back to the camera")
        }
        if let showing {
            Button { press(.cameras) } label: { CamerasLabel(showing: showing, open: camerasOpen, size: size) }
                .buttonStyle(BarPress())
                .accessibilityLabel("Filter by camera")
                .accessibilityInputLabels(["Filter by camera", "Cameras", "Filter"])
                .accessibilityValue("\(showing.words), cameras \(camerasOpen ? "showing" : "hidden")")
                .accessibilityHint(camerasOpen ? "Hides the cameras." : "Shows the cameras.")
                .accessibilityIdentifier("drawer-cameras")
            if wide, showing.narrowed, !camerasOpen { everything() }
        }
    }

    /// Out of whatever was chosen. With the cameras out, ALL lies among them.
    private func everything(short: Bool = false) -> some View {
        Button(short ? "×" : "× ALL") { press(.everything) }
            .buttonStyle(LabelTape(tape: .green, size: size, lean: -0.6))
            .accessibilityLabel("Show everything")
    }

    // MARK: What can be done

    @ViewBuilder private func right(selecting: Bool, undoing: Bool, bag: Bool, clear: Bool = true) -> some View {
        if selecting {
            // Deleting what was picked leaves nothing picked, so on a narrow screen the undo can stand in for PICK ALL.
            if undoing { undoLabel }
            if wide || !undoing {
                Button(allPicked ? "PICK NONE" : "PICK ALL") { press(.pickAll) }
                    .buttonStyle(LabelTape(tape: .blue, size: size, lean: -0.6))
                    .accessibilityLabel(allPicked ? "Pick none" : "Pick everything shown")
            }
        } else if wide {
            // What comes and goes is at the inner end, so nothing else moves.
            if undoing { undoLabel } else if hasTidy, hasPrints { tidy }
            photos
            if bag { bagLabel("CAMERA BAG") }
            more(bag: !bag)
        } else if !hasPrints {
            if undoing { undoLabel }
            photos
            if !undoing {
                if bag { bagLabel("BAG") }
                more(bag: !bag)
            }
        } else if undoing {
            undoLabel
        } else {
            let clears = showing?.narrowed == true && !camerasOpen
            if clears, clear { everything(short: !bag) } else if bag { bagLabel("BAG") }
            more(bag: clears || !bag, clear: clears && !clear)
        }
        if hasPrints || selecting { select(selecting) }
    }

    private func select(_ selecting: Bool) -> some View {
        Button(selecting ? "DONE" : "SELECT") { press(.select) }
            .buttonStyle(LabelTape(tape: selecting ? .green : .blue, size: size, lean: 0.8))
            .accessibilityLabel(selecting ? "Stop selecting" : "Select pictures")
            .accessibilityInputLabels(selecting ? ["Done", "Stop selecting"] : ["Select", "Select pictures"])
    }

    private var tidy: some View {
        Button("TIDY") { press(.tidy) }.buttonStyle(LabelTape(tape: .green, size: size, lean: -0.6))
    }

    @ViewBuilder private var undoLabel: some View {
        if let undo {
            Button(undo.label(short: !wide)) { press(.undo) }
                .buttonStyle(LabelTape(tape: .green, size: size, lean: -0.6))
                .disabled(undo.working)
                .accessibilityLabel(undo.spoken)
        }
    }

    /// Any picture already on the phone can be printed by the camera in hand, then reprinted as any other.
    private var photos: some View {
        Button("+ FROM PHOTOS") { press(.photos) }
            .buttonStyle(LabelTape(tape: .blue, size: size, lean: 0.8))
            .disabled(printing)
            .accessibilityLabel("Print pictures from Photos")
    }

    private func bagLabel(_ words: String) -> some View {
        Button(words) { press(.bag) }
            .buttonStyle(LabelTape(tape: .blue, size: size, lean: -0.6))
            .accessibilityLabel("Camera bag: choose which cameras to carry and set each one up")
    }

    private func more(bag: Bool, clear: Bool = false) -> some View {
        Menu {
            if clear { Button("Show Everything", systemImage: "square.grid.2x2") { press(.everything) } }
            if !wide, hasPrints {
                if hasTidy { Button("Tidy", systemImage: "sparkles") { press(.tidy) } }
                Button("From Photos", systemImage: "photo.badge.plus") { press(.photos) }.disabled(printing)
            }
            if bag { Button("Camera Bag", systemImage: "camera") { press(.bag) } }
            Button("Recently Deleted", systemImage: "trash") { press(.deleted) }
            Button("Backups & Photos", systemImage: "icloud") { press(.backups) }
            Button("About", systemImage: "info.circle") { press(.about) }
        } label: {
            Text(backupNeedsAttention ? "MORE !" : "MORE")
                .modifier(Taped(tape: backupNeedsAttention ? .red : .blue, size: size, lean: -0.8))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More: Recently Deleted, backups and about")
        .accessibilityValue(backupNeedsAttention ? "Backup needs attention" : "")
    }
}

/// A few cameras in a heap, on tape, with an arrow. Green, with the one chosen, while anything is left out.
private struct CamerasLabel: View {
    let showing: DrawerBar.Showing
    let open: Bool
    let size: CGFloat
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        let height = size * 1.75 * scale
        HStack(spacing: 4) {
            Group {
                if let camera = showing.camera {
                    MiniCamera(id: camera, place: 0).frame(width: height * 1.45, height: height)
                        .overlay(alignment: .topTrailing) {
                            if showing.starredOnly { PencilStar().frame(width: height * 0.7, height: height * 0.7).offset(x: 5, y: -4) }
                        }
                } else if showing.starredOnly {
                    PencilStar().frame(width: height, height: height)
                } else {
                    ZStack(alignment: .bottomLeading) {
                        ForEach([2, 1, 0], id: \.self) { place in
                            MiniCamera(id: showing.cameras.indices.contains(place) ? showing.cameras[place] : nil, place: place)
                                .frame(width: height * 1.2, height: height * 0.83)
                                .offset(x: CGFloat(place) * 4, y: CGFloat(place) * -2)
                        }
                    }
                    .frame(width: height * 1.2 + 8, height: height, alignment: .bottomLeading)
                }
            }
            Image(systemName: open ? "chevron.up" : "chevron.down")
                .font(.system(size: size * 0.8 * scale, weight: .heavy)).foregroundStyle(.white)
        }
        .padding(.horizontal, size * 0.45).padding(.vertical, size * 0.2)
        .background {
            ZStack {
                (showing.narrowed ? LabelTape.Tape.green : .blue).color
                LinearGradient(colors: [.white.opacity(0.22), .clear, .black.opacity(0.18)], startPoint: .top, endPoint: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1.5)
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// A camera's own picture, or a plain drawing of one until it has been taken.
private struct MiniCamera: View {
    let id: String?
    let place: Int
    private static let colors = [Color(red: 0.93, green: 0.52, blue: 0.66), Color(white: 0.72), Color(red: 0.55, green: 0.83, blue: 0.76)]

    var body: some View {
        if let still = id.flatMap({ CameraStills.shared.picture(of: $0) }) {
            Image(uiImage: still).resizable().scaledToFit()
                .shadow(color: .black.opacity(0.4), radius: 1, y: 0.5)
        } else {
            GeometryReader { room in
                RoundedRectangle(cornerRadius: room.size.height * 0.14).fill(Self.colors[place % 3])
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1).fill(Color(white: 0.08))
                            .frame(width: room.size.width * 0.52, height: room.size.height * 0.58).padding(.leading, room.size.width * 0.1)
                    }
                    .overlay(alignment: .trailing) {
                        Circle().fill(.black.opacity(0.35)).frame(width: room.size.height * 0.24).padding(.trailing, room.size.width * 0.1)
                    }
                    .shadow(color: .black.opacity(0.4), radius: 1, y: 0.5)
            }
        }
    }
}

private struct BarPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(duration: 0.2, bounce: 0.4), value: configuration.isPressed)
    }
}

/// How a save or a batch from Photos is going, on a strip of wood under the bar: the words, and what can be
/// done about them at the other end.
struct DrawerNews<Answer: View>: View {
    let words: String
    @ViewBuilder let answer: Answer

    var body: some View {
        HStack(spacing: 12) {
            Text(words).font(.custom("AvenirNext-DemiBold", size: 14)).monospacedDigit()
                .foregroundStyle(Color(red: 0.98, green: 0.93, blue: 0.84))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            answer
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 18).padding(.vertical, 2)
        .frame(minHeight: 40)
        .background(Color(red: 0.36, green: 0.22, blue: 0.11))
    }
}
