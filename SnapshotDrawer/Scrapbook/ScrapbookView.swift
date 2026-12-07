import UIKit.UIGestureRecognizerSubclass
import AVKit
import PhotosUI
import CoreTransferable
import SwiftUI

/// The open-phone view: a desk scattered with prints. New pictures drop in and develop before your eyes.
struct ScrapbookView: View {
    @State private var model: ScrapbookModel
    @State private var selected: PhotoRecord?
    @State private var showingTidy = false
    /// The camera bag and shelf: which cameras are carried, and how each is set up.
    @State private var showingBag = false
    @State private var showingCredits = UserDefaults.standard.bool(forKey: "aboutFirst")
    @State private var solo: PhotoRecord?
    @State private var presentedSolo: Set<UUID> = []
    /// True once a lone new print has come out of its slot. Until then the desk waits, so the print is the first thing seen.
    @State private var soloFedOut = false
    @State private var cameFromSlot = false
    /// A camera whose pictures alone are on show, or nil for everything.
    @State private var filter: String?
    @State private var starredOnly = false
    @State private var held: UUID?
    @State private var binOne: UUID?
    /// True from the moment a held print shows its menu until that finger has let go.
    @State private var liftingFromHold = false
    /// When the finger that held a print came away. A tap anywhere after that puts the menu away.
    @State private var holdLetGo: Date?
    /// Picking several prints at once, to save or bin them together.
    @State private var selecting = false
    @State private var picked: Set<UUID> = []
    /// How wide a print lies in the drawer, remembered. A pinch on the desk changes it.
    // Two across on an upright phone, until somebody pinches them to another size.
    @AppStorage("printWidth") private var printWidth = 160.0
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var pinching = 1.0
    private static let smallest = 84.0, largest = 430.0
    /// Where each print lies on the desk, for sweeping a finger across several to pick them.
    @State private var places = Places()
    /// A sweep under way: the print it began on, what was picked before it, and whether it picks or unpicks.
    @State private var sweep: (from: UUID, before: Set<UUID>, picks: Bool)?
    @State private var confirmingBin = false
    @State private var batchMessage: String?
    @State private var importNote: String?
    /// Pictures chosen from the phone's own library, on their way to being printed.
    @State private var broughtIn: [PhotosPickerItem] = []

    /// The camera lying among the prints that has just been picked up to look at.
    @State private var turnedUp: CameraSpec?
    @Environment(\.backToCamera) private var backToCamera
    private let cameras: CameraModel?

    /// What is about to be deleted: the one print held, or everything picked.
    private var binning: [PhotoRecord] { model.records.filter { binOne == $0.id || (binOne == nil && picked.contains($0.id)) } }
    private var binQuestion: String { DeleteWords.question(binning) }
    private var binAnswer: String { DeleteWords.answer(binning) }
    private static func announce(_ camera: CameraSpec) {
        UIAccessibility.post(notification: .screenChanged, argument: "You found the \(camera.name)")
    }

    /// "From 2001. Four shades of green in big even dots."
    private static func story(of camera: CameraSpec) -> String {
        let trait: String = camera.trait.prefix(1).uppercased() + camera.trait.dropFirst()
        return "From \(camera.era). \(trait)."
    }

    init(library: PhotoLibrary, cameras: CameraModel? = nil) {
        _model = State(initialValue: ScrapbookModel(library: library))
        self.cameras = cameras
    }

    var body: some View {
        desk
        .alert(binQuestion, isPresented: $confirmingBin) {
            Button(binAnswer, role: .destructive) {
                let chosen = model.records.filter { binOne == $0.id || (binOne == nil && picked.contains($0.id)) }
                binOne = nil
                Task {
                    for record in chosen { await model.delete(record) }
                    picked = []
                    batchMessage = nil
                }
            }
            Button("Cancel", role: .cancel) { binOne = nil }
        }
        .task(id: model.records, priority: .background) {
            await model.tidy()
        }
        .sheet(isPresented: $showingTidy) { TidyView(model: model) }
        .sheet(isPresented: $showingCredits) { CreditsNote() }
        .onAppear { Feedback.drawer() }
        .task { await reloadWhenLockScreenShotsArrive() }
        .task {
            await model.reload()
            #if DEBUG
            await debugSetUp()
            #endif
            await model.watch()
        }
        .overlay {
            // Looking at a picture is picking its print up off the desk, not going to another screen.
            if let selected {
                PrintViewer(start: selected, model: model, filter: filter, starredOnly: starredOnly, fromSlot: cameFromSlot) {
                    self.selected = nil
                    cameFromSlot = false
                }
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
            }
        }
        .overlay {
            if showingBag {
                CameraBagView(model: model, cameras: cameras) {
                    withAnimation(.easeIn(duration: 0.2)) { showingBag = false }
                }
                .transition(.opacity)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
            }
        }
        .statusBarHidden()
        // The last print from a camera gone: its label must not leave the drawer showing bare wood.
        .onChange(of: model.records.count) { _, _ in
            if let filter, !model.records.contains(where: { $0.cameraID == filter }) { self.filter = nil }
        }
        .onChange(of: model.records.filter { $0.starred == true }.map(\.id)) { _, stars in
            if starredOnly && stars.isEmpty { starredOnly = false }
        }
    }

    /// The desk with everything lying on it. Apart from `body` so that each stays quick for the compiler to check.
    private var desk: some View {
        ZStack {
            Desk()
            if model.loaded, model.records.isEmpty {
                EmptyDrawer()
            } else {
                let waitingForSolo = model.soloArrival.map { !presentedSolo.contains($0.id) } ?? false
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(days, id: \.day) { group in
                            Text(group.title).modifier(Taped(tape: .blue, size: 12, lean: -0.8))
                                .padding(.leading, 26)
                                .accessibilityAddTraits(.isHeader)
                            // Pinched larger or smaller, the prints are dealt out again to fit: more in a row, or fewer and bigger.
                            let size = min(Self.largest, max(Self.smallest, printWidth * pinching))
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: size, maximum: size * 1.37), spacing: 12)], alignment: .leading, spacing: 18) {
                                ForEach(group.records) { record in
                                    Button {
                                        if selecting {
                                            if picked.contains(record.id) { picked.remove(record.id) } else { picked.insert(record.id) }
                                        } else if liftingFromHold {
                                            // The finger that held the print is only now letting go: the menu stays.
                                            liftingFromHold = false
                                        } else if held == nil {
                                            held = nil
                                            selected = record
                                        } else {
                                            held = nil
                                        }
                                    } label: {
                                        PrintCard(record: record, image: model.thumbnails[record.id], showsStar: true)
                                            .overlay(alignment: .topTrailing) {
                                                if selecting {
                                                    // A grease-pencil tick in the corner of each one picked.
                                                    let on = picked.contains(record.id)
                                                    ZStack {
                                                        Circle().fill(on ? Color(red: 0.91, green: 0.78, blue: 0.29) : Color.black.opacity(0.35))
                                                        Circle().strokeBorder(.white, lineWidth: 2)
                                                        if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(.black) }
                                                    }
                                                    .frame(width: 26, height: 26).padding(10)
                                                }
                                            }
                                    }
                                    // Named before the menu is laid over it, so the menu's buttons keep their own names.
                                    .accessibilityIdentifier("photo")
                                    .accessibilityLabel("\(record.isVideo ? "Video" : "Photo") taken \(record.capturedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .overlay(alignment: .bottom) {
                                        if held == record.id && !selecting { holdMenu(record).fixedSize().offset(y: 32).zIndex(10) }
                                    }
                                    .accessibilityAddTraits(selecting && picked.contains(record.id) ? .isSelected : [])
                                    .buttonStyle(PrintPress(held: {
                                        guard !selecting else { return }
                                        held = record.id
                                        liftingFromHold = true
                                        holdLetGo = nil
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    }, letGo: {
                                        holdLetGo = .now
                                        // If letting go did not count as a tap, the next real tap must not be swallowed.
                                        Task { try? await Task.sleep(for: .milliseconds(250)); liftingFromHold = false }
                                    }))
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("desk")) } action: { places.frames[record.id] = $0 }
                                    // Tipped into a drawer: each crooked and off its mark, corners lapping over their neighbours.
                                    .rotationEffect(.degrees(Tilted.angle(for: record.id) * 1.5))
                                    .offset(Tilted.nudge(for: record.id))
                                    // A lone new picture is presented on its own first, and only then takes its place here.
                                    .opacity(solo?.id == record.id ? 0 : 1)
                                    .modifier(Arrival(isFresh: model.fresh.contains(record.id) && solo?.id != record.id && !presentedSolo.contains(record.id),
                                                      order: freshOrder(record.id),
                                                      // The developing haze lies over the picture only: not the paper
                                                      // border, the writing space, or a video's film edges.
                                                      // Only film comes up in the chemistry. A digital print arrives finished.
                                                      develops: !record.isVideo && ["instant", "bw-rangefinder"].contains(record.cameraID),
                                                      writingSpace: record.cameraID == "instant" || record.caption != nil ? 30 : 7) {
                                        model.settled(record.id)
                                    })
                                    .zIndex(held == record.id ? 100 : (model.fresh.contains(record.id) ? 2 : Double(record.id.uuid.7) / 255))
                                    .task { await model.loadThumbnail(for: record) }
                                }
                            }
                            .padding(.horizontal, 26)
                            .padding(.bottom, 8)
                        }
                    }
                    .padding(.top, 74).padding(.bottom, 30)
                    .safeAreaPadding(.top, Device.hasHinge ? 0 : 34)
                    .coordinateSpace(.named("desk"))
                    // While picking, a finger swept sideways across the prints picks every one from the first
                    // to wherever it has got to, as in Photos. Up and down still scrolls.
                    .gesture(SweepRecognizer(enabled: selecting, changed: { start, here in
                        let order = days.flatMap { $0.records.map(\.id) }
                        if sweep == nil {
                            guard let first = places.print(at: start, among: order) else { return }
                            sweep = (first, picked, !picked.contains(first))
                        }
                        guard let sweep, let here = places.print(at: here, among: order),
                              let a = order.firstIndex(of: sweep.from), let b = order.firstIndex(of: here) else { return }
                        let swept = Set(order[min(a, b)...max(a, b)])
                        let now = sweep.picks ? sweep.before.union(swept) : sweep.before.subtracting(swept)
                        if now != picked {
                            picked = now
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                    }, ended: { sweep = nil }))
                }
                .onScrollPhaseChange { _, phase in
                    if phase != .idle { held = nil }
                }
                .scrollDisabled(sweep != nil)
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { value in
                        guard selected == nil, solo == nil else { return }
                        withAnimation(.spring(duration: 0.3, bounce: 0.15)) { pinching = value.magnification }
                    }
                    .onEnded { value in
                        guard selected == nil, solo == nil else { pinching = 1; return }
                        let settled = min(Self.largest, max(Self.smallest, printWidth * value.magnification))
                        // Carried over in one step, so the prints do not shift as the fingers lift.
                        var still = Transaction()
                        still.disablesAnimations = true
                        withTransaction(still) { printWidth = settled; pinching = 1 }
                        UISelectionFeedbackGenerator().selectionChanged()
                    })
                .accessibilityAction(named: "Larger prints") { withAnimation { printWidth = min(Self.largest, printWidth * 1.4) } }
                .accessibilityAction(named: "Smaller prints") { withAnimation { printWidth = max(Self.smallest, printWidth / 1.4) } }
                // The slot a lone new print comes out of takes the title's place while it is out.
                .overlay(alignment: .top) { titleBar.opacity(solo == nil ? 1 : 0).animation(.easeOut(duration: 0.3), value: solo?.id) }
                .opacity(waitingForSolo && !soloFedOut ? 0 : 1)
                .animation(.easeOut(duration: 0.5), value: soloFedOut)
            }
        }
        // A tap anywhere puts a held print's menu away. A moment later, so one of the menu's own buttons
        // has done its work first.
        .simultaneousGesture(TapGesture().onEnded {
            guard held != nil, let at = holdLetGo, Date().timeIntervalSince(at) > 0.3 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { held = nil }
        })
        .overlay {
            if let solo {
                SoloArrival(record: solo, image: model.large[solo.id] ?? model.thumbnails[solo.id], fed: { soloFedOut = true }, edit: {
                    presentedSolo.insert(solo.id)
                    model.settled(solo.id)
                    soloFedOut = false
                    // The same print carries on to the bench: one goes and the other is there in the same instant.
                    var instant = Transaction()
                    instant.disablesAnimations = true
                    withTransaction(instant) {
                        cameFromSlot = true
                        selected = solo
                        self.solo = nil
                    }
                }) {
                    presentedSolo.insert(solo.id)
                    soloFedOut = false
                    model.settled(solo.id)
                    withAnimation(.spring(duration: 0.4, bounce: 0.3)) { self.solo = nil }
                }
                .task { await model.loadLarge(for: solo) }
                .transition(.opacity)
            }
        }
        .onChange(of: model.soloArrival?.id) { _, id in
            // Decided once per look at the desk: later arrivals while one is being shown join the grid as usual.
            if solo == nil, id != nil { solo = model.soloArrival }
        }
        .overlay(alignment: .bottomTrailing) {
            if !selecting, solo == nil {
                // Said in full where there is room; shorter on an upright phone, so none runs off the edge.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { drawerLabels(short: false) }
                    HStack(spacing: 8) { drawerLabels(short: true) }
                }
                .padding(16)
            }
        }
        // A camera nobody has noticed yet, lying in the corner of the drawer.
        .overlay(alignment: .bottomLeading) {
            if !selecting, solo == nil, turnedUp == nil, let cameras, let lying = Finds.shared.lying(pictures: model.records.count) {
                Button {
                    Feedback.print()
                    // Picked up is found, and in hand: nothing more has to be pressed before it can be used.
                    Finds.shared.keep(lying.id)
                    cameras.select(lying.id)
                    withAnimation(.spring(duration: 0.5, bounce: 0.3)) { turnedUp = lying }
                } label: {
                    VStack(spacing: 7) {
                        FoundCamera(camera: lying, model: cameras, width: widthClass == .compact ? 140 : 190)
                        Text("WHAT'S THIS?").modifier(Taped(tape: .red, size: 11, lean: 0))
                    }
                    // The camera itself is the button, not only the label under it.
                    .contentShape(Rectangle())
                    .rotationEffect(.degrees(-7))
                }
                .buttonStyle(PrintPress())
                // On a narrow screen it lies above the row of labels, never across them.
                .padding(.leading, 20).padding(.bottom, widthClass == .compact ? 70 : 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityLabel("Something is lying in the drawer")
            }
        }
        .overlay {
            if let turnedUp, let cameras {
                ZStack {
                    Color.black.opacity(0.86).ignoresSafeArea()
                    VStack(spacing: 16) {
                        Text("YOU FOUND THE \(turnedUp.name.uppercased())").modifier(Taped(tape: .red, size: 17, lean: -1))
                        FoundCamera(camera: turnedUp, model: cameras, width: widthClass == .compact ? 320 : 520)
                        Text(Self.story(of: turnedUp))
                            .font(.custom("AvenirNext-Medium", size: 16)).foregroundStyle(.white.opacity(0.85))
                        Button("GOT IT") {
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            withAnimation(.easeIn(duration: 0.25)) { self.turnedUp = nil }
                        }
                        .buttonStyle(LabelTape(tape: .green, size: 16, lean: 0.6))
                        Text(Device.say(duo: "Close the phone to use it.", phone: "Press CAMERA to use it.", pad: "Press CAMERA to use it."))
                            .font(.custom("AvenirNext-Medium", size: 14)).foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(24)
                }
                .transition(.opacity)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .onAppear { Self.announce(turnedUp) }
            }
        }
        .onChange(of: broughtIn) { _, items in
            guard !items.isEmpty else { return }
            broughtIn = []
            Task {
                var missed = 0
                for item in items {
                    guard let data = try? await item.loadTransferable(type: Data.self),
                          await model.bringIn(data, fileExtension: item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg",
                                              camera: Feedback.camera) != nil else { missed += 1; continue }
                }
                // Said, never passed over: a picture still in iCloud with no signal is the usual reason.
                guard missed > 0 else { return }
                let note = missed == items.count && missed == 1 ? "That picture could not be brought in."
                                                                : "\(missed) of \(items.count) could not be brought in."
                importNote = note
                UIAccessibility.post(notification: .announcement, argument: note)
                try? await Task.sleep(for: .seconds(4))
                if importNote == note { importNote = nil }
            }
        }
        .overlay(alignment: .top) {
            if let importNote {
                Text(importNote).font(.custom("AvenirNext-DemiBold", size: 14)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.black.opacity(0.78), in: Capsule())
                    .padding(.top, 12)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: importNote)
        .overlay(alignment: .bottom) {
            if selecting {
                VStack(spacing: 8) {
                    if let batchMessage {
                        Text(batchMessage).font(.custom("AvenirNext-DemiBold", size: 14)).foregroundStyle(Self.ink)
                    }
                    Text(picked.isEmpty ? "Tap or sweep to pick" : "\(picked.count) picked")
                        .font(.custom("AvenirNext-DemiBold", size: 15)).foregroundStyle(Self.ink)
                    HStack(spacing: 12) {
                        Button("SAVE TO PHOTOS") {
                            let chosen = model.records.filter { picked.contains($0.id) }
                            Task {
                                var saved = 0
                                for record in chosen where await model.saveToPhotos(record) { saved += 1 }
                                batchMessage = saved == chosen.count ? "Saved \(saved) to Photos." : "Saved \(saved) of \(chosen.count). Check Photos access in Settings."
                            }
                        }
                        .buttonStyle(LabelTape(tape: .green, size: 14, lean: -0.6)).disabled(picked.isEmpty).opacity(picked.isEmpty ? 0.4 : 1)
                        .accessibilityLabel("Save the picked ones to Photos")
                        Button(ScrapbookModel.starChoice(model.records.filter { picked.contains($0.id) }) || picked.isEmpty ? "STAR" : "UNSTAR") {
                            let ids = picked
                            Task { await model.setStars(ids) }
                        }
                        .buttonStyle(LabelTape(tape: .green, size: 14)).disabled(picked.isEmpty).opacity(picked.isEmpty ? 0.4 : 1)
                        Button("DELETE") { confirmingBin = true }
                            .buttonStyle(LabelTape(tape: .red, size: 14, lean: 0.8)).disabled(picked.isEmpty).opacity(picked.isEmpty ? 0.4 : 1)
                            .accessibilityLabel("Delete the picked ones")
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(Color(red: 0.86, green: 0.74, blue: 0.56), in: RoundedRectangle(cornerRadius: 8))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // These two are functions, not closures in `body`, so that `body` stays quick for the compiler to check.
    private func reloadWhenLockScreenShotsArrive() async {
        for await _ in NotificationCenter.default.notifications(named: LockScreenShots.arrived).map({ _ in () }) {
            await model.reload()
        }
    }

    #if DEBUG
    /// Launch arguments that set the drawer up for a simulator screenshot.
    private func debugSetUp() async {
        // `-bringIn <folder>` prints every picture in a folder, each as the camera its name ends with
        // (`01__toy.jpg`), for filling the drawer before a screenshot.
        if let folder = UserDefaults.standard.string(forKey: "bringIn"),
           let names = try? FileManager.default.contentsOfDirectory(atPath: folder).sorted() {
            for name in names where name.hasSuffix(".jpg") {
                let camera = name.dropLast(4).components(separatedBy: "__").last ?? "pink-compact"
                if let data = FileManager.default.contents(atPath: folder + "/" + name) {
                    await model.bringIn(data, fileExtension: "jpg", camera: camera)
                }
            }
        }
        // `-starFirst YES` stars the first print for a simulator screenshot.
        if UserDefaults.standard.bool(forKey: "starFirst"), let first = model.records.first { await model.setStar(first.id, to: true) }
        // `-holdFirst YES` opens the first print's menu for a simulator screenshot.
        if UserDefaults.standard.bool(forKey: "holdFirst"), let first = model.records.first {
            model.settled(first.id)
            solo = nil
            held = first.id
        }
        // `-selectFirst YES` picks the first print in select mode for a simulator screenshot.
        if UserDefaults.standard.bool(forKey: "selectFirst"), let first = model.records.first {
            model.settled(first.id)
            solo = nil
            picked = [first.id]
            selecting = true
        }
        // `-tidyFirst YES` opens Tidy for a simulator screenshot.
        if UserDefaults.standard.bool(forKey: "tidyFirst") { showingTidy = true }
        // `-bagFirst YES` opens the camera bag for a simulator screenshot.
        if UserDefaults.standard.bool(forKey: "bagFirst") { showingBag = true }
        // `-viewFirst YES` picks up the first print straight away, for checking the viewer in the simulator.
        if UserDefaults.standard.bool(forKey: "viewFirst") { selected = model.records.first }
        // `-backFirst YES` picks up the first print turned over for simulator screenshots.
        if UserDefaults.standard.bool(forKey: "backFirst") { selected = model.records.first }
        // `-arrive <camera id>` plays that camera's print arriving on its own, for checking each entrance.
        if let id = UserDefaults.standard.string(forKey: "arrive") { solo = model.records.first { $0.cameraID == id } }
        // `-turnedUp YES` shows the camera lying in the drawer as just picked up.
        if UserDefaults.standard.bool(forKey: "turnedUp") { turnedUp = Finds.shared.lying(pictures: model.records.count) }
    }
    #endif

    @ViewBuilder private func holdMenu(_ record: PhotoRecord) -> some View {
        HStack(spacing: 4) {
            Button(record.starred == true ? "UNSTAR" : "STAR") {
                held = nil
                Task { await model.setStar(record.id, to: record.starred != true) }
            }.buttonStyle(LabelTape(tape: .green, size: 11))
            if let image = model.thumbnails[record.id] {
                ShareLink(item: PrintOnPaper(record: record, image: image), preview: SharePreview("A print from the drawer", image: Image(decorative: image, scale: 1))) { Text("SHARE") }
                    .buttonStyle(LabelTape(size: 11))
                    .simultaneousGesture(TapGesture().onEnded { held = nil })
            } else {
                Button("SHARE") { }.buttonStyle(LabelTape(size: 11)).disabled(true)
            }
            Button("SELECT") { held = nil; picked = [record.id]; selecting = true }
                .buttonStyle(LabelTape(tape: .blue, size: 11))
            Button("DELETE") { held = nil; binOne = record.id; confirmingBin = true }
                .buttonStyle(LabelTape(tape: .red, size: 11))
        }
    }

    private static let ink = Color(red: 0.25, green: 0.16, blue: 0.09)

    /// The labels along the bottom of the drawer: back to the camera, the bag, bringing pictures in, and about.
    @ViewBuilder private func drawerLabels(short: Bool) -> some View {
        if let backToCamera {
            Button("‹ CAMERA") { backToCamera() }
                .buttonStyle(LabelTape(tape: .red, size: 14, lean: 0.6))
                .accessibilityLabel("Back to the camera")
        }
        Button(short ? "BAG" : "CAMERA BAG") { withAnimation(.easeOut(duration: 0.25)) { showingBag = true } }
            .buttonStyle(LabelTape(tape: .blue, size: 11, lean: -0.6))
            .accessibilityLabel("Camera bag: choose which cameras to carry and set each one up")
        // Any picture already on the phone can be printed by the camera in hand, then reprinted as any other.
        PhotosPicker(selection: $broughtIn, maxSelectionCount: 12, matching: .images) {
            Text("+ FROM PHOTOS").modifier(Taped(size: 11, lean: 0.8))
        }
        .accessibilityLabel("Print pictures from Photos")
        Button("ABOUT") { showingCredits = true }
            .buttonStyle(LabelTape(size: 11, lean: -1))
            .accessibilityLabel("About and credits")
    }

    /// The name, the count, and a strip of labels for looking at one camera's pictures at a time.
    private var titleBar: some View {
        // One row on a wide screen. On a narrow one, the name and count above and the labels below.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                titleAndCount
                Spacer(minLength: 8)
                filters.frame(maxWidth: 440)
                tidyButton
                selectButton
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    titleAndCount
                    Spacer(minLength: 8)
                    tidyButton
                    selectButton
                }
                filters
            }
            // An upright phone: the count goes down beside the labels, so the name and buttons keep their margins.
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    title
                    Spacer(minLength: 6)
                    tidyButton
                    selectButton
                }
                HStack(spacing: 2) {
                    count
                    filters
                }
            }
        }
        .foregroundStyle(Self.ink)
        .padding(.horizontal, 26).padding(.top, 10).padding(.bottom, 14)
        .background(LinearGradient(stops: [.init(color: Color(red: 0.78, green: 0.64, blue: 0.46), location: 0.55),
                                           .init(color: Color(red: 0.78, green: 0.64, blue: 0.46).opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .top))
    }

    @ViewBuilder private var titleAndCount: some View {
        title
        count
    }

    // Handwriting is kept for what is written on prints. Everything else is label tape or plain type.
    private var title: some View {
        Text("HANDMEDOWN").modifier(Taped(tape: .red, size: 17, lean: -1.2))
            .accessibilityLabel("HandMeDown")
    }

    private var count: some View {
        Text(summary).font(.custom("AvenirNext-Medium", size: 14)).fixedSize()
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var filters: some View {
        if camerasUsed.count > 1 || model.records.contains(where: { $0.starred == true }) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button("ALL \(model.records.count)") { withAnimation(.snappy) { filter = nil; starredOnly = false } }
                        .buttonStyle(LabelTape(tape: filter == nil && !starredOnly ? .green : .black, size: 12))
                        .accessibilityLabel("Show everything")
                    if model.records.contains(where: { $0.starred == true }) {
                        Button("STARRED \(model.records.filter { $0.starred == true }.count)") {
                            withAnimation(.snappy) { starredOnly.toggle(); filter = nil }
                        }
                        .buttonStyle(LabelTape(tape: starredOnly ? .green : .black, size: 12))
                    }
                    ForEach(camerasUsed) { camera in
                        Button("\((camera.name.split(separator: " ").first.map(String.init) ?? camera.name).uppercased()) \(model.records.filter { $0.cameraID == camera.id }.count)") {
                            withAnimation(.snappy) { filter = filter == camera.id ? nil : camera.id; starredOnly = false }
                        }
                        .buttonStyle(LabelTape(tape: filter == camera.id ? .green : .black, size: 12))
                        .accessibilityLabel("Show only the \(camera.name)")
                    }
                }
                .padding(.vertical, 6).padding(.horizontal, 14)
            }
            .mask(EdgeFade())
        }
    }

    @ViewBuilder private var tidyButton: some View {
        if !model.tidyMoments.isEmpty || !model.tidyRejects.isEmpty {
            Button("TIDY") { held = nil; showingTidy = true }
                .buttonStyle(LabelTape(tape: .green, size: 12, lean: -0.6))
        }
    }

    private var selectButton: some View {
        Button(selecting ? "DONE" : "SELECT") {
            held = nil
            withAnimation(.snappy) {
                selecting.toggle()
                picked = []
            }
        }
        .buttonStyle(LabelTape(tape: selecting ? .green : .blue, size: 12, lean: 0.8))
        .accessibilityLabel(selecting ? "Stop selecting" : "Select pictures")
    }

    private var camerasUsed: [CameraSpec] {
        let used = Set(model.records.map(\.cameraID))
        return CameraCatalog.all.filter { used.contains($0.id) }
    }

    /// The pictures on show, a day at a time, newest day first.
    private var days: [(day: Date, title: String, records: [PhotoRecord])] {
        let calendar = Calendar.current
        let shown = model.records.filter { (filter == nil || $0.cameraID == filter) && (!starredOnly || $0.starred == true) }
        let grouped = Dictionary(grouping: shown) { calendar.startOfDay(for: $0.capturedAt) }
        return grouped.keys.sorted(by: >).map { day in
            let title = calendar.isDateInToday(day) ? "TODAY" : calendar.isDateInYesterday(day) ? "YESTERDAY"
                : day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()).uppercased()
            return (day, title, grouped[day] ?? [])
        }
    }

    private var summary: String {
        let videos = model.records.filter(\.isVideo).count, photos = model.records.count - videos
        var parts: [String] = []
        if photos > 0 { parts.append("\(photos) picture\(photos == 1 ? "" : "s")") }
        if videos > 0 { parts.append("\(videos) video\(videos == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    /// Fresh pictures land one after another, oldest of the new ones first, so the newest lands last, on top.
    private func freshOrder(_ id: UUID) -> Int {
        let fresh = model.records.filter { model.fresh.contains($0.id) }.reversed().map(\.id)
        return fresh.firstIndex(of: id) ?? 0
    }
}

/// A warm desk top for the prints to lie on.
struct Desk: View {
    var body: some View {
        ZStack {
            Color(red: 0.71, green: 0.52, blue: 0.33)
            // The bottom of a wooden drawer: boards running across, each its own shade, with grain that
            // wanders and the odd knot. Drawn once from a fixed seed, so it is the same wood every time.
            Canvas { context, size in
                var state: UInt32 = 0xDE5C_7A61
                func next() -> Double { state = state &* 1_664_525 &+ 1_013_904_223; return Double(state >> 8) / Double(1 << 24) }
                var top: CGFloat = -20
                while top < size.height {
                    let height = 120 + CGFloat(next()) * 70
                    let board = CGRect(x: 0, y: top, width: size.width, height: height)
                    // Each board a little lighter, darker, redder or yellower than its neighbours.
                    let shade = next() - 0.5, warm = next() - 0.5
                    context.fill(Path(board), with: .color(Color(red: 0.74 + shade * 0.10 + warm * 0.04, green: 0.55 + shade * 0.09,
                                                                 blue: 0.35 + shade * 0.07 - warm * 0.04)))
                    // Grain: long lines that drift up and down along the board, some pale, some dark.
                    var y = top + 2
                    while y < top + height - 2 {
                        let pale = next() > 0.55, strength = 0.03 + next() * 0.09
                        let swing = 1.5 + next() * 5, length = 260 + next() * 520, phase = next() * 6.28
                        var line = Path()
                        var x: CGFloat = -10
                        line.move(to: CGPoint(x: x, y: y + CGFloat(sin(phase)) * swing))
                        while x < size.width + 10 {
                            x += 24
                            line.addLine(to: CGPoint(x: x, y: y + CGFloat(sin(Double(x) / length * 6.28 + phase) * swing)))
                        }
                        context.stroke(line, with: .color(pale ? Color.white.opacity(strength * 0.8) : Color(red: 0.30, green: 0.16, blue: 0.06).opacity(strength)),
                                       lineWidth: 0.6 + CGFloat(next()) * 1.6)
                        y += 2.5 + CGFloat(next()) * 7
                    }
                    // About one board in three has a knot: dark at the heart, with rings round it.
                    if next() > 0.62 {
                        // Kept out of the top-left corner, where the drawer's name is taped.
                        let centre = CGPoint(x: (0.3 + CGFloat(next()) * 0.7) * size.width, y: top + height * (0.3 + CGFloat(next()) * 0.4))
                        let wide = 16 + CGFloat(next()) * 16
                        // The grain bends round a knot unevenly: a few rings, none quite centred, none the same weight.
                        for ring in 0..<3 {
                            let grow = CGFloat(ring) * 7 + CGFloat(next()) * 3
                            let off = CGSize(width: (CGFloat(next()) - 0.5) * 6, height: (CGFloat(next()) - 0.5) * 3)
                            let oval = CGRect(x: centre.x + off.width - wide - grow * 2.2, y: centre.y + off.height - wide * 0.4 - grow * 0.7,
                                              width: (wide + grow * 2.2) * 2, height: (wide * 0.4 + grow * 0.7) * 2)
                            context.stroke(Path(ellipseIn: oval), with: .color(Color(red: 0.28, green: 0.14, blue: 0.05).opacity(0.13 - Double(ring) * 0.03)),
                                           lineWidth: 0.6 + CGFloat(next()))
                        }
                        context.fill(Path(ellipseIn: CGRect(x: centre.x - wide * 0.55, y: centre.y - wide * 0.22, width: wide * 1.1, height: wide * 0.44)),
                                     with: .color(Color(red: 0.24, green: 0.12, blue: 0.05).opacity(0.5)))
                    }
                    // The joint between boards: a dark line with the next board's edge catching the light under it.
                    context.fill(Path(CGRect(x: 0, y: top + height - 1.5, width: size.width, height: 1.5)), with: .color(Color(red: 0.20, green: 0.10, blue: 0.04).opacity(0.55)))
                    context.fill(Path(CGRect(x: 0, y: top + height, width: size.width, height: 1)), with: .color(.white.opacity(0.14)))
                    top += height
                }
            }
            // The drawer's sides keep the light off the edges.
            RadialGradient(colors: [.clear, .black.opacity(0.34)], center: .center, startRadius: 220, endRadius: 820)
            LinearGradient(stops: [.init(color: .black.opacity(0.30), location: 0), .init(color: .clear, location: 0.10),
                                   .init(color: .clear, location: 0.93), .init(color: .black.opacity(0.22), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .drawingGroup()
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A stable small rotation for each print, so the desk looks hand-scattered but does not reshuffle.
enum Tilted {
    /// A few points off the grid in some direction, the same every time for a given print.
    static func nudge(for id: UUID) -> CGSize {
        CGSize(width: (Double(id.uuid.2 ^ id.uuid.9) / 255 - 0.5) * 18, height: (Double(id.uuid.4 ^ id.uuid.13) / 255 - 0.5) * 20)
    }

    static func angle(for id: UUID) -> Double {
        let byte = id.uuid.0 ^ id.uuid.5 ^ id.uuid.11
        let angle = (Double(byte) / 255 - 0.5) * 7
        // Never dead square: among crooked prints, a straight one looks like a mistake.
        return abs(angle) < 0.8 ? (angle < 0 ? -0.8 : 0.8) : angle
    }
}

/// One picture as a physical print. Instant-camera pictures get the deep bottom border; videos get a strip of film.
struct PrintCard: View {
    let record: PhotoRecord
    var image: CGImage?
    var large = false
    /// Changes being tried in the editor, shown at once while the real print is redrawn.
    var tweak = Tweak()
    /// The picture being pushed about and pinched inside its frame, before the crop is redrawn.
    var pan = CGSize.zero
    var pinch: CGFloat = 1
    /// The picture with nothing cropped off, and the part of it (in fractions) that the print shows. While
    /// the picture is being pushed about, this is what moves under the frame, so nothing blank comes into view.
    var whole: CGImage?
    var window: CGRect?
    /// What sits in the writing space when the print is in hand: the words, a pen, and a corner to turn it by.
    var strip: AnyView?
    /// Whether a starred print wears its star. Not on a print being shared or saved.
    var showsStar = false

    @Environment(\.developing) private var developing
    private var isInstant: Bool { record.lookID == "instant" }
    /// The paper this camera's pictures come back on.
    private var paper: Paper { Paper.stock(for: record) }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(white: 0.82)
                if image != nil, let whole, let window, window.width > 0, window.height > 0 {
                    GeometryReader { frame in
                        let size = CGSize(width: frame.size.width / window.width * pinch, height: frame.size.height / window.height * pinch)
                        // Where the whole picture's centre lies from the frame's, and never so far that an edge comes inside.
                        let roomX = max(0, (size.width - frame.size.width) / 2), roomY = max(0, (size.height - frame.size.height) / 2)
                        let x = min(roomX, max(-roomX, (0.5 - window.midX) * size.width + pan.width))
                        let y = min(roomY, max(-roomY, (0.5 - window.midY) * size.height + pan.height))
                        Image(decorative: whole, scale: 1).resizable()
                            .frame(width: size.width, height: size.height)
                            .position(x: frame.size.width / 2 + x, y: frame.size.height / 2 + y)
                        // The date stays in its corner while the picture moves under it, as it will be printed.
                        if record.dateStampOn, CameraCatalog.camera(id: record.lookID).hasDateStamp,
                           let stamp = DateStamp.alone(for: record.capturedAt, digitHeight: 40) {
                            let height = frame.size.height * 0.034
                            Image(decorative: stamp, scale: 1).resizable().interpolation(.none)
                                .frame(width: height * CGFloat(stamp.width) / CGFloat(stamp.height), height: height)
                                .position(x: frame.size.width * 0.96 - height * CGFloat(stamp.width) / CGFloat(stamp.height) / 2,
                                          y: frame.size.height * 0.96 - height / 2)
                        }
                    }
                } else if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                        .scaleEffect(pinch)
                        .offset(pan)
                }
                if record.isVideo, !large {
                    Image(systemName: "play.fill")
                        .font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                        .padding(14).background(.black.opacity(0.45), in: Circle())
                }
            }
            .aspectRatio(shape, contentMode: .fit)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: record.isVideo ? 0 : paper.pictureCorner, style: .continuous))
            .overlay { if !record.isVideo { PaperOverPicture(paper: paper) } }
            // The star is on the picture itself, so it is always on the print, wherever the print lies.
            .overlay(alignment: .topLeading) {
                if showsStar, record.starred == true {
                    PencilStar().frame(width: large ? 30 : 22, height: large ? 30 : 22).padding(large ? 8 : 4).allowsHitTesting(false)
                }
            }
            // The developing haze is laid on the picture itself, so it is the picture's size and in the
            // picture's place whatever the paper round it is doing.
            .overlay { if let developing { Veil(progress: developing.progress, cool: developing.cool).allowsHitTesting(false) } }
            .overlay(alignment: .bottomTrailing) {
                if record.isVideo, let duration = record.duration {
                    Text(String(format: "%d:%02d", Int(duration) / 60, Int(duration) % 60))
                        .font(.caption2.monospacedDigit().weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.55), in: Capsule())
                        .padding(5)
                }
            }
            // The writing space takes its width from the picture, so the paper is never wider than the print.
            .padding(.bottom, hasCaption ? (large ? 44 : 30) : 0)
            .overlay(alignment: .bottom) {
                if let strip {
                    strip.frame(height: 44)
                } else if hasCaption {
                    Text(caption)
                        .font(.custom(record.isVideo ? "Noteworthy-Bold" : paper.font, size: (large ? 17 : 12) * (paper.font.hasPrefix("Courier") ? 0.82 : 1)))
                        .foregroundStyle(record.isVideo ? Color(white: 0.85) : paper.ink)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .padding(.horizontal, 6)
                        .frame(height: large ? 44 : 30)
                }
            }
        }
        .padding(.horizontal, record.isVideo ? 14 : paper.side)
        .padding(.top, record.isVideo ? 7 : paper.top)
        .padding(.bottom, hasCaption ? 0 : (record.isVideo ? 7 : paper.top))
        .overlay(alignment: .top) {
            // What the printer itself put in the margin.
            if !record.isVideo, let imprint = paper.imprint {
                Text(imprint).font(.custom("Courier-Bold", size: large ? 7 : 5)).tracking(large ? 2 : 1.2)
                    .foregroundStyle(paper.ink.opacity(0.55)).frame(height: paper.top).accessibilityHidden(true)
            }
        }
        .background {
            if record.isVideo {
                // Film: dark, with sprocket holes down both sides.
                ZStack {
                    Color(white: 0.10)
                    HStack {
                        sprockets
                        Spacer()
                        sprockets
                    }
                    .padding(.horizontal, 3.5)
                }
            } else {
                PaperSheet(paper: paper, seed: record.id.uuid.3)
            }
        }
        // Marks of handling lie over picture and paper alike, and stop at the sheet's own edge.
        .overlay {
            if !record.isVideo, paper.worn > 0.5 {
                PaperWear(paper: paper, seed: record.finishSeed ?? record.id.uuid.5).clipShape(PaperEdge(paper: paper, seed: record.id.uuid.3))
            }
        }
        .overlay(alignment: .top) {
            if !record.isVideo, paper.taped { let seed = record.finishSeed ?? record.id.uuid.6
                // Never stuck in quite the same place twice.
                MaskingTape(seed: seed, large: large).offset(x: (CGFloat(seed % 11) - 5) * (large ? 9 : 4.5), y: large ? -11 : -5.5) }
        }
        // One flat sheet before any shadow falls: otherwise, drawn to a picture for sharing, the photo and the
        // writing each cast a shadow of their own onto the paper.
        .compositingGroup()
        // A tight dark line where the paper meets the desk, and a softer shadow further out.
        .shadow(color: .black.opacity(0.35), radius: 0.6, y: 0.6)
        .shadow(color: .black.opacity(0.35), radius: large ? 14 : 5, y: large ? 8 : 3)
    }

    private var hasCaption: Bool { isInstant || large || record.caption != nil }

    /// The picture's own shape once it has been drawn (it may have been cropped or turned); a sensible guess before.
    private var shape: CGFloat {
        if let image { return CGFloat(image.width) / CGFloat(image.height) }
        return isInstant ? 1 : 4 / 3
    }

    /// What is written under the picture: your own words if you wrote any, otherwise where and when it came from.
    private var caption: String { Self.caption(for: record) }

    static func caption(for record: PhotoRecord) -> String {
        record.caption ?? "\(CameraCatalog.camera(id: record.cameraID).name) · \(record.capturedAt.formatted(date: .abbreviated, time: .shortened))"
    }

    /// Sprocket holes down one edge, as many as fit. Drawn, not stacked: a stack of views has a height of its
    /// own and once made the film far taller than the picture on it.
    private var sprockets: some View {
        Canvas { context, size in
            var y: CGFloat = 5
            while y + 8 <= size.height - 4 {
                context.fill(Path(roundedRect: CGRect(x: 0, y: y, width: 6, height: 8), cornerRadius: 1.2), with: .color(Color(white: 0.75)))
                y += 14
            }
        }
        .frame(width: 6)
    }
}

/// A print as it is handed to someone else: on its own paper, lying on a pale ground, drawn only when asked for.
struct PrintOnPaper: Transferable, @unchecked Sendable {
    let record: PhotoRecord
    let image: CGImage

    static var transferRepresentation: some TransferRepresentation {
        // Sent small: a few hundred kilobytes, still with nothing behind the print. The big lossless
        // one is only for somewhere that cannot take the small one.
        DataRepresentation(exportedContentType: .heic) { item in try await item.small() }
        DataRepresentation(exportedContentType: .png) { item in await item.png() }
    }

    /// Fails outright when it cannot be made, so that whoever asked takes the lossless one instead:
    /// never the wrong kind of picture under this one's name.
    @MainActor func small() throws -> Data {
        let data = NSMutableData()
        guard let image = sheet()?.cgImage,
              let destination = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    @MainActor private func sheet() -> UIImage? {
        let sheet = PrintCard(record: record, image: image, large: true)
            .frame(width: 560)
            .padding(44)
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 3
        renderer.isOpaque = false
        return renderer.uiImage
    }

    /// The print alone, with nothing behind it: only the sheet and its own soft shadow, so it sits on
    /// whatever it is sent to.
    @MainActor func png() -> Data {
        sheet()?.pngData() ?? Data()
    }
}

/// A print lifts slightly under the finger.
private struct PrintPress: ButtonStyle {
    /// Called when a finger has rested on the print for a moment without moving off or scrolling.
    var held: () -> Void = {}
    /// Called when that finger comes away.
    var letGo: () -> Void = {}

    func makeBody(configuration: Configuration) -> some View {
        Pressed(label: configuration.label, down: configuration.isPressed, held: held, letGo: letGo)
    }

    /// The press is timed here, on the button's own idea of being pressed: scrolling cancels that, so a
    /// finger that starts a scroll on a print never counts as holding it, and scrolling is left alone.
    private struct Pressed: View {
        let label: ButtonStyleConfiguration.Label
        let down: Bool
        let held: () -> Void
        let letGo: () -> Void
        @State private var waiting: Task<Void, Never>?
        @State private var fired = false

        var body: some View {
            label
                .scaleEffect(down ? 1.06 : 1)
                .animation(.spring(duration: 0.25, bounce: 0.4), value: down)
                .onChange(of: down) { _, down in
                    waiting?.cancel()
                    if down {
                        fired = false
                        waiting = Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            guard !Task.isCancelled else { return }
                            fired = true
                            held()
                        }
                    } else if fired {
                        fired = false
                        letGo()
                    }
                }
        }
    }
}

/// How a fresh picture arrives: it drops onto the desk from above, lands with a little bounce, and develops
/// from milky white into the finished picture.
private struct Arrival: ViewModifier {
    let isFresh: Bool
    let order: Int
    var develops = true
    var writingSpace: CGFloat = 7
    let settled: () -> Void
    @State private var landed = false
    @State private var developed = false

    func body(content: Content) -> some View {
        if isFresh {
            content
                // Undeveloped: a pale blank over the picture that clears from one corner, never evenly.
                .environment(\.developing, develops ? Developing(progress: developed ? 1 : 0, cool: false) : nil)
                .saturation(developed || !develops ? 1 : 0.05)
                .scaleEffect(landed ? 1 : 1.5)
                .offset(y: landed ? 0 : -700)
                .rotationEffect(.degrees(landed ? 0 : (order.isMultiple(of: 2) ? -24 : 24)))
                .opacity(landed ? 1 : 0)
                .task {
                    // They fly in quickly, one on the heels of the last, and a big batch takes no longer than a small one.
                    try? await Task.sleep(for: .milliseconds(120 + min(order, 12) * 70))
                    Feedback.print()
                    withAnimation(.spring(duration: 0.38, bounce: 0.3)) { landed = true }
                    try? await Task.sleep(for: .milliseconds(150))
                    withAnimation(.linear(duration: 3.2)) { developed = true }
                    try? await Task.sleep(for: .milliseconds(3300))
                    settled()
                }
        } else {
            content
        }
    }
}

/// A small uneven pencil star, drawn on the paper.
private struct PencilStar: View {
    var body: some View {
        GeometryReader { geometry in
            Path { path in
                let size = min(geometry.size.width, geometry.size.height)
                for point in 0..<10 {
                    let angle = Double(point) * .pi / 5 - .pi / 2
                    let radius = size * (point.isMultiple(of: 2) ? 0.43 : 0.19)
                    let spot = CGPoint(x: size / 2 + cos(angle) * radius, y: size / 2 + sin(angle) * radius)
                    if point == 0 { path.move(to: spot) } else { path.addLine(to: spot) }
                }
                path.closeSubpath()
            }
            // A gold foil star with a dark edge, so it shows on a bright picture and on a dark one.
            .fill(Color(red: 0.98, green: 0.80, blue: 0.22))
            .stroke(Color(red: 0.25, green: 0.16, blue: 0.06), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
        }
    }
}

/// Where the prints lie, kept out of the view's own state so that noting them redraws nothing.
private final class Places {
    var frames: [UUID: CGRect] = [:]

    func print(at point: CGPoint, among order: [UUID]) -> UUID? {
        if let hit = order.first(where: { frames[$0]?.contains(point) == true }) { return hit }
        // Between two prints: whichever is nearest, so a sweep never skips one in a gap.
        return order.filter { frames[$0] != nil }.min { a, b in
            func far(_ id: UUID) -> CGFloat { let f = frames[id]!; return hypot(f.midX - point.x, f.midY - point.y) }
            return far(a) < far(b)
        }
    }
}

/// The entrance for a single new picture: it feeds out of a slot at the top of the desk, full size, and develops.
/// Swipe it away in any direction to drop it in with the others.
private struct SoloArrival: View {
    let record: PhotoRecord
    var image: CGImage?
    /// Called once the print is out of the slot.
    var fed: () -> Void = {}
    /// Takes the print straight to the work bench.
    var edit: () -> Void = {}
    var putAway: () -> Void
    /// How far it has come: 0 not yet, 1 lying there in full.
    @State private var out: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var developed = false
    @State private var drag = CGSize.zero
    @State private var leaving = false

    /// Every camera's pictures turn up their own way.
    private enum Entrance {
        /// Pushed out of the camera's slot, still developing.
        case instant
        /// Ratcheted out of a little thermal printer, a line at a time.
        case thermal
        /// Fed steadily out of a printer, finished.
        case printer
        /// Back from the lab: flicked out of the envelope onto the desk.
        case dealt
        /// A sticker pressed down.
        case sticker
        /// Coming up in the darkroom tray under the safelight.
        case tray
    }

    private var entrance: Entrance {
        if record.isVideo { return .printer }
        switch record.cameraID {
        case "instant": return .instant
        case "flip-phone": return .thermal
        case "silver-brick", "camcorder": return .printer
        case "toy": return .sticker
        case "bw-rangefinder": return .tray
        default: return .dealt
        }
    }
    private var hasSlot: Bool { [.instant, .thermal, .printer].contains(entrance) }
    private var develops: Bool { !record.isVideo && (entrance == .instant || entrance == .tray) }

    var body: some View {
        GeometryReader { geometry in
            let slotY: CGFloat = 46
            let width = min(geometry.size.width * 0.72, (geometry.size.height - slotY - 120) * 1.2)
            ZStack(alignment: .top) {
                Color.black.opacity(leaving ? 0 : 0.32).ignoresSafeArea()
                    .onTapGesture { leave(toward: CGSize(width: 0, height: 1)) }
                // The darkroom's safelight, which goes out as the picture comes up.
                if entrance == .tray {
                    Color(red: 0.55, green: 0.03, blue: 0.0).opacity(developed || leaving ? 0 : 0.3).ignoresSafeArea().allowsHitTesting(false)
                }
                // The print, clipped so that it appears to come out of the slot rather than from above it.
                let away = 1 - out
                PrintCard(record: record, image: image, large: true)
                    .environment(\.developing, develops ? Developing(progress: developed ? 1 : 0, cool: entrance == .instant) : nil)
                    .saturation(developed || !develops ? 1 : 0.05)
                    .frame(width: width)
                    .rotationEffect(.degrees(Double(drag.width) / 22 + (entrance == .dealt ? 26 * away : entrance == .sticker ? -14 * away : 0)))
                    .scaleEffect(entrance == .sticker ? 0.3 + 0.7 * out : entrance == .dealt ? 1 + 0.25 * away : 1)
                    // Out of a slot it starts a quarter of the way out, so the slide is still under way when the phone is fully open.
                    .offset(x: drag.width + (entrance == .dealt ? 520 * away : 0),
                            y: (hasSlot ? 34 * out - width * 0.6 * away : entrance == .dealt ? 34 + 640 * away : 34) + drag.height)
                    .scaleEffect(leaving ? 0.35 : 1)
                    .opacity(leaving ? 0 : hasSlot || entrance == .dealt ? 1 : min(1, out * 3))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, slotY)
                    .mask(alignment: .top) { Rectangle().padding(.top, hasSlot && drag == .zero && !leaving ? slotY : -200).ignoresSafeArea() }
                    .gesture(DragGesture()
                        .onChanged { drag = $0.translation }
                        .onEnded { value in
                            if hypot(value.translation.width, value.translation.height) > 90 {
                                leave(toward: value.translation)
                            } else {
                                withAnimation(.spring(duration: 0.3, bounce: 0.4)) { drag = .zero }
                            }
                        })
                // The slot it comes out of.
                Capsule()
                    .fill(LinearGradient(colors: [.black, Color(white: 0.22)], startPoint: .top, endPoint: .bottom))
                    .frame(width: width + 46, height: 12)
                    .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1).offset(y: 1.5))
                    .shadow(color: .black.opacity(0.5), radius: 4, y: 3)
                    .padding(.top, slotY - 8)
                    .opacity(leaving || !hasSlot ? 0 : 1)
                HStack(spacing: 18) {
                    Text("Swipe it away")
                        .font(.custom("AvenirNext-DemiBold", size: 15)).foregroundStyle(.white.opacity(0.9))
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .allowsHitTesting(false)
                    if record.isVideo {
                        // Picked up, a video plays. It never has to be put away first.
                        Button("PLAY") { edit() }.buttonStyle(LabelTape(tape: .green, size: 14, lean: -1))
                            .accessibilityLabel("Play this video")
                    } else {
                        Button("EDIT") { edit() }.buttonStyle(LabelTape(tape: .green, size: 14, lean: -1))
                            .accessibilityLabel("Edit this picture")
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 26)
                .opacity(out >= 1 && !leaving && drag == .zero ? 1 : 0)
                .animation(.easeOut(duration: 0.3), value: out >= 1)
            }
        }
        .task {
            // Straight away: the print coming out is the first thing that happens when the phone opens.
            // With Reduce Motion the print is simply there, whatever camera it came from.
            if reduceMotion {
                Feedback.print()
                out = 1
                developed = true
                try? await Task.sleep(for: .milliseconds(300))
                fed()
                return
            }
            switch entrance {
            case .instant:
                Feedback.feedOut()
                withAnimation(.easeOut(duration: 1.15)) { out = 1 }
            case .printer:
                // A printer does not hurry and does not slow down.
                withAnimation(.linear(duration: 1.3)) { out = 1 }
            case .thermal:
                // A line, a pause, a line: each one felt.
                Feedback.thermal()
                let steps = 16
                let tick = UIImpactFeedbackGenerator(style: .rigid)
                Task {
                    for step in 1...steps {
                        withAnimation(.linear(duration: 0.035)) { out = CGFloat(step) / CGFloat(steps) }
                        tick.impactOccurred(intensity: 0.45)
                        try? await Task.sleep(for: .milliseconds(62))
                    }
                }
            case .dealt:
                Feedback.deal()
                withAnimation(.spring(duration: 0.55, bounce: 0.22)) { out = 1 }
            case .sticker:
                Feedback.sticker()
                withAnimation(.spring(duration: 0.5, bounce: 0.55)) { out = 1 }
            case .tray:
                Feedback.tray()
                withAnimation(.easeOut(duration: 0.5)) { out = 1 }
            }
            // It is already developing as it comes out, so nobody waits for the chemistry to start.
            withAnimation(.linear(duration: entrance == .tray ? 4 : 3.2).delay(0.15)) { developed = true }
            try? await Task.sleep(for: .milliseconds(1000))
            fed()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("A new \(record.isVideo ? "video" : "photo") has arrived")
        .accessibilityAction(named: "Put it with the others") { leave(toward: CGSize(width: 0, height: 1)) }
        .accessibilityAction(named: record.isVideo ? "Play" : "Edit") { edit() }
    }

    private func leave(toward direction: CGSize) {
        guard !leaving else { return }
        Feedback.print()
        let length = max(1, hypot(direction.width, direction.height))
        withAnimation(.easeIn(duration: 0.28)) {
            leaving = true
            drag = CGSize(width: direction.width / length * 500, height: direction.height / length * 500)
        } completion: {
            putAway()
        }
    }
}

/// The undeveloped surface of a new print, the way instant film really behaves. It comes out a flat, opaque
/// grey-blue. For a moment nothing happens. Then the picture comes up through the chemistry everywhere at
/// once: first as a faint, washed-out ghost with a warm cast, the darks filling in before the colour does,
/// and only at the end does the last haze clear. Nothing wipes across it.
struct Veil: View, @preconcurrency Animatable {
    var progress: Double
    /// Instant film starts blue-grey; lab prints start a warmer grey.
    var cool = false

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private static func ease(_ t: Double) -> Double { let c = min(1, max(0, t)); return c * c * (3 - 2 * c) }

    var body: some View {
        // Nothing for the first tenth, quick to a ghost, then a long slow tail.
        let shown = Self.ease((progress - 0.08) / 0.92)
        let haze = pow(1 - shown, 1.7)
        // The chemistry warms as it works: blue-grey, through a muddy tan, to nothing.
        let warm = Self.ease(progress * 1.6)
        let start: (Double, Double, Double) = cool ? (0.60, 0.67, 0.68) : (0.70, 0.70, 0.66)
        let mid: (Double, Double, Double) = (0.74, 0.66, 0.50)
        let tint = Color(red: start.0 + (mid.0 - start.0) * warm, green: start.1 + (mid.1 - start.1) * warm, blue: start.2 + (mid.2 - start.2) * warm)
        // The middle is a touch ahead of the edges, as on real film, but never by much.
        Rectangle().fill(RadialGradient(colors: [tint.opacity(min(1, haze * 0.94)), tint.opacity(min(1, haze * 1.12))],
                                        center: .center, startRadius: 0, endRadius: 420))
            .opacity(progress >= 1 ? 0 : 1)
    }
}

/// Lets a sideways-scrolling row fade out at both ends, so what runs off the edge reads as "more this way"
/// and nothing is ever cut through the middle.
struct EdgeFade: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                               .init(color: .black, location: 0.95), .init(color: .clear, location: 1)],
                       startPoint: .leading, endPoint: .trailing)
    }
}

/// How far a new print has developed, handed down to the print so it can lay the haze on its own picture.
struct Developing: Equatable {
    var progress: Double
    var cool: Bool
}

extension EnvironmentValues {
    @Entry var developing: Developing? = nil
}

/// Changes to the light being tried in the editor, as differences from what the print already shows.
struct Tweak: Equatable {
    var brightness = 0.0
    var contrast = 0.0
    var warmth = 0.0
}

/// One print picked up off the desk. Swipe it sideways for the next one, flick it down to put it back,
/// write on its white space, and turn it over by the corner mark.
private struct PrintViewer: View {
    let model: ScrapbookModel
    let filter: String?
    let starredOnly: Bool
    var close: () -> Void
    @State private var current: UUID
    @State private var drag = CGSize.zero
    @State private var lifted = false
    @State private var saveMessage: String?
    @State private var confirmingDelete = false
    @State private var flipped = false
    @State private var writing = false
    @State private var draftCaption = ""
    @FocusState private var penDown: Bool
    /// Prints saved to Photos while the viewer has been open, and the little hop one makes as it is saved.
    @State private var saved: Set<UUID> = []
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
                            print(of: record, width: geometry.size.width)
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
            guard let image = model.large[record.id] else { return }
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
            writing = false
            tweak = Tweak()
            pan = .zero
            pinch = 1
            panWindow = nil
            comparing = false
            // A crop begun on one print must never land on the next.
            cropping = false
            pinching = false
            dragging = false
        }
        // Once the redrawn print arrives it already has the changes in it.
        .onChange(of: model.large[current].map { ObjectIdentifier($0) }) { _, _ in
            tweak = Tweak()
            // Not out from under fingers that are already making the next crop.
            if !cropping {
                pan = .zero
                pinch = 1
                panWindow = nil
            }
        }
        // Lifting the pen, by any means, keeps what was written.
        .onChange(of: penDown) { _, down in
            if !down, writing, let record, !record.isVideo { finishWriting(record) }
        }
        .alert("Caption", isPresented: Binding(get: { writing && record?.isVideo == true }, set: { writing = $0 })) {
            TextField("A few words", text: $draftCaption)
            Button("Save") {
                if let record { Task { await model.write(draftCaption, on: record.id) } }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Leave it empty to clear it.")
        }
        .alert(DeleteWords.question(record.map { [$0] } ?? []), isPresented: $confirmingDelete) {
            Button(DeleteWords.answer(record.map { [$0] } ?? []), role: .destructive) {
                guard let record else { return }
                let next = ScrapbookModel.nextAfterDeleting(record.id, in: records)
                Task {
                    await model.delete(record)
                    if model.records.contains(where: { $0.id == record.id }) { return }
                    if let next { current = next } else { close() }
                }
            }
            Button("Cancel", role: .cancel) { }
        }
    }

    @ViewBuilder private func print(of record: PhotoRecord, width: CGFloat) -> some View {
        Group {
            if record.isVideo {
                MoviePage(record: record, model: model, isCurrent: true)
            } else {
                HeldPrint(record: record, image: comparing ? (model.asShot[record.id] ?? model.large[record.id] ?? model.thumbnails[record.id])
                                                           : (model.trying.flatMap { $0.id == record.id ? $0.image : nil } ?? model.large[record.id] ?? model.thumbnails[record.id]),
                          flipped: flipped, tweak: comparing ? Tweak() : tweak, pan: comparing ? .zero : pan, pinch: comparing ? 1 : pinch,
                          whole: model.whole.flatMap { $0.id == record.id ? $0.image : nil }, window: panWindow,
                          strip: AnyView(strip(for: record)))
                    // Drawn ahead for any print that has been cropped, so it is there the moment a finger moves it.
                    .task(id: "\(record.id) \(record.lookID) \(String(describing: record.edits)) \(model.pictureSizes[record.id] != nil)") {
                        if canMove(record) { await model.loadWhole(for: record) }
                    }
                    .task(id: "\(record.id) \(record.lookID) \(String(describing: record.edits))") { await model.loadLarge(for: record) }
                    .task(id: record.id) { await model.loadPictureSize(for: record) }
                    .task(id: "\(record.id) \(flipped) \(String(describing: record.latitude)) \(String(describing: record.longitude)) \(record.caption ?? "")") { if flipped { await model.remember(record.id) } }
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { printSize = $0 }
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
        .rotationEffect(.degrees(Double(drag.width) / 26))
        .offset(x: drag.width, y: drag.height)
        .scaleEffect(lifted || (fromSlot && !leaving) ? 1 : 0.55)
        .opacity(lifted || (fromSlot && !leaving) ? 1 : 0)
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
        .simultaneousGesture(MagnifyGesture()
            .onChanged { value in
                // A second finger merely brushing the screen is not a pinch.
                guard editing, !record.isVideo, !flipped, pinching || abs(value.magnification - 1) > 0.03 else { return }
                pinching = true
                takeHold(record)
                cropping = true
                drag = .zero
                let zoom = record.edits?.zoom ?? 1
                pinch = min(4 / zoom, max(1 / zoom, value.magnification))
            }
            .onEnded { _ in
                guard pinching else { return }
                pinching = false
                if !dragging { finishCrop(record) }
            })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(record.isVideo ? "Video" : "Photo") taken \(record.capturedAt.formatted(date: .abbreviated, time: .shortened))")
    }

    /// The white space under the picture, in hand: a corner to turn the print over by, the words, and a pen.
    /// Tap the words to write there, as you would on the real thing.
    private func strip(for record: PhotoRecord) -> some View {
        let paper = Paper.stock(for: record)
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
                    .onSubmit { finishWriting(record) }
                    .onChange(of: draftCaption) { _, words in
                        if words.count > 60 { draftCaption = String(words.prefix(60)) }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Write on the print")
            } else {
                Button { startWriting(record) } label: {
                    Text(PrintCard.caption(for: record)).lineLimit(1).minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Caption").accessibilityValue(record.caption ?? "Nothing written yet")
            }
            Button { writing ? finishWriting(record) : startWriting(record) } label: {
                Image(systemName: writing ? "checkmark" : "pencil").font(.system(size: 14, weight: .bold))
                    .frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(writing ? "Finish writing" : "Write").accessibilityHidden(!writing)
        }
        .buttonStyle(.plain)
        // Written in the same hand, on the same paper, as the print shows in the drawer.
        .font(.custom(paper.font, size: 17 * (paper.font.hasPrefix("Courier") ? 0.82 : paper.font.hasPrefix("Snell") ? 1.15 : 1)))
        .foregroundStyle(paper.ink)
    }

    private func startWriting(_ record: PhotoRecord) {
        draftCaption = record.caption ?? ""
        writing = true
        penDown = true
    }

    private func finishWriting(_ record: PhotoRecord) {
        writing = false
        penDown = false
        let words = draftCaption
        guard words.trimmingCharacters(in: .whitespacesAndNewlines) != (record.caption ?? "") else { return }
        if !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Feedback.write() }
        Task { await model.write(words, on: record.id) }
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
                VStack(spacing: 12) {
                    HStack(spacing: 14) { firstLabels(record) }
                    HStack(spacing: 14) { secondLabels(record) }
                }
                // An upright phone: the way back and the two things most wanted, then the rest.
                VStack(spacing: 12) {
                    HStack(spacing: 12) { firstLabels(record, part: .main) }
                    HStack(spacing: 12) { firstLabels(record, part: .rest); secondLabels(record) }
                }
                VStack(spacing: 10) {
                    HStack(spacing: 12) { firstLabels(record, part: .main) }
                    HStack(spacing: 12) { restLabels(record) }
                    HStack(spacing: 12) { secondLabels(record) }
                }
                // The narrowest phones.
                VStack(spacing: 10) {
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
        Button("‹ DRAWER") { putBack() }.buttonStyle(LabelTape(size: 13, lean: -0.8)).accessibilityLabel("Done")
    }

    private var editLabel: some View {
        Button(editing ? "DONE" : "EDIT") {
            Feedback.button()
            withAnimation(.spring(duration: 0.4, bounce: 0.2)) { editing.toggle() }
        }
        .buttonStyle(LabelTape(tape: editing ? .green : .blue, size: 13, lean: 0.7))
        .accessibilityLabel(editing ? "Put the editing bench away" : "Edit this picture")
    }

    @ViewBuilder private func mainLabels(_ record: PhotoRecord) -> some View {
        drawerLabel
        if !record.isVideo { editLabel }
        Button(saved.contains(record.id) ? "SAVED  ✓" : "SAVE TO PHOTOS") {
            let id = record.id
            Task {
                if await model.saveToPhotos(record) {
                    saved.insert(id)
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    UIAccessibility.post(notification: .announcement, argument: "Saved to Photos")
                    // The print gives a little hop, as if it had been stamped. Only the one still in hand.
                    guard current == id else { return }
                    saveMessage = nil
                    withAnimation(.spring(duration: 0.18, bounce: 0.2)) { hop = true } completion: {
                        withAnimation(.spring(duration: 0.45, bounce: 0.55)) { hop = false }
                    }
                } else if current == id {
                    saveMessage = "Could not save. Check Photos access in Settings."
                }
            }
        }
        .buttonStyle(LabelTape(tape: .green, size: 15, lean: 0.6)).accessibilityLabel("Save to Photos")
    }

    @ViewBuilder private func restLabels(_ record: PhotoRecord) -> some View {
        starLabel(record); shareLabel(record); originalLabel(record)
    }

    @ViewBuilder private func starLabel(_ record: PhotoRecord) -> some View {
        Button(record.starred == true ? "UNSTAR" : "STAR") {
            let next = starredOnly && record.starred == true ? ScrapbookModel.nextAfterUnstarring(record.id, in: records) : nil
            Task {
                await model.setStar(record.id, to: record.starred != true)
                if starredOnly && record.starred == true {
                    if let next { current = next } else { close() }
                }
            }
        }.buttonStyle(LabelTape(tape: .green, size: 13))
    }

    @ViewBuilder private func originalLabel(_ record: PhotoRecord) -> some View {
        // The picture as the phone saw it, with no look at all: so nothing is ever lost to a silly camera.
        if !record.isVideo {
            Button(savedPlain.contains(record.id) ? "SAVED  ✓" : "SAVE ORIGINAL") {
                let id = record.id
                Task {
                    if await model.saveToPhotos(record, plain: true) {
                        savedPlain.insert(id)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        UIAccessibility.post(notification: .announcement, argument: "Original saved to Photos")
                    } else if current == id {
                        saveMessage = "Could not save. Check Photos access in Settings."
                    }
                }
            }
            .buttonStyle(LabelTape(size: 13, lean: 0.5)).accessibilityLabel("Save the original to Photos")
        }
    }

    @ViewBuilder private func shareLabel(_ record: PhotoRecord) -> some View {
        // Only once the full print is drawn: never the small stand-in.
        if !record.isVideo, let image = model.large[record.id] {
            let picture = Image(decorative: image, scale: 1)
            // What is shared is the print itself, on its paper, as it lies in the drawer.
            ShareLink(item: PrintOnPaper(record: record, image: image), preview: SharePreview("A print from the drawer", image: picture)) { Text("SHARE") }
                .buttonStyle(LabelTape(size: 13, lean: -0.5)).accessibilityLabel("Share")
        }
    }

    @ViewBuilder private func secondLabels(_ record: PhotoRecord) -> some View {
        // A photo is written on and turned over by its own paper. Film has no white space, so a video keeps a label.
        if record.isVideo {
            Button("CAPTION") {
                draftCaption = record.caption ?? ""
                writing = true
            }
            .buttonStyle(LabelTape(tape: .blue, size: 13, lean: -0.6)).accessibilityLabel("Caption")
        }
        if !record.isVideo { holdLabel(record) }
        Button("DELETE") { confirmingDelete = true }.buttonStyle(LabelTape(tape: .red, size: 13, lean: 1)).accessibilityLabel("Delete")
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
        return (record.edits ?? Edits()).hasRoomToMove(in: picture)
    }

    /// Notes what the print shows as the fingers take hold, and has the whole picture drawn if it is not yet.
    private func takeHold(_ record: PhotoRecord) {
        guard !cropping, let picture = pictureSize(record) else { return }
        // A second push begun before the first has been redrawn starts from where the first left the
        // picture, which the record already knows. Starting from the old print made it jump back.
        pan = .zero
        pinch = 1
        let rect = (record.edits ?? Edits()).cropRect(in: picture)
        panWindow = CGRect(x: rect.minX / picture.width, y: rect.minY / picture.height, width: rect.width / picture.width, height: rect.height / picture.height)
        if model.whole?.id != record.id { Task { await model.loadWhole(for: record) } }
    }

    private func finishCrop(_ record: PhotoRecord) {
        cropping = false
        crop(record, pinch: Double(pinch), drag: pan)
    }

    /// Makes the crop the fingers have just shown. The picture stays where it was pushed until the redrawn print arrives.
    private func crop(_ record: PhotoRecord, pinch amount: Double, drag: CGSize) {
        let before = record.edits ?? Edits()
        // The picture area is the print less its paper border and writing space.
        let paper = Paper.stock(for: record)
        let shown = CGSize(width: max(1, printSize.width - paper.side * 2), height: max(1, printSize.height - paper.top - 44))
        guard let picture = pictureSize(record) else {
            withAnimation(.spring(duration: 0.3)) { pan = .zero; pinch = 1 } completion: { if !cropping { panWindow = nil } }
            return
        }
        let after = before.gestured(pinch: amount, drag: drag, shown: shown, picture: picture)
        if after == before {
            // Nothing changed, so no redrawn print is coming to let go of the moving picture: let go here.
            withAnimation(.spring(duration: 0.3, bounce: 0.3)) { pan = .zero; pinch = 1 } completion: { if !cropping { panWindow = nil } }
        } else {
            Task { await model.change(record.id) { $0.edits = after } }
        }
    }

    private func flip() {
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
        Feedback.print()
        withAnimation(.easeIn(duration: 0.16)) {
            drag = CGSize(width: CGFloat(-offset) * width, height: 0)
        } completion: {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                // Found afresh: the pile may have changed while the print was sliding.
                guard let now = records.firstIndex(where: { $0.id == current }),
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
                        Button { current = record.id } label: {
                            Color(white: 0.3).aspectRatio(4 / 3, contentMode: .fit)
                                .overlay {
                                    if let image = model.thumbnails[record.id] {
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
                        .buttonStyle(.plain)
                        .id(record.id)
                        .task { await model.loadThumbnail(for: record) }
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
    var tweak = Tweak()
    var pan = CGSize.zero
    var pinch: CGFloat = 1
    var whole: CGImage?
    var window: CGRect?
    var strip: AnyView?
    @State private var held: CGImage?

    var body: some View {
        let shown = image ?? held
        ZStack {
            PrintCard(record: record, image: shown, large: true, tweak: tweak, pan: pan, pinch: pinch, whole: whole, window: window, strip: strip, showsStar: true)
                .opacity(flipped ? 0 : 1)
            PrintBack(record: record, shape: shown.map { CGFloat($0.width) / CGFloat($0.height) } ?? 4 / 3)
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                .opacity(flipped ? 1 : 0)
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
            GeometryReader { geometry in
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(0..<14, id: \.self) { row in
                        Text(String(repeating: "HANDMEDOWN PAPER      ", count: 6))
                            .font(.system(size: 11, weight: .semibold)).tracking(2)
                            .foregroundStyle(Color(red: 0.55, green: 0.62, blue: 0.75).opacity(0.28))
                            .fixedSize()
                            .offset(x: row.isMultiple(of: 2) ? -40 : -110)
                    }
                }
                .rotationEffect(.degrees(-24))
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .clipped()
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                if let title = record.caption ?? record.memoryTitle {
                    Text(title)
                        .font(.custom("Noteworthy-Bold", size: 24))
                        .foregroundStyle(Color(red: 0.12, green: 0.16, blue: 0.45).opacity(0.9))
                }
                Spacer()
                VStack(alignment: .leading, spacing: 4) {
                    Text(CameraCatalog.camera(id: record.cameraID).name.uppercased())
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

/// A handwritten note about the app. Who recorded each sound is on record in docs/CREDITS.md: all are
/// public domain and none asks for a credit.
private struct CreditsNote: View {
    private static let ink = Color(red: 0.2, green: 0.15, blue: 0.1)
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("HandMeDown").font(.custom("Noteworthy-Bold", size: 28))
                Text(Device.say(duo: "Ten old cameras found in a drawer. Close the phone to shoot, open it to see what came out.",
                                phone: "Ten old cameras found in a drawer. Shoot with one, then open the drawer to see what came out.",
                                pad: "Ten old cameras found in a drawer. Shoot with one, then open the drawer to see what came out."))
                Text("Your originals are always kept.").opacity(0.8)

                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                    .font(.custom("AvenirNext-Medium", size: 12)).opacity(0.5).padding(.top, 10)
            }
            .font(.custom("Noteworthy-Light", size: 17))
            .foregroundStyle(Self.ink)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(red: 0.99, green: 0.95, blue: 0.70).ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }
}

/// The work bench for fixing a print, laid out on a cutting mat: every look at once as a sheet of test
/// prints, then rulers to slide for the light and the crop. Nothing here touches the original.
private struct EditBench: View {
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
        Task { await model.change(record.id) { $0.edits = edits } }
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

/// A video in the viewer: the frame of film itself comes to life. It plays through once when it comes to the
/// front and stops at its end, ready to be played again. Tap it to stop and start. No player controls of the
/// phone's own, only a thin line showing how far through it is.
private struct MoviePage: View {
    let record: PhotoRecord
    let model: ScrapbookModel
    let isCurrent: Bool
    @State private var player: AVPlayer?
    @State private var paused = false

    var body: some View {
        PrintCard(record: record, image: model.thumbnails[record.id], large: true)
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
                    let made = AVPlayer(url: await model.url(for: record))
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


/// A camera as an object lying about: its real body, built small and not for pressing.
struct FoundCamera: View {
    let camera: CameraSpec
    let model: CameraModel
    var width: CGFloat
    var shadowed = true

    /// Where the cover screen's camera hole falls on a body, in points.
    private static let eyepiece = CGRect(x: 30, y: 23, width: 35, height: 62)

    var body: some View {
        // Bodies are made for the cover screen's shape, so one is built at that size and shown smaller.
        let made = CGSize(width: 678, height: 466), scale = width / made.width
        CameraBodies.body(for: camera, model: model)
            .frame(width: made.width, height: made.height)
            // Built round the same eyepiece it has on the cover screen, with dark glass where the phone's lens would be,
            // and its screen showing its maker's name: an object lying there, not a camera switched off.
            .environment(\.screenCutout, Device.hasHinge ? Self.eyepiece : nil)
            .environment(\.bodyOnShow, true)
            .overlay(alignment: .topLeading) {
                if Device.hasHinge {
                    Capsule().fill(Color(white: 0.03))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
                        .frame(width: Self.eyepiece.width, height: Self.eyepiece.height)
                        .offset(x: Self.eyepiece.minX, y: Self.eyepiece.minY)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 34))
            .scaleEffect(scale)
            .frame(width: width, height: made.height * scale)
            .shadow(color: .black.opacity(shadowed ? 0.5 : 0), radius: 10, y: 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// An empty drawer: one blank print lying in it, and what to do about that on a strip of tape.
private struct EmptyDrawer: View {
    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 0) {
                Color(red: 0.70, green: 0.70, blue: 0.66).frame(width: 190, height: 150)
                Text("nothing yet").font(.custom("Noteworthy-Bold", size: 15)).foregroundStyle(Color(white: 0.3)).frame(height: 40)
            }
            .padding([.horizontal, .top], 9)
            .background(Color(red: 0.957, green: 0.941, blue: 0.902))
            .shadow(color: .black.opacity(0.35), radius: 5, y: 3)
            .rotationEffect(.degrees(-4))
            .accessibilityHidden(true)
            Text(Device.say(duo: "CLOSE THE PHONE AND TAKE A PICTURE", phone: "PRESS CAMERA AND TAKE A PICTURE", pad: "PRESS CAMERA AND TAKE A PICTURE"))
                .modifier(Taped(tape: .red, size: 13, lean: 1))
                .accessibilityLabel(Device.say(duo: "Nothing here yet. Close the phone and take a picture.",
                                               phone: "Nothing here yet. Press Camera and take a picture.",
                                               pad: "Nothing here yet. Press Camera and take a picture."))
        }
    }
}


/// A finger swept sideways across the prints. It gives up at once on a finger moving up or down, so that
/// one scrolls the drawer exactly as it does when nothing is being picked.
private struct SweepRecognizer: UIGestureRecognizerRepresentable {
    var enabled: Bool
    /// Where the finger first came down and where it is now, on the desk.
    var changed: (CGPoint, CGPoint) -> Void
    var ended: () -> Void

    func makeUIGestureRecognizer(context: Context) -> SidewaysPan { SidewaysPan() }
    func updateUIGestureRecognizer(_ recognizer: SidewaysPan, context: Context) { recognizer.isEnabled = enabled }

    func handleUIGestureRecognizerAction(_ recognizer: SidewaysPan, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            let here = context.converter.location(in: .named("desk")), moved = context.converter.localTranslation
            changed(CGPoint(x: here.x - (moved?.x ?? 0), y: here.y - (moved?.y ?? 0)), here)
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}

/// A pan that only ever begins sideways.
final class SidewaysPan: UIPanGestureRecognizer {
    private var start: CGPoint?
    private var began: TimeInterval = 0
    private var decided = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        start = touches.first?.location(in: view)
        began = event.timestamp
        decided = false
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if !decided, let start, let now = touches.first?.location(in: view) {
            switch PrintSelectionGesture.decide(translation: CGSize(width: now.x - start.x, height: now.y - start.y), elapsed: event.timestamp - began) {
            case .scroll: state = .failed; return
            case .select: decided = true
            case .tap: return
            }
        }
        super.touchesMoved(touches, with: event)
    }
}
