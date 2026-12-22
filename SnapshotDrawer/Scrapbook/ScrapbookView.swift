import UIKit.UIGestureRecognizerSubclass
import AVKit
import PhotosUI
import CoreTransferable
import SwiftUI

/// The first reveal belongs to the camera that took the picture. Its
/// paper and framing follow the look currently applied at the bench.
enum PrintEntrance {
    case instant, thermal, printer, dealt, sticker, tray

    init(_ record: PhotoRecord) {
        if record.isVideo { self = .printer; return }
        switch record.cameraID {
        case "instant", PackCamera.peel.rawValue: self = .instant
        case "flip-phone": self = .thermal
        case "silver-brick", "camcorder", PackCamera.spark.rawValue: self = .printer
        case "toy": self = .sticker
        case "bw-rangefinder", PackCamera.ember.rawValue: self = .tray
        default: self = .dealt
        }
    }

    var develops: Bool { self == .instant || self == .tray }
}

private extension PhotoRecord {
    /// Reserve the right shape while the real thumbnail is still being drawn.
    var expectedAspect: CGFloat {
        if let aspect = edits?.aspect { return CGFloat(aspect) }
        if cameraID == lookID, let handmade { return handmade.frame == "1:1" ? 1 : handmade.frame == "4:3" ? 4/3 : 1000/418 }
        if let prototype = PackCamera(rawValue: lookID) { return prototype.aspect }
        return lookID == "instant" ? 1 : 4 / 3
    }
}

/// The open-phone view: a desk scattered with prints. New pictures drop in and develop before your eyes.
struct ScrapbookView: View {
    @State private var model: ScrapbookModel
    @State private var selected: PhotoRecord?
    @State private var showingTidy = false
    /// The camera bag and shelf: which cameras are carried, and how each is set up.
    @State private var showingBag = false
    @AppStorage("drawer.protectionOffered.v1") private var protectionOffered = false
    @State private var showingProtection = false
    @State private var welcomeProtection = false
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
    @State private var deletingSolo = false
    private let exports: DrawerExports
    private var saveProgress: String? { exports.progress }
    private var lastSave: PhotoSaveBatch? { exports.batch }
    @Environment(HingeRouting.self) private var trial
    @State private var importNote: String?
    /// Pictures chosen from the phone's own library, on their way to being printed.
    @State private var broughtIn: [PhotosPickerItem] = []
    @State private var showingPicker = false

    /// The camera lying among the prints that has just been picked up to look at.
    @State private var turnedUp: CameraSpec?
    @Environment(\.backToCamera) private var backToCamera
    private let cameras: CameraModel?

    /// What is about to be deleted: the one print held, or everything picked.
    private var binning: [PhotoRecord] {
        if let binOne { return model.records.filter { $0.id == binOne } }
        return visiblePicks
    }

    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @State private var today = Date.now

    private var layout: DrawerLayout {
        var local = calendar
        local.locale = locale
        local.timeZone = timeZone
        return model.layout(camera: filter, starred: starredOnly, calendar: local, now: today)
    }

    private var visiblePicks: [PhotoRecord] {
        let current = layout
        return picked.compactMap { current.positions[$0] }.sorted().map { current.visible[$0] }
    }
    private var binQuestion: String { DeleteWords.question(binning) }
    private var binAnswer: String { DeleteWords.answer(binning) }
    init(library: PhotoLibrary, cameras: CameraModel? = nil, exports: DrawerExports) {
        _model = State(initialValue: ScrapbookModel(library: library))
        self.cameras = cameras
        self.exports = exports
        if let batch = exports.batch {
            _selecting = State(initialValue: true)
            _picked = State(initialValue: batch.selection)
        }
    }

    private var canOfferProtection: Bool {
        !protectionOffered && PhotoLibrary.scratchDirectory == nil && model.loadState == .ready &&
        solo == nil && selected == nil && !selecting && !showingBag && !showingPicker && !showingTidy &&
        !showingCredits && !showingProtection && turnedUp == nil && !confirmingBin && held == nil &&
        model.storageError == nil && trial.workshop.session == nil
    }

    var body: some View {
        desk
        .task(id: canOfferProtection) {
            guard canOfferProtection else { return }
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            guard !Task.isCancelled, canOfferProtection else { return }
            welcomeProtection = true
            showingProtection = true
        }
        .sheet(isPresented: $showingProtection) {
            DrawerProtectionSheet(library: model.library, count: model.records.count, welcome: welcomeProtection)
                .onAppear { protectionOffered = true }
        }
        .alert(binQuestion, isPresented: $confirmingBin) {
            Button(binAnswer, role: .destructive) {
                let chosen = binning
                let arriving = solo?.id == binOne && binOne != nil
                if arriving { deletingSolo = true }
                binOne = nil
                Task {
                    defer { if arriving { deletingSolo = false } }
                    guard await model.delete(Set(chosen.map(\.id))) else { return }
                    if arriving, solo?.id == chosen.first?.id {
                        soloFedOut = false
                        withAnimation(.easeOut(duration: 0.2)) { solo = nil }
                    }
                    picked = []
                    exports.clearIfFinished()
                }
            }
            Button("Cancel", role: .cancel) { binOne = nil }
        } message: {
            Text("You can recover these items in Recently Deleted for 30 days.")
        }
        .task(id: model.tidyCandidates, priority: .background) {
            await model.tidy()
        }
        .sheet(isPresented: $showingTidy) { TidyView(model: model) }
        .sheet(isPresented: $showingCredits) { CreditsNote() }
        .photosPicker(isPresented: $showingPicker, selection: $broughtIn, maxSelectionCount: 12, matching: .images)
        .onAppear { Feedback.drawer() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            if model.loadState == .unavailable { Task { await model.reload() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            // The viewer tracks its own page after the first swipe.
            if selected == nil { model.releasePreviews(keeping: solo?.id) }
        }
        .task {
            await model.watch {
                #if DEBUG
                await debugSetUp()
                #endif
            }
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
        .alert("Drawer", isPresented: Binding(get: { model.storageError != nil && !showingTidy },
                                               set: { if !$0 { model.storageError = nil } })) {
            Button("OK") { model.storageError = nil }
        } message: { Text(model.storageError ?? "") }
        .statusBarHidden()
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in today = .now }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in today = .now }
        .onDisappear { exports.drawerClosed() }
        .onChange(of: picked) { _, ids in
            if ids != lastSave?.selection { exports.clearIfFinished() }
        }
        // A filtered-out print must not remain selected for sharing or deletion.
        .onChange(of: selecting ? layout.order : []) { _, ids in
            guard selecting else { return }
            sweep = nil
            picked.formIntersection(ids)
        }
        // Clear filters that no longer have a print in the drawer.
        .onChange(of: model.records.count) { _, count in
            if count == 0 { selecting = false }
            if let filter, !model.records.contains(where: { $0.cameraID == filter }) { self.filter = nil }
        }
        .onChange(of: layout.starCount) { _, stars in
            if starredOnly && stars == 0 { starredOnly = false }
        }
    }

    /// The desk with everything lying on it. Apart from `body` so that each stays quick for the compiler to check.
    private var desk: some View {
        ZStack {
            Desk()
            if model.loadState == .unavailable {
                VStack(spacing: 14) {
                    Text("Couldn’t open the drawer.").font(.custom("AvenirNext-DemiBold", size: 18))
                        .foregroundStyle(Self.ink)
                    Button("TRY AGAIN") { Task { await model.reload() } }.buttonStyle(LabelTape(tape: .blue))
                }
            } else if model.loadState == .ready, model.records.isEmpty {
                EmptyDrawer()
            } else {
                let waitingForSolo = !selecting && (model.soloArrival.map { !presentedSolo.contains($0.id) } ?? false)
                let grid = layout
                let groups = grid.days
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(groups, id: \.day) { group in
                            Text(group.title).modifier(Taped(tape: .blue, size: 12, lean: -0.8))
                                .padding(.leading, 26)
                                .accessibilityAddTraits(.isHeader)
                            // Pinched larger or smaller, the prints are dealt out again to fit: more in a row, or fewer and bigger.
                            let size = min(Self.largest, max(Self.smallest, printWidth * pinching))
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: size, maximum: size * 1.37), spacing: 12)], alignment: .leading, spacing: 18) {
                                ForEach(group.records) { record in
                                    PrintThumbnail(record: record, model: model) { thumbnail in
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
                                            PrintCard(record: record, image: thumbnail, showsStar: true)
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
                                        .accessibilityIdentifier("photo")
                                        .accessibilityLabel("\(record.isVideo ? "Video" : "Photo") taken \(record.capturedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .anchorPreference(key: HeldPrintBounds.self, value: .bounds) { bounds in
                                            held == record.id && !selecting ? bounds : nil
                                        }
                                        .accessibilityAddTraits(selecting && picked.contains(record.id) ? .isSelected : [])
                                        .disabled(saveProgress != nil)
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
                                        .onDisappear { places.frames.removeValue(forKey: record.id) }
                                        // Tipped into a drawer: each crooked and off its mark, corners lapping over their neighbours.
                                        .rotationEffect(.degrees(Tilted.angle(for: record.id) * 1.5))
                                        .offset(Tilted.nudge(for: record.id))
                                        // A lone new picture is presented on its own first, and only then takes its place here.
                                        .opacity(solo?.id == record.id ? 0 : 1)
                                        .modifier(Arrival(isFresh: model.fresh.contains(record.id) && solo?.id != record.id && !presentedSolo.contains(record.id),
                                                          order: freshOrder(record.id),
                                                          entrance: PrintEntrance(record)) {
                                            model.settled(record.id)
                                        })
                                    }
                                    .zIndex(held == record.id ? 100 : (model.fresh.contains(record.id) ? 2 : Double(record.id.uuid.7) / 255))
                                }
                            }
                            .padding(.horizontal, 26)
                            .padding(.bottom, 8)
                        }
                    }
                    .padding(.bottom, 30)
                    .coordinateSpace(.named("desk"))
                    // While picking, a finger swept sideways across the prints picks every one from the first
                    // to wherever it has got to, as in Photos. Up and down still scrolls.
                    .gesture(SweepRecognizer(enabled: selecting && saveProgress == nil, changed: { start, here in
                        let order = grid.order
                        if sweep == nil {
                            guard let first = places.print(at: start, among: grid.positions) else { return }
                            sweep = (first, picked, !picked.contains(first))
                        }
                        guard let sweep, let here = places.print(at: here, among: grid.positions),
                              let a = grid.positions[sweep.from], let b = grid.positions[here] else { return }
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
                .overlayPreferenceValue(HeldPrintBounds.self) { anchor in
                    if let anchor, let held, let record = model.records.first(where: { $0.id == held }) {
                        heldActions(record, at: anchor)
                    }
                }
                // The slot a lone new print comes out of takes the title's place while it is out.
                .safeAreaInset(edge: .top, spacing: 10) { titleBar.opacity(solo == nil ? 1 : 0).animation(.easeOut(duration: 0.3), value: solo?.id) }
                .opacity(waitingForSolo && !soloFedOut ? 0 : 1)
                .animation(.easeOut(duration: 0.5), value: soloFedOut)
            }
        }
        // Let the scroll view account for the controls' actual height, including wrapped labels and save feedback.
        .safeAreaInset(edge: .bottom, spacing: 0) { drawerFooter }
        // A tap anywhere puts a held print's menu away. A moment later, so one of the menu's own buttons
        // has done its work first.
        .simultaneousGesture(TapGesture().onEnded {
            guard held != nil, let at = holdLetGo, Date().timeIntervalSince(at) > 0.3 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { held = nil }
        })
        .overlay {
            if let solo {
                PrintThumbnail(record: solo, model: model) { thumbnail in
                    SoloArrival(record: solo, image: model.large[solo.id]?.image ?? thumbnail,
                                model: model, confirmingDelete: confirmingBin || deletingSolo,
                                fed: { soloFedOut = true }, edit: {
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
                    }, delete: {
                        binOne = solo.id
                        confirmingBin = true
                    }) {
                        presentedSolo.insert(solo.id)
                        soloFedOut = false
                        model.settled(solo.id)
                        withAnimation(.spring(duration: 0.4, bounce: 0.3)) { self.solo = nil }
                    }
                }
                .id(solo.id)
                .disabled(deletingSolo)
                .accessibilityAddTraits(.isModal)
                .task { await model.loadLarge(for: solo) }
                .transition(.opacity)
            }
        }
        .onChange(of: model.soloArrival?.id) { _, id in
            // Decided once per look at the desk: later arrivals while one is being shown join the grid as usual.
            guard let id else { return }
            if selecting || selected != nil || showingBag || showingTidy || showingCredits || showingPicker || showingProtection ||
                turnedUp != nil || held != nil || confirmingBin || model.storageError != nil || trial.workshop.session != nil {
                // Never start a player underneath another print, sheet or camera bag.
                model.settled(id)
            } else if solo == nil {
                solo = model.soloArrival
            }
        }
        .overlay {
            if let turnedUp, let cameras {
                CameraFindView(camera: turnedUp, cameras: cameras, drawer: model) {
                    withAnimation(.easeIn(duration: 0.25)) { self.turnedUp = nil }
                }
            }
        }
        .onChange(of: broughtIn) { _, items in
            guard !items.isEmpty else { return }
            broughtIn = []
            // The drawer can open before the camera screen has ever appeared.
            // Keep one camera and one set of adjustments for the whole selection.
            let body = cameras?.camera ?? Finds.shared.lastCamera
            let camera = ScrapbookModel.ImportCamera(body.id, workshopData:body.workshopRevision?.data)
            Task {
                var missed = 0
                for item in items {
                    guard let data = try? await item.loadTransferable(type: Data.self),
                          await model.bringIn(data, fileExtension: item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg",
                                              camera: camera) != nil else { missed += 1; continue }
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
    }

    @ViewBuilder private var drawerFooter: some View {
        if selecting {
            selectionBar
        } else if solo == nil {
            ZStack(alignment: .bottom) {
                // Said in full where there is room; shorter on an upright phone, so none runs off the edge.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { drawerLabels(short: false) }
                    HStack(spacing: 8) { drawerLabels(short: true) }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .trailing)
                if turnedUp == nil, let cameras, let lying = Finds.shared.lying(pictures: model.records.count) {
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var selectionBar: some View {
        let chosen = visiblePicks
        let summary = HStack(spacing: 12) {
            Text(picked.isEmpty ? "Tap or sweep to pick" : "\(picked.count) picked")
                .font(.custom("AvenirNext-DemiBold", size: 15)).foregroundStyle(Self.ink)
            DrawerShareButton(records: chosen, printer: model.sharePrinter)
        }
        let saveActions = HStack(spacing: 12) {
            saveButton(.prints, chosen)
            if chosen.contains(where: { !$0.isVideo }) { saveButton(.originals, chosen) }
        }
        let otherActions = HStack(spacing: 12) {
            Button(ScrapbookModel.starChoice(chosen) || picked.isEmpty ? "STAR" : "UNSTAR") {
                let ids = Set(chosen.map(\.id))
                Task { await model.setStars(ids) }
            }
            .buttonStyle(LabelTape(tape: .green, size: 14))
            Button("DELETE") { confirmingBin = true }
                .buttonStyle(LabelTape(tape: .red, size: 14, lean: 0.8))
                .disabled(chosen.contains { model.saving[$0.id] != nil })
                .accessibilityLabel("Delete the picked ones")
        }

        return VStack(spacing: 8) {
            if let message = saveProgress ?? lastSave?.message {
                Text(message).font(.custom("AvenirNext-DemiBold", size: 14)).foregroundStyle(Self.ink)
                    .multilineTextAlignment(.center)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { summary; saveActions; otherActions }
                VStack(spacing: 10) { HStack(spacing: 16) { summary; otherActions }; saveActions }
                VStack(spacing: 10) { summary; saveActions; otherActions }
            }
            .disabled(picked.isEmpty || saveProgress != nil)
            .opacity(picked.isEmpty || saveProgress != nil ? 0.6 : 1)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Color(red: 0.86, green: 0.74, blue: 0.56), in: RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
        .padding(.bottom, 18)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func saveButton(_ kind: PhotoSaveBatch.Kind, _ chosen: [PhotoRecord]) -> some View {
        let plain = kind == .originals
        let retry = lastSave?.retryCount(for: kind)
        let title = plain ? "SAVE UNFILTERED" : "SAVE TO PHOTOS"
        let label = retry.map { $0 == 0 ? (plain ? "UNFILTERED ✓" : "SAVED ✓") : (plain ? "RETRY UNFILTERED" : "RETRY \($0)") }
        return Button(label ?? title) { saveSelection(chosen, kind: kind) }
            .buttonStyle(LabelTape(tape: plain ? .black : .green, size: 13, lean: plain ? 0.4 : -0.6))
            .accessibilityLabel(plain ? "Save unfiltered photos to Photos" : "Save the picked ones to Photos")
            .accessibilityValue(retry.map { $0 == 0 ? "Saved" : "Retry \($0) unsaved items" } ?? "")
            .accessibilityHint(plain ? "Saves JPEGs without the camera look, crop or adjustments. Videos stay as recorded." : "Saves photos with their current look and edits.")
            .disabled(retry == 0)
    }

    private func saveSelection(_ chosen: [PhotoRecord], kind: PhotoSaveBatch.Kind) {
        exports.start(chosen, kind: kind) { [model] record, plain in
            await model.saveToPhotos(record, plain: plain)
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
                    await model.bringIn(data, fileExtension: "jpg", camera: .init(camera))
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
        // `-selectFirst YES` picks the first print. A count picks that many for a batch preview.
        if (UserDefaults.standard.bool(forKey: "selectFirst") || UserDefaults.standard.integer(forKey: "selectFirst") > 0),
           let first = model.records.first {
            model.settled(first.id)
            solo = nil
            let count = max(1, UserDefaults.standard.integer(forKey: "selectFirst"))
            picked = Set(model.records.prefix(count).map(\.id))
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
        // Preview a particular discovery card, or use YES for the next camera earned in this drawer.
        if let find = UserDefaults.standard.string(forKey: "turnedUp") {
            turnedUp = CameraCatalog.all.first { $0.id == find }
            if turnedUp == nil, UserDefaults.standard.bool(forKey: "turnedUp") {
                turnedUp = Finds.shared.lying(pictures: model.records.count)
            }
        }
    }
    #endif

    /// Keep the labels upright and within reach even for a tiny, tilted print on the edge.
    private struct HeldPrintBounds: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            if let bounds = nextValue() { value = bounds }
        }
    }

    private func heldActions(_ record: PhotoRecord, at anchor: Anchor<CGRect>) -> some View {
        GeometryReader { desk in
            let print = desk[anchor]
            let insets = desk.safeAreaInsets
            let right = desk.size.width - insets.trailing - 8
            let bottom = desk.size.height - insets.bottom - 8
            Color.clear.overlay(alignment: .topLeading) {
                holdMenu(record)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .background(Color(red: 0.86, green: 0.74, blue: 0.56), in: RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.28), radius: 5, y: 3)
                    .alignmentGuide(.leading) { menu in
                        -max(insets.leading + 8, min(print.midX - menu.width / 2, right - menu.width))
                    }
                    .alignmentGuide(.top) { menu in
                        let below = print.maxY + 4
                        let above = print.minY - menu.height - 4
                        let y = below + menu.height <= bottom ? below : above
                        return -max(insets.top + 8, min(y, bottom - menu.height))
                    }
            }
        }
    }

    @ViewBuilder private func holdMenu(_ record: PhotoRecord) -> some View {
        HStack(spacing: 4) {
            Button(record.starred == true ? "UNSTAR" : "STAR") {
                held = nil
                Task { await model.setStar(record.id, to: record.starred != true) }
            }.buttonStyle(LabelTape(tape: .green, size: 11, minimumHitHeight: 44))
            SinglePrintShareButton(record: record, model: model)
                .buttonStyle(LabelTape(size: 11, minimumHitHeight: 44))
                .task(id: PrintCache.key(record)) { await model.loadLarge(for: record) }
            Button("SELECT") { held = nil; picked = [record.id]; selecting = true }
                .buttonStyle(LabelTape(tape: .blue, size: 11, minimumHitHeight: 44))
            Button("DELETE") { held = nil; binOne = record.id; confirmingBin = true }
                .buttonStyle(LabelTape(tape: .red, size: 11, minimumHitHeight: 44))
                .disabled(model.saving[record.id] != nil)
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
        Button { showingPicker = true } label: {
            Text("+ FROM PHOTOS").modifier(Taped(size: 11, lean: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Print pictures from Photos")
        Menu {
            Button("Backups & Photos", systemImage: "icloud") {
                welcomeProtection = false
                showingProtection = true
            }
            Button("About and credits", systemImage: "info.circle") { showingCredits = true }
        } label: {
            Text(DrawerProtection.shared.needsAttention ? "MORE !" : "MORE")
                .modifier(Taped(tape: DrawerProtection.shared.needsAttention ? .red : .blue, size: 11, lean: -1))
        }
        .accessibilityLabel("More, backups, Photos and credits")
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
        .background {
            // Fade only below the labels, even when the count moves to a second row.
            let wood = Color(red: 0.78, green: 0.64, blue: 0.46)
            VStack(spacing: 0) {
                wood
                LinearGradient(colors: [wood, wood.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 14)
            }
            .ignoresSafeArea(edges: [.top, .horizontal])
        }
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
        if model.cameraFilters.count > 1 || layout.starCount > 0 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button("ALL \(model.records.count)") { withAnimation(.snappy) { filter = nil; starredOnly = false } }
                        .buttonStyle(LabelTape(tape: filter == nil && !starredOnly ? .green : .black, size: 12))
                        .accessibilityLabel("Show everything")
                        .accessibilityAddTraits(filter == nil && !starredOnly ? .isSelected : [])
                    if layout.starCount > 0 {
                        Button("STARRED \(layout.starCount)") {
                            withAnimation(.snappy) { starredOnly.toggle(); filter = nil }
                        }
                        .buttonStyle(LabelTape(tape: starredOnly ? .green : .black, size: 12))
                        .accessibilityAddTraits(starredOnly ? .isSelected : [])
                    }
                    ForEach(model.cameraFilters) { camera in
                        Button("\(camera.label) \(camera.count)") {
                            withAnimation(.snappy) { filter = filter == camera.id ? nil : camera.id; starredOnly = false }
                        }
                        .buttonStyle(LabelTape(tape: filter == camera.id ? .green : .black, size: 12))
                        .accessibilityLabel("Show only the \(camera.name)")
                        .accessibilityValue(String(camera.count))
                        .accessibilityAddTraits(filter == camera.id ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6).padding(.horizontal, 14)
            }
            .mask(EdgeFade())
            .disabled(saveProgress != nil)
        }
    }

    @ViewBuilder private var tidyButton: some View {
        if !model.tidyMoments.isEmpty || !model.tidyRejects.isEmpty {
            Button("TIDY") { held = nil; showingTidy = true }
                .buttonStyle(LabelTape(tape: .green, size: 12, lean: -0.6))
                .disabled(saveProgress != nil)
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
        .disabled(saveProgress != nil)
    }

    private var summary: String {
        let videos = layout.videoCount, photos = model.records.count - videos
        var parts: [String] = []
        if photos > 0 { parts.append("\(photos) picture\(photos == 1 ? "" : "s")") }
        if videos > 0 { parts.append("\(videos) video\(videos == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    /// Fresh pictures land one after another, oldest of the new ones first, so the newest lands last, on top.
    private func freshOrder(_ id: UUID) -> Int {
        // Scrolling settled prints should never scan the entire drawer for each tile.
        guard model.fresh.contains(id), model.fresh.count > 1 else { return 0 }
        return model.records.reversed().prefix { $0.id != id }.count { model.fresh.contains($0.id) }
    }
}

/// A warm desk top for the prints to lie on.
struct Desk: View {
    var body: some View {
        ZStack {
            Color(red: 0.71, green: 0.52, blue: 0.33)
            // The bottom of a wooden drawer: boards running across, each its own shade, with grain that
            // wanders. Drawn once from a fixed seed, so it is the same wood every time.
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
                    // No knots: drawn as ovals they read as marks on the glass, not as part of the wood. The numbers
                    // a knot used are still drawn, so every board and line of grain stays exactly where it was.
                    if next() > 0.62 { for _ in 0..<15 { _ = next() } }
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
    var twist = PrintTwist()
    /// The picture with nothing cropped off, and the part of it (in fractions) that the print shows. While
    /// the picture is being pushed about, this is what moves under the frame, so nothing blank comes into view.
    var whole: CGImage?
    var window: CGRect?
    /// What sits in the writing space when the print is in hand: the words, a pen, and a corner to turn it by.
    var strip: AnyView?
    /// Whether a starred print wears its star. Not on a print being shared or saved.
    var showsStar = false
    var showsLookBadge = false

    @Environment(\.developing) private var developing
    private var isInstant: Bool { record.lookID == "instant" || record.lookID == PackCamera.peel.rawValue }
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
                        let translation = twist.translated(pan, aspect: shape)
                        let x = min(roomX, max(-roomX, (0.5 - window.midX) * size.width + translation.width))
                        let y = min(roomY, max(-roomY, (0.5 - window.midY) * size.height + translation.height))
                        Image(decorative: whole, scale: 1).resizable()
                            .frame(width: size.width, height: size.height)
                            .offset(x: x, y: y)
                            .frame(width: frame.size.width, height: frame.size.height)
                            .scaleEffect(Edits.fillScale(degrees: twist.inside, aspect: shape))
                            .rotationEffect(.degrees(twist.inside))
                        // The date stays in its corner while the picture moves under it, as it will be printed.
                        if record.dateStampOn, record.appliedSpec.hasDateStamp,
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
                        .scaleEffect(pinch * Edits.fillScale(degrees: twist.inside - twist.initial, aspect: shape))
                        .rotationEffect(.degrees(twist.inside - twist.initial))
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
            .overlay(alignment: .bottomLeading) {
                if showsLookBadge {
                    // Let the badge straddle the photo and its paper margin.
                    if record.lookID == record.cameraID, let custom = record.handmade {
                        HandmadeLookBadge(record: record, name: custom.name).offset(x:-3,y:11)
                    } else {
                        CameraLookBadge(camera: CameraCatalog.camera(id: record.lookID)).offset(x:-3,y:11)
                    }
                }
            }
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
                if record.isVideo, let duration = record.duration, duration > 0,
                   let rounded = Int(exactly: duration.rounded()) {
                    let seconds = max(1, rounded)
                    Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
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
                } else if hasCaption, record.showsCaption {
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

    private var hasCaption: Bool {
        // Keep the instant paper and the viewer controls even with a blank margin.
        strip != nil || isInstant || (record.showsCaption && (large || record.caption != nil))
    }

    /// The picture's own shape once it has been drawn (it may have been cropped or turned); a sensible guess before.
    private var shape: CGFloat {
        if let image { return CGFloat(image.width) / CGFloat(image.height) }
        return record.expectedAspect
    }

    /// What is written under the picture: your own words if you wrote any, otherwise where and when it came from.
    private var caption: String {
        if !large, record.caption == nil {
            return record.capturedAt.formatted(date: .abbreviated, time: .omitted)
        }
        return Self.caption(for: record)
    }

    static func caption(for record: PhotoRecord, compact: Bool = false) -> String {
        if let words = record.caption { return words }
        let name = record.handmade?.name ?? CameraCatalog.camera(id: record.cameraID).name
        if compact { return "\(name)\n\(record.capturedAt.formatted(date: .abbreviated, time: .omitted))" }
        return "\(name) · \(record.capturedAt.formatted(date: .abbreviated, time: .shortened))"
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
    let entrance: PrintEntrance
    let settled: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false
    @State private var developed = false

    func body(content: Content) -> some View {
        if isFresh && !reduceMotion {
            content
                // Undeveloped: a pale blank over the picture that clears from one corner, never evenly.
                .environment(\.developing, entrance.develops ? Developing(progress: developed ? 1 : 0, cool: entrance == .instant) : nil)
                .saturation(developed || !entrance.develops ? 1 : 0.05)
                .scaleEffect(landed ? 1 : 1.5)
                .offset(y: landed ? 0 : -700)
                .rotationEffect(.degrees(landed ? 0 : (order.isMultiple(of: 2) ? -24 : 24)))
                .opacity(landed ? 1 : 0)
                .task {
                    // They fly in quickly, one on the heels of the last, and a big batch takes no longer than a small one.
                    try? await Task.sleep(for: .milliseconds(120 + min(order, 12) * 70))
                    guard !Task.isCancelled else { return }
                    Feedback.print()
                    withAnimation(.spring(duration: 0.38, bounce: 0.3)) { landed = true }
                    if entrance.develops {
                        withAnimation(.linear(duration: 3.2).delay(0.15)) { developed = true }
                    }
                    try? await Task.sleep(for: .milliseconds(entrance.develops ? 3450 : 400))
                    settled()
                }
        } else if isFresh {
            content.task { settled() }
        } else {
            content
        }
    }
}

/// A small uneven pencil star, drawn on the paper.
struct PencilStar: View {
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

    func print(at point: CGPoint, among positions: [UUID: Int]) -> UUID? {
        // Only laid-out cells can be hit. Break overlaps in display order.
        var best: (id: UUID, distance: CGFloat, position: Int)?
        for (id, frame) in frames {
            guard let position = positions[id] else { continue }
            let distance = frame.contains(point) ? 0 : hypot(frame.midX - point.x, frame.midY - point.y)
            if let best, (best.distance, best.position) <= (distance, position) { continue }
            best = (id, distance, position)
        }
        return best?.id
    }
}

/// A lone photo makes its usual entrance. A lone clip plays in place from the first frame.
/// Swipe it away in any direction to drop it in with the others.
private struct SoloArrival: View {
    let record: PhotoRecord
    var image: CGImage?
    let model: ScrapbookModel
    let confirmingDelete: Bool
    /// Called once the print is out of the slot.
    var fed: () -> Void = {}
    /// Takes the print straight to the work bench.
    var edit: () -> Void = {}
    var delete: () -> Void
    var putAway: () -> Void
    /// How far it has come: 0 not yet, 1 lying there in full.
    @State private var out: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var developed = false
    @State private var drag = CGSize.zero
    @State private var leaving = false
    @State private var moviePaused = false

    private var entrance: PrintEntrance { PrintEntrance(record) }
    private var hasSlot: Bool { !record.isVideo && [.instant, .thermal, .printer].contains(entrance) }
    private var develops: Bool { entrance.develops }

    @ViewBuilder private var card: some View {
        if record.isVideo {
            MoviePage(record: record, thumbnail: image, model: model,
                      isCurrent: !leaving && !confirmingDelete, paused: $moviePaused)
        } else {
            PrintCard(record: record, image: image, large: true)
                .environment(\.developing, develops ? Developing(progress: developed ? 1 : 0, cool: entrance == .instant) : nil)
                .saturation(developed || !develops ? 1 : 0.05)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let top: CGFloat = geometry.size.height < 450 ? 20 : 46
            // Keep the caption and even a square instant print clear of the action row.
            let paper = Paper.stock(for: record)
            let aspect = image.map { CGFloat($0.width) / CGFloat($0.height) } ?? record.expectedAspect
            let sides = 2 * (record.isVideo ? 14 : paper.side)
            let room = max(1, geometry.size.height - top - 34 - 44 - (record.isVideo ? 7 : paper.top) - 86)
            let width = min(geometry.size.width * 0.86, room * aspect + sides)
            // On tall screens keep the buttons just beneath the print, wherever it lands.
            let inset = max(0, room - (width - sides) / aspect) / 2
            let slotY = top + inset
            ZStack(alignment: .top) {
                Color.black.opacity(leaving ? 0 : 0.32).ignoresSafeArea()
                    .onTapGesture { leave(toward: CGSize(width: 0, height: 1)) }
                // The darkroom's safelight, which goes out as the picture comes up.
                if entrance == .tray {
                    Color(red: 0.55, green: 0.03, blue: 0.0).opacity(developed || leaving ? 0 : 0.3).ignoresSafeArea().allowsHitTesting(false)
                }
                // The print, clipped so that it appears to come out of the slot rather than from above it.
                let away = 1 - out
                card
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(record.isVideo ? "New video" : "New photo")
                    .accessibilityHint("Swipe to put it in the drawer.")
                    .accessibilityAction(named: "Put it in the drawer") { leave(toward: CGSize(width: 0, height: 1)) }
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
                                withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.4)) { drag = .zero }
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
                HStack(spacing: 16) {
                    Button("↓ DRAWER") { leave(toward: CGSize(width: 0, height: 1)) }
                        .buttonStyle(LabelTape(size: 15, lean: -0.6, minimumHitHeight: 44))
                        .accessibilityLabel("Put it in the drawer")
                    Group {
                        if record.isVideo {
                            Button(moviePaused ? "PLAY" : "PAUSE") { moviePaused.toggle() }
                                .accessibilityLabel(moviePaused ? "Play this video" : "Pause this video")
                        } else {
                            Button("EDIT") { edit() }
                                .accessibilityLabel("Edit this picture")
                        }
                    }
                    .buttonStyle(LabelTape(tape: .green, size: 15, lean: 0.5, minimumHitHeight: 44))
                    Button("DELETE") { delete() }
                        .buttonStyle(LabelTape(tape: .red, size: 15, lean: -0.8, minimumHitHeight: 44))
                        .accessibilityLabel(record.isVideo ? "Delete this video" : "Delete this picture")
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 22 + inset)
                .opacity(out >= 1 && !leaving && drag == .zero ? 1 : 0)
                .animation(.easeOut(duration: 0.3), value: out >= 1)
            }
        }
        .task {
            // Even the shortest clip should be visible before its sound starts.
            if record.isVideo {
                out = 1
                fed()
                return
            }
            // Straight away: the print coming out is the first thing that happens when the phone opens.
            // With Reduce Motion the print is simply there, whatever camera it came from.
            if reduceMotion {
                Feedback.print()
                out = 1
                developed = true
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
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
                for step in 1...steps {
                    guard !Task.isCancelled, !leaving else { return }
                    withAnimation(.linear(duration: 0.035)) { out = CGFloat(step) / CGFloat(steps) }
                    tick.impactOccurred(intensity: 0.45)
                    try? await Task.sleep(for: .milliseconds(62))
                }
                if !Task.isCancelled, !leaving { fed() }
                return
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
            guard !Task.isCancelled, !leaving else { return }
            fed()
        }
        .accessibilityElement(children: .contain)
    }

    private func leave(toward direction: CGSize) {
        guard !leaving else { return }
        Feedback.print()
        if reduceMotion { putAway(); return }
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
            // A display camera must never resize the live preview or claim its touch targets.
            .environment(\.bodyIsActive, false)
            .environment(\.bodyIsLive, false)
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
