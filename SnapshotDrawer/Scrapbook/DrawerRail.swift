import SwiftUI

/// The compartment the cameras lie in, down the side of a wide drawer or along the top of a narrow one.
/// Press a camera and only its prints are left out. The chosen one is lifted, with its name on green tape.
struct DrawerRail: View {
    let filters: [DrawerCameraFilter]
    let sifting: DrawerSifting
    let hasStars: Bool
    let filter: String?
    let starredOnly: Bool
    let upright: Bool
    let cameras: CameraModel?
    /// Cameras are only built for their pictures while nothing else is going on.
    let idle: Bool
    /// Put away to a strip with one label on it. Only the one down the side can be.
    var tucked = false
    /// Any print a handmade camera took. Its recipe is on the print.
    let taken: (String) -> PhotoRecord?
    let choose: (_ camera: String?, _ starredOnly: Bool) -> Void
    var tuck: () -> Void = {}
    /// The camera being built for its picture, one at a time.
    @State private var sitting: String?
    @Environment(\.displayScale) private var displayScale
    static let topRoom: CGFloat = 10, bottomRoom: CGFloat = 22

    private var narrowed: Bool { filter != nil || starredOnly }
    private var pictureWidth: CGFloat { upright ? 80 : 66 }

    var body: some View {
        Group {
            if upright {
                GeometryReader { room in
                    Group {
                        if tucked { strip } else {
                            VStack(spacing: 0) {
                                Button("‹ HIDE", action: tuck).buttonStyle(LabelTape(size: 11, lean: -0.6))
                                    .accessibilityLabel("Hide the cameras").accessibilityInputLabels(["Hide", "Hide the cameras"])
                                ScrollView(.vertical, showsIndicators: false) {
                                    VStack(spacing: 8) { cells }
                                        .padding(.top, Self.topRoom).padding(.bottom, Self.bottomRoom)
                                        .frame(maxWidth: .infinity)
                                }
                                .mask(RailFade(upright: true))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    // Only the Duo has its camera in the glass here. An iPhone's island stays in the margin.
                    .padding(.top, DrawerRoom.clearance(hole: Device.hasHinge ? room.cameraHole : nil, assumed: Device.hasHinge))
                    .padding(.bottom, DrawerRoom.rise(hole: Device.hasHinge ? room.cameraHole : nil, height: room.size.height))
                }
                .frame(width: DrawerRoom.side(tucked: tucked, hinge: Device.hasHinge))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) { cells }
                        .padding(.horizontal, 18)
                        .frame(maxHeight: .infinity)
                }
                .mask(RailFade(upright: false))
                .frame(height: DrawerRoom.along)
            }
        }
        // The pictures say most of it. Words this small stop growing before they push the cameras out.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .background { trough }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cameras")
        .task(id: filters.map(\.id)) { await CameraStills.shared.find(filters.map(\.id)) }
        .task(id: Turn(idle: idle && !tucked, cameras: filters.map(\.id))) { await takePictures() }
    }

    /// What is left out when the cameras are put away: the way back to them, and out of whatever was chosen.
    private var strip: some View {
        VStack(spacing: 14) {
            Button(action: tuck) {
                Text("CAMERAS").modifier(Taped(tape: narrowed ? .green : .black, size: 12))
                    .fixedSize().rotationEffect(.degrees(-90))
                    .frame(width: 44, height: 112)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show the cameras").accessibilityInputLabels(["Cameras", "Show the cameras"])
            if narrowed {
                Button("ALL") { choose(nil, false) }.buttonStyle(LabelTape(size: 12))
                    .accessibilityLabel("Show everything")
            }
            Spacer(minLength: 0)
        }
        .padding(.top, Self.topRoom)
    }

    private struct Turn: Equatable { let idle: Bool; let cameras: [String] }

    /// Builds each camera that still needs its picture, one after another, with a breath between them so that
    /// a touch or a closing phone is never kept waiting by more than the one in hand. Anything else going on
    /// stops it, and it starts again once the drawer has lain still for a moment.
    private func takePictures() async {
        sitting = nil
        guard idle, !tucked else { return }
        let stills = CameraStills.shared
        func handmade(_ id: String) -> PhotoRecord? { id.hasPrefix("workshop.") ? taken(id) : nil }
        let ids = filters.map(\.id).filter { cameras != nil || $0.hasPrefix("workshop.") }
        do {
            try await Task.sleep(for: .seconds(1.5))
            if !stills.searched { await stills.find(ids) }
            while let id = stills.next(among: ids, handmade: { handmade($0) != nil }) {
                try Task.checkCancellation()
                if let record = handmade(id) {
                    await stills.draw(record, scale: displayScale, inHand: cameras?.camera.id)
                } else {
                    sitting = id
                    while stills.needs(id) { try await Task.sleep(for: .milliseconds(100)) }
                    sitting = nil
                }
                try await Task.sleep(for: .milliseconds(400))
            }
        } catch { sitting = nil }
    }

    /// The wood behind the title and the compartment under it.
    static let wood = Color(red: 0.78, green: 0.64, blue: 0.46)

    /// Set down into the wood, with a plank between it and the prints.
    private var trough: some View {
        let dark = Color(red: 0.24, green: 0.14, blue: 0.06)
        return ZStack(alignment: upright ? .trailing : .bottom) {
            // Prints slide under the one along the top, so that has solid wood behind it.
            if !upright { DrawerRail.wood }
            LinearGradient(colors: [dark.opacity(0.66), dark.opacity(0.5)], startPoint: .top, endPoint: .bottom)
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: upright ? 0.03 : 0.2))
            Color(red: 0.66, green: 0.47, blue: 0.29)
                .overlay { Rectangle().strokeBorder(.black.opacity(0.28), lineWidth: 0.7) }
                .frame(width: upright ? 6 : nil, height: upright ? nil : 5)
                .shadow(color: .black.opacity(0.4), radius: 2, x: upright ? 1 : 0, y: upright ? 0 : 1)
        }
        .ignoresSafeArea(edges: upright ? [.top, .leading, .bottom] : .horizontal)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var cells: some View {
        Button("ALL \(sifting.all)") { choose(nil, false) }
            .buttonStyle(LabelTape(tape: narrowed ? .black : .green, size: 12))
            .accessibilityLabel("Show everything")
            .accessibilityAddTraits(narrowed ? [] : .isSelected)
        if hasStars {
            Button { choose(filter, !starredOnly) } label: {
                VStack(spacing: 2) {
                    PencilStar().frame(width: 32, height: 32)
                    RailTag(words: starredOnly ? "STARRED \(sifting.starred)" : "\(sifting.starred)", chosen: starredOnly)
                }
                .frame(minWidth: 52, minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(RailPress(chosen: starredOnly, upright: upright))
            .disabled(sifting.starred == 0 && !starredOnly)
            .opacity(sifting.starred == 0 && !starredOnly ? 0.45 : 1)
            .accessibilityLabel("STARRED \(sifting.starred)")
            .accessibilityHint(starredOnly ? "Shows the ones without a star again." : "")
            .accessibilityAddTraits(starredOnly ? .isSelected : [])
        }
        ForEach(filters) { camera in
            let chosen = filter == camera.id, count = sifting.cameras[camera.id] ?? 0
            Button { choose(chosen ? nil : camera.id, starredOnly) } label: {
                VStack(spacing: 3) {
                    picture(camera, sitting: idle && sitting == camera.id)
                        .frame(width: pictureWidth, height: pictureWidth * 466 / 678)
                        .shadow(color: .black.opacity(0.55), radius: chosen ? 6 : 2.5, y: chosen ? 5 : 2)
                    RailTag(words: chosen ? "\(camera.label) \(count)" : "\(count)", chosen: chosen)
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(RailPress(chosen: chosen, upright: upright))
            .disabled(count == 0 && !chosen)
            // With one chosen, the rest wait in the shade.
            .opacity(chosen || filter == nil && count > 0 ? 1 : 0.5)
            .accessibilityLabel("Show only the \(camera.name)")
            .accessibilityValue(String(count))
            .accessibilityHint(chosen ? "Shows every camera again." : "")
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }

    @ViewBuilder private func picture(_ camera: DrawerCameraFilter, sitting: Bool) -> some View {
        let still = CameraStills.shared.picture(of: camera.id)
        ZStack {
            if sitting, let cameras, let spec = CameraCatalog.all.first(where: { $0.id == camera.id }) {
                CameraSitting(camera: spec, cameras: cameras, width: pictureWidth).id(camera.id)
            } else if still == nil {
                RailName(name: camera.label)
            }
            // One with new scuffs keeps its old picture until the next is ready.
            if let still { Image(uiImage: still).resizable().scaledToFit() }
        }
    }
}

/// How many prints a camera has, or its name on tape when it is the one chosen.
private struct RailTag: View {
    let words: String
    let chosen: Bool

    var body: some View {
        Text(words)
            .font(.custom(chosen ? "AvenirNextCondensed-Heavy" : "AvenirNextCondensed-DemiBold", size: chosen ? 11 : 12))
            .tracking(chosen ? 0.9 : 0.2)
            .monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(chosen ? .white : Color(red: 0.96, green: 0.89, blue: 0.78))
            .shadow(color: .black.opacity(0.7), radius: 0, y: 1)
            .padding(.horizontal, chosen ? 6 : 0).padding(.vertical, chosen ? 2.5 : 0)
            .background { if chosen { RoundedRectangle(cornerRadius: 2).fill(LabelTape.Tape.green.color) } }
            .frame(maxWidth: 98)
    }
}

/// A camera whose picture is still to come: its name, on a card its size.
private struct RailName: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.custom("AvenirNextCondensed-Heavy", size: 13)).tracking(1)
            .lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.center)
            .foregroundStyle(Color(red: 0.25, green: 0.16, blue: 0.09))
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.86, green: 0.78, blue: 0.64), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// The cameras slide out of sight at each end. A fixed length, never longer than the bare wood at that end,
/// so nothing is faded while it lies still.
private struct RailFade: View {
    let upright: Bool

    var body: some View {
        if upright {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: DrawerRail.topRoom)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: DrawerRail.bottomRoom)
            }
        } else {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 16)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16)
            }
        }
    }
}

/// The chosen one is pulled a little way out of the compartment.
private struct RailPress: ButtonStyle {
    let chosen: Bool
    let upright: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(x: chosen && upright ? 5 : 0, y: chosen && !upright ? 2 : 0)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.35), value: chosen)
            .animation(.spring(duration: 0.2, bounce: 0.4), value: configuration.isPressed)
    }
}

/// The line over the prints: how many there are, or what has been left out of all of them.
enum DrawerWords {
    static func count(photos: Int, videos: Int) -> String {
        var parts: [String] = []
        if photos > 0 { parts.append("\(photos) picture\(photos == 1 ? "" : "s")") }
        if videos > 0 { parts.append("\(videos) video\(videos == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    static func sifted(camera: String?, starredOnly: Bool, shown: Int, of all: Int) -> String {
        let what = [starredOnly ? "Starred" : nil, camera].compactMap { $0 }.joined(separator: ", ")
        return "\(what) · \(shown) of \(all)"
    }

    /// Nothing answers to both choices, usually because the last star has just been taken off.
    static func nothing(camera: String?, starredOnly: Bool) -> String {
        guard let camera else { return starredOnly ? "Nothing starred." : "Nothing here." }
        return starredOnly ? "Nothing starred from the \(camera)." : "Nothing from the \(camera)."
    }
}
