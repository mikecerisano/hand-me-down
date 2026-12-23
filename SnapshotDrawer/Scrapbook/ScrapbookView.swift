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
    /// The form opened because a backup was found, so bringing it back is what it should offer.
    @State private var offeringRestore = false
    /// Goes up when the app comes back while an empty drawer is still hoping for a backup.
    @State private var backupLook = 0
    @State private var showingDeleted = false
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
    /// True from the moment the tray comes up under a held print until that finger has let go.
    @State private var liftingFromHold = false
    /// When the finger that held a print came away. A tap anywhere after that puts the print back.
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
    /// Where every print lies, and which stretch of the drawer is in view.
    @State private var ground = DrawerFloor()
    /// The stretch being drawn, in steps, so that scrolling asks for new prints only now and then.
    @State private var seen: ClosedRange<Int>?
    private static let step: CGFloat = 120
    @State private var trip: Trip?
    /// The print a pinch began on, which must not be lost as the rest are dealt out round it.
    @State private var pinched: UUID?
    /// Lets go of itself even when the system takes a pinch away part way.
    @GestureState private var pinchingNow = false
    /// The drawer is being scrolled, or has not yet come to rest.
    @State private var scrolling = false
    @AccessibilityFocusState private var spoken: UUID?
    @ScaledMetric(relativeTo: .body) private var labelScale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    /// A sweep under way: the print it began on, what was picked before it, and whether it picks or unpicks.
    @State private var sweep: (from: UUID, before: Set<UUID>, picks: Bool)?
    @State private var confirmingBin = false
    @State private var deletingSolo = false
    private let exports: DrawerExports
    private var saveProgress: String? { exports.progress }
    private var lastSave: PhotoSaveBatch? { exports.batch }
    /// Prints the last save did not get to Photos and which are still here to be tried again.
    private var unsaved: [PhotoRecord] { lastSave?.unsaved(in: model.records) ?? [] }
    /// How the last save went. Before the drawer has loaded, nothing in it can be called gone.
    private var saveWords: String? {
        model.loadState == .ready ? lastSave?.message(in: model.records) : lastSave?.message
    }
    /// The copy in hand cannot be called back, so a save of one print has nothing to stop.
    private var canStop: Bool { saveProgress != nil && (lastSave?.remaining.count ?? 0) > 1 }
    @Environment(HingeRouting.self) private var trial
    /// Pictures chosen from the phone's own library, on their way to being printed.
    @State private var broughtIn: [PhotosPickerItem] = []
    @State private var showingPicker = false

    /// Somewhere the drawer is on its way to: one print, or the top when there is none.
    private struct Trip: Equatable {
        let token = UUID()
        let print: UUID?
        var animated = true
        /// Set out even if the print can be seen already.
        var always = false
        /// A print in hand has to show all of itself, and the drawer moves no further than it must for that.
        var whole = false
        /// Time for the wood to be laid out afresh, or for something to finish sliding over it.
        var delay = Duration.milliseconds(60)
    }

    /// The camera lying among the prints that has just been picked up to look at.
    @State private var turnedUp: CameraSpec?
    @Environment(\.backToCamera) private var backToCamera
    private let cameras: CameraModel?

    /// What is about to be deleted: the one print held, or everything picked.
    private var binning: [PhotoRecord] {
        if let binOne { return model.records.filter { $0.id == binOne } }
        return visiblePicks
    }

    /// The cameras down the side, put away to a narrow strip.
    @AppStorage("camerasTucked") private var camerasTucked = false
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
        _model = State(initialValue: ScrapbookModel(library: library, imports: exports.imports))
        self.cameras = cameras
        self.exports = exports
        switch HeldSave.reopening(exports.batch, held: HeldSave.print) {
        case .nothing: break
        case .held(let id):
            _held = State(initialValue: id)
            _holdLetGo = State(initialValue: .distantPast)
        case .picking(let ids):
            _selecting = State(initialValue: true)
            _picked = State(initialValue: ids)
        }
    }

    private var protectionOffer: ScrapbookModel.ProtectionOffer {
        guard !protectionOffered && PhotoLibrary.scratchDirectory == nil &&
              solo == nil && selected == nil && !selecting && !showingBag && !showingPicker && !showingTidy &&
              !showingCredits && !showingDeleted && !showingProtection && turnedUp == nil && !confirmingBin && held == nil &&
              model.storageError == nil && trial.workshop.session == nil else { return .wait }
        return model.protectionOffer
    }

    /// A new phone can take a while to hear about a backup, so an empty drawer asks more than once.
    private func backupIsWaiting() async throws -> Bool {
        for pause in [0, 5, 15, 30] {
            try await Task.sleep(for: .seconds(pause))
            if let (account, versions) = try? await DrawerProtection.shared.cloudVersions() {
                if !versions.isEmpty { return true }
                // Cameras can be backed up before there are any prints.
                if await DrawerProtection.shared.cloudCameras(account).found { return true }
            }
            guard model.records.isEmpty, DrawerCloud.current != nil else { return false }
        }
        return false
    }

    private struct BackupAsk: Equatable { let offer: ScrapbookModel.ProtectionOffer; let look: Int }

    var body: some View {
        furnished
        .task(id: BackupAsk(offer: protectionOffer, look: backupLook)) {
            let offer = protectionOffer
            guard offer != .wait else { return }
            do {
                try await Task.sleep(for: .milliseconds(700))
                if offer == .onlyToRestore { guard try await backupIsWaiting() else { return } }
            } catch { return }
            guard !Task.isCancelled, protectionOffer == offer else { return }
            welcomeProtection = true
            offeringRestore = offer == .onlyToRestore
            showingProtection = true
        }
        .sheet(isPresented: $showingProtection) {
            // The form puts Restore on its first page only for a drawer it is told is empty.
            DrawerProtectionSheet(library: model.library, count: offeringRestore ? 0 : model.records.count, welcome: welcomeProtection)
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
                    clearIfDone()
                }
            }
            Button("Cancel", role: .cancel) { binOne = nil }
        } message: {
            Text(DeleteWords.recovery(count: binning.count))
        }
        .task(id: model.tidyCandidates, priority: .background) {
            await model.tidy()
        }
        .onAppear {
            Feedback.drawer()
            // A held print that was saved after the drawer closed has nothing more to say.
            if HeldSave.reopening(exports.batch, held: HeldSave.print) == .nothing { exports.clearIfFinished() }
        }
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
        .overlay(alignment: .topTrailing) {
            // With prints out, it is beside SELECT.
            if model.records.isEmpty, selected == nil, solo == nil, !showingBag { undoDelete }
        }
        // Modal or not, what lies underneath still answered VoiceOver where a label above was in the same place.
        .accessibilityHidden(selected != nil || showingBag)
        .overlay {
            // Looking at a picture is picking its print up off the desk, not going to another screen.
            if let selected {
                PrintViewer(start: selected, model: model, filter: filter, starredOnly: starredOnly, fromSlot: cameFromSlot) {
                    self.selected = nil
                    cameFromSlot = false
                    returnToPrint(from: selected.id)
                }
                // The drawer follows underneath, so it is already in the right place when the print is put down.
                .onChange(of: model.lastViewed) { _, id in
                    if let id { trip = Trip(print: id, animated: false) }
                }
                .overlay(alignment: .topTrailing) { undoDelete }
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
                .accessibilityAction(.escape) { withAnimation(.easeIn(duration: 0.2)) { showingBag = false } }
            }
        }
        .statusBarHidden()
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in today = .now }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            today = .now
            // Somebody may be back from signing in to iCloud.
            if protectionOffer == .onlyToRestore { backupLook += 1 }
        }
        .onDisappear {
            clearIfDone()
            exports.drawerClosed()
            PrintShapes.shared.hold(false)
        }
        .onChange(of: moving) { _, moving in PrintShapes.shared.hold(moving) }
        .onChange(of: pinchingNow) { _, now in if !now { settlePinch(felt: false) } }
        .onChange(of: picked) { _, ids in
            if ids != lastSave?.selection { clearIfDone() }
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
            // A print that has left the drawer cannot stay in hand.
            if let held {
                if model.records.contains(where: { $0.id == held }) {
                    trip = Trip(print: held, whole: true, delay: .milliseconds(400))
                } else {
                    self.held = nil
                }
            }
            // A print deleted and then put back drops in like any other, even one that first came out of the slot.
            presentedSolo.formIntersection(model.records.map(\.id))
            if let filter, !model.records.contains(where: { $0.cameraID == filter }) { self.filter = nil }
        }
        .onChange(of: layout.starCount) { _, stars in
            if starredOnly && stars == 0 { starredOnly = false }
        }
    }

    /// The desk and what opens over it. Also apart from `body` for the compiler's sake.
    private var furnished: some View {
        desk
        .task(id: model.loadState == .ready ? exports.imports.news : nil) { await tellNews() }
        // Every print's shape is found out before it is scrolled to, so the rows need dealing out only once.
        .task(id: model.loadState == .ready ? model.records.count : 0, priority: .utility) {
            await PrintShapes.shared.measure(model.records, library: model.library)
        }
        .onChange(of: model.loadState) { _, state in
            if state == .ready { dropWhatHasGone() }
        }
        .sheet(isPresented: $showingTidy) { TidyView(model: model) }
        .sheet(isPresented: $showingCredits) { AboutNote() }
        .sheet(isPresented: $showingDeleted) {
            NavigationStack {
                RecentlyDeletedView(library: model.library)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { showingDeleted = false } }
                    }
            }
        }
        .photosPicker(isPresented: $showingPicker, selection: $broughtIn, matching: .images)
        .alert("That didn’t work", isPresented: Binding(get: { model.storageError != nil && !showingTidy },
                                                        set: { if !$0 { model.storageError = nil } })) {
            if model.storageError == PhotoSaveResult.noAccess.message {
                Button("Open Settings") { model.storageError = nil; OrientationLock.openSettings() }
            }
            Button("OK") { model.storageError = nil }
        } message: { Text(model.storageError ?? "") }
    }

    /// The desk with everything lying on it. Apart from `body` so that each stays quick for the compiler to check.
    private var desk: some View {
        GeometryReader { room in
            let besides = DrawerRoom.besides(width: room.size.width)
            let ends = DrawerRoom.ends(hole: Device.hasHinge ? room.cameraHole : nil, room: room.size)
            ZStack {
                Desk()
                if model.loadState == .unavailable {
                    VStack(spacing: 14) {
                        Text("Couldn’t open the drawer.").font(.custom("AvenirNext-DemiBold", size: 18))
                            .foregroundStyle(Self.ink)
                        Button("TRY AGAIN") { Task { await model.reload() } }.buttonStyle(LabelTape(tape: .blue))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .safeAreaInset(edge: .bottom, spacing: 0) { drawerFooter(clear: ends.trailing) }
                } else if model.loadState == .ready, model.records.isEmpty {
                    EmptyDrawer()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .safeAreaInset(edge: .bottom, spacing: 0) { drawerFooter(clear: ends.trailing) }
                } else {
                    let compartment = besides && !model.records.isEmpty
                    HStack(spacing: 0) {
                        if compartment { rail(upright: true).zIndex(1) }
                        prints(in: CGSize(width: room.size.width - (compartment ? DrawerRoom.side(tucked: camerasTucked, hinge: Device.hasHinge) : 0), height: room.size.height), besides: besides)
                            // The scroll view allows for the controls' actual height, including wrapped labels and save feedback.
                            .safeAreaInset(edge: .bottom, spacing: 0) { drawerFooter(clear: ends.trailing) }
                    }
                    .opacity(waitingForSolo && !soloFedOut ? 0 : 1)
                    .animation(.easeOut(duration: 0.5), value: soloFedOut)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A tap anywhere above the tray puts a held print back. A moment later, so that whatever was
            // tapped has seen that a print was up, and does nothing else.
            .simultaneousGesture(TapGesture().onEnded {
                guard held != nil, let at = holdLetGo, Date().timeIntervalSince(at) > 0.3 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { putBack() }
            })
            .safeAreaInset(edge: .bottom, spacing: 0) { tray(wide: besides, ends: ends) }
            .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: trayIsUp)
        }
        .accessibilityHidden(solo != nil || turnedUp != nil)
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
            if selecting || selected != nil || showingBag || showingTidy || showingCredits || showingDeleted || showingPicker || showingProtection ||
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
            printPicked(items)
        }
        .animation(.easeInOut(duration: 0.2), value: exports.imports.news)
        .animation(.easeInOut(duration: 0.2), value: exports.imports.printing == nil)
    }

    /// Prints pictures chosen from Photos, which carries on if the drawer is closed.
    private func printPicked(_ items: [PhotosPickerItem]) {
        // The drawer can open before the camera screen has ever appeared.
        // Keep one camera and one set of adjustments for the whole selection.
        let body = cameras?.camera ?? Finds.shared.lastCamera
        let camera = ScrapbookModel.ImportCamera(body.id, workshopData:body.workshopRevision?.data)
        exports.imports.start(count: items.count, camera: camera, library: model.library) { index in
            guard let data = try? await items[index].loadTransferable(type: Data.self) else { return nil }
            return (data, items[index].supportedContentTypes.first?.preferredFilenameExtension ?? "jpg")
        }
    }

    /// Ends a batch from Photos at its new prints, and says if any never came. If the drawer was closed when
    /// it finished, this happens the next time it opens.
    private func tellNews() async {
        guard let news = exports.imports.news, model.loadState == .ready else { return }
        await model.reload()
        guard !Task.isCancelled, model.loadState == .ready else { return }
        showPrinted(news.prints)
        // Only time with the note in view counts.
        var shown = news.trouble == nil ? 7 : 0
        while shown < 7 {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            guard selected == nil, solo == nil, !showingBag, !showingPicker, !showingTidy, !showingDeleted, !showingCredits, !showingProtection else { continue }
            shown += 1
            exports.imports.newsSeen()
        }
        exports.imports.newsRead()
    }

    /// An old picture lands on its own day, which can be a long way down.
    private func showPrinted(_ prints: Set<UUID>) {
        // Leave somebody who has started on something else where they are.
        // A picture just taken comes first too.
        guard !selecting, selected == nil, solo == nil, !showingBag, model.fresh.isSubset(of: prints),
              let newest = model.records.first(where: { prints.contains($0.id) }) else { return }
        if filter != nil || starredOnly { filter = nil; starredOnly = false }
        // Those already lying in view stay put. The rest drop in when the drawer reaches them.
        model.deal(prints.subtracting(ground.idsInView))
        trip = Trip(print: newest.id, always: true, delay: .milliseconds(150))
    }

    @ViewBuilder private func drawerFooter(clear: CGFloat) -> some View {
        if solo == nil, !trayIsUp {
            VStack(spacing: 6) {
                saveNote
                drawerNotes
                labelsAndFind.padding(.trailing, clear)
            }
        }
    }

    /// How a batch from Photos is going.
    @ViewBuilder private var drawerNotes: some View {
        if let note = exports.imports.printing?.message ?? exports.imports.news?.trouble {
            noted(note)
        }
    }

    /// Top right, under the labels: over a print, and in a drawer left empty.
    private var undoDelete: some View {
        PutBackTape(model: model).padding(.top, 52).padding(.trailing, 14)
    }

    private func noted(_ note: String) -> some View {
        Text(note).font(.custom("AvenirNext-DemiBold", size: 14)).monospacedDigit().foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 16)
            .transition(.opacity)
    }

    /// A save goes on while the drawer is looked through. With the tray down, this says how it is going and how it went.
    @ViewBuilder private var saveNote: some View {
        if let words = saveProgress ?? saveWords {
            VStack(spacing: 0) {
                noted(words)
                if saveProgress != nil {
                    if canStop { StopSaving { exports.stop() } }
                } else if unsaved.isEmpty {
                    EmptyView()
                } else if lastSave?.failure == .noAccess {
                    Button("OPEN SETTINGS") { OrientationLock.openSettings() }.buttonStyle(LabelTape(tape: .blue, size: 13, lean: 0.5))
                } else {
                    Button("SAVE THE REST") { saveTheRest() }.buttonStyle(LabelTape(tape: .green, size: 13, lean: 0.5))
                }
            }
            .task(id: saveProgress == nil) {
                guard saveProgress == nil else { return }
                var shown = 0
                while shown < (unsaved.isEmpty ? 7 : 30) {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    // Only time with the note in view counts.
                    if selected == nil, solo == nil, !showingBag, !showingTidy, !showingPicker, !showingDeleted, !showingCredits, !showingProtection { shown += 1 }
                }
                exports.clearIfFinished()
            }
        }
    }

    /// Only what is still to be saved, so nothing goes to Photos twice even if some prints have since been deleted.
    private func saveTheRest() {
        guard let batch = lastSave else { return }
        let rest = unsaved
        guard !rest.isEmpty else { exports.clearIfFinished(); return }
        saveSelection(rest, kind: batch.kind)
    }

    @ViewBuilder private var labelsAndFind: some View {
        if widthClass == .compact {
            // On a narrow screen a found camera lies above the labels, never across them, however many rows they take.
            VStack(spacing: 0) {
                foundCamera.padding(.bottom, 10)
                labelRows
            }
        } else {
            ZStack(alignment: .bottom) {
                labelRows
                foundCamera.padding(.bottom, 14)
            }
        }
    }

    private var labelRows: some View {
        // Said in full where there is room; shorter on an upright phone, so none runs off the edge.
        // With large text they take more rows, and the way back to the camera always has one to itself.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { cameraLabel; bagLabel(short: false); photosLabel; moreLabel }
            HStack(spacing: 8) { cameraLabel; bagLabel(short: true); photosLabel; moreLabel }
            VStack(alignment: .trailing, spacing: 0) {
                cameraLabel
                HStack(spacing: 8) { bagLabel(short: true); photosLabel; moreLabel }
            }
            VStack(alignment: .trailing, spacing: 0) {
                cameraLabel
                photosLabel
                HStack(spacing: 8) { bagLabel(short: true); moreLabel }
            }
            VStack(alignment: .trailing, spacing: 0) { cameraLabel; photosLabel; bagLabel(short: true); moreLabel }
        }
        // The labels' own touch areas make up the rest of the margin.
        .padding(.horizontal, 16).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private var foundCamera: some View {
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
            .padding(.leading, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityLabel("Something is lying in the drawer")
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var trayIsUp: Bool { selecting || held != nil }

    /// What is in hand: the one print held, or everything picked.
    private var inHand: [PhotoRecord] {
        if !selecting, let held { return model.records.filter { $0.id == held } }
        return visiblePicks
    }

    /// The front of the drawer, for one print or fifty.
    @ViewBuilder private func tray(wide: Bool, ends: (leading: CGFloat, trailing: CGFloat)) -> some View {
        if trayIsUp {
            let chosen = inHand
            let ids = Set(chosen.map(\.id))
            let receipt = lastSave.flatMap { $0.selection == ids ? $0 : nil }
            // Others may have been picked while a save went on. If any of those failed, that is still said.
            let news = receipt ?? (lastSave?.hasUnfinishedCopies == true ? lastSave : nil)
            let owed = saveProgress == nil && !unsaved.isEmpty
            let needsSettings = owed && lastSave?.failure == .noAccess
            VStack(spacing: 6) {
                drawerNotes
                DrawerTray(records: chosen,
                           plan: TrayPlan(chosen, held: !selecting, batch: receipt, busy: saveProgress != nil,
                                          leaving: chosen.contains { model.saving[$0.id] != nil }),
                           message: saveProgress ?? (news == nil ? nil : saveWords),
                           needsSettings: needsSettings,
                           wide: wide, ends: ends, stop: canStop ? { exports.stop() } : nil,
                           // For these very prints, SAVE itself says RETRY.
                           saveRest: owed && receipt == nil && !needsSettings ? { saveTheRest() } : nil,
                           printer: model.sharePrinter) { put(chosen, in: $0) }
            }
            .transition(reduceMotion ? AnyTransition.opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func put(_ chosen: [PhotoRecord], in place: TrayPlan.Place) {
        guard let first = chosen.first else { return }
        switch place {
        case .star:
            if selecting {
                let ids = Set(chosen.map(\.id))
                Task { await model.setStars(ids) }
            } else {
                putBack()
                toggleStar(first)
            }
        case .spare:
            if selecting { saveSelection(chosen, kind: .originals) } else { putBack(); startSelecting(first) }
        case .share: break // The well opens the share sheet itself.
        case .save: saveSelection(chosen, kind: .prints)
        case .delete:
            if selecting { confirmingBin = true } else { putBack(); askToDelete(first) }
        }
    }

    /// Lets go of a held print. If it is still being saved, the drawer says how that went.
    private func putBack() {
        guard held != nil else { return }
        held = nil
        clearIfDone()
    }

    /// Forgets a save with nothing left to do. One that fell short is kept, so the drawer can say so and offer the rest.
    private func clearIfDone() {
        // Until the drawer has loaded, its prints only look as if they have gone.
        let done = model.loadState == .ready ? lastSave?.isSettled(in: model.records) : lastSave.map { !$0.hasUnfinishedCopies }
        if done == true { exports.clearIfFinished() }
    }

    /// The drawer opens again with the prints a save was begun for. Any may have been deleted in between.
    private func dropWhatHasGone() {
        let here = Set(model.records.map(\.id))
        if let held, !here.contains(held) {
            self.held = nil
            clearIfDone()
        }
        // Everything still to be saved has been deleted since, so there is nothing to come back up for.
        if saveProgress == nil, let batch = lastSave, batch.hasUnfinishedCopies, batch.isSettled(in: model.records) {
            held = nil
            selecting = false
            picked = []
            clearIfDone()
        }
        if selecting, picked.isDisjoint(with: here) {
            selecting = false
            picked = []
        }
    }

    private func saveSelection(_ chosen: [PhotoRecord], kind: PhotoSaveBatch.Kind) {
        HeldSave.print = selecting ? nil : chosen.first?.id
        exports.start(chosen, kind: kind) { [model] record, plain in
            // It may have been cropped or written on while it waited its turn. The library knows it as it is now,
            // even if this drawer has been closed since.
            let latest = await model.library.all().first { $0.id == record.id } ?? record
            return await model.saveToPhotos(latest, plain: plain)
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
        // `-holdFirst YES` holds the first print, with the tray up, for a simulator screenshot.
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

    private func toggleStar(_ record: PhotoRecord) {
        Task { await model.setStar(record.id, to: record.starred != true) }
    }

    private func startSelecting(_ record: PhotoRecord) {
        picked = [record.id]
        selecting = true
    }

    private func askToDelete(_ record: PhotoRecord) {
        binOne = record.id
        confirmingBin = true
    }

    private static let ink = Color(red: 0.25, green: 0.16, blue: 0.09)

    // The labels along the bottom of the drawer: back to the camera, the bag, bringing pictures in, and more.
    @ViewBuilder private var cameraLabel: some View {
        if let backToCamera {
            Button("‹ CAMERA") { backToCamera() }
                .buttonStyle(LabelTape(tape: .red, size: 14, lean: 0.6))
                .accessibilityLabel("Back to the camera")
        }
    }

    private func bagLabel(short: Bool) -> some View {
        Button(short ? "BAG" : "CAMERA BAG") { withAnimation(.easeOut(duration: 0.25)) { showingBag = true } }
            .buttonStyle(LabelTape(tape: .blue, size: 11, lean: -0.6))
            .accessibilityLabel("Camera bag: choose which cameras to carry and set each one up")
    }

    /// Any picture already on the phone can be printed by the camera in hand, then reprinted as any other.
    private var photosLabel: some View {
        Button("+ FROM PHOTOS") { showingPicker = true }
            .buttonStyle(LabelTape(size: 11, lean: 0.8))
            .disabled(exports.imports.printing != nil)
            .accessibilityLabel("Print pictures from Photos")
    }

    private var moreLabel: some View {
        Menu {
            Button("Recently Deleted", systemImage: "trash") { showingDeleted = true }
            Button("Backups & Photos", systemImage: "icloud") {
                welcomeProtection = false
                offeringRestore = false
                showingProtection = true
            }
            Button("About", systemImage: "info.circle") { showingCredits = true }
        } label: {
            Text(DrawerProtection.shared.needsAttention ? "MORE !" : "MORE")
                .modifier(Taped(tape: DrawerProtection.shared.needsAttention ? .red : .blue, size: 11, lean: -1))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More: Recently Deleted, backups and about")
        .accessibilityValue(DrawerProtection.shared.needsAttention ? "Backup needs attention" : "")
    }

    private var hasTidy: Bool { !model.tidyMoments.isEmpty || !model.tidyRejects.isEmpty }

    @ViewBuilder private var tidyButton: some View {
        if hasTidy {
            Button("TIDY") { putBack(); showingTidy = true }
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
        .accessibilityInputLabels(selecting ? ["Done", "Stop selecting"] : ["Select", "Select pictures"])
    }

    /// Fresh pictures land one after another, oldest of the new ones first, so the newest lands last, on top.
    private func freshOrder(_ id: UUID) -> Int {
        // Scrolling settled prints should never scan the entire drawer for each tile.
        guard model.fresh.contains(id), model.fresh.count > 1 else { return 0 }
        return model.records.reversed().prefix { $0.id != id }.count { model.fresh.contains($0.id) }
    }
}

// MARK: - The prints and the cameras they came from

extension ScrapbookView {
    private var waitingForSolo: Bool {
        !selecting && (model.soloArrival.map { !presentedSolo.contains($0.id) } ?? false)
    }

    private static let marker = "going to", top = "top", rest = "rest"
    /// Bare wood above the first row.
    private static let above: CGFloat = 2

    /// Everything lying loose in the drawer, dealt out to fill the width it has.
    private func prints(in room: CGSize, besides: Bool) -> some View {
        let margin: CGFloat = besides ? 20 : 16
        let grid = layout
        let size = min(Self.largest, max(Self.smallest, printWidth * pinching))
        // Pinched larger or smaller, the prints are dealt out again to fit: more in a row, or fewer and bigger.
        let spread = ground.lay(grid, width: max(1, room.width - margin * 2), pictureHeight: DrawerRoom.pictureHeight(printWidth: size),
                                scale: min(labelScale, DrawerFloor.largestScale), shapes: .shared)
        return ScrollViewReader { scroller in
            ScrollView {
                laidOut(grid, spread, height: room.height)
                    // While picking, a finger swept sideways across the prints picks every one from the first
                    // to wherever it has got to, as in Photos. Up and down still scrolls.
                    .gesture(SweepRecognizer(enabled: selecting,
                                             changed: { swept(from: $0, to: $1, among: grid.order) }, ended: { sweep = nil }))
                    .padding(.horizontal, margin).padding(.top, Self.above).padding(.bottom, 30)
            }
            .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, now in note(now) }
            .onScrollPhaseChange { _, phase in
                scrolling = phase != .idle
                // Only a finger dragging the drawer. The drawer moves by itself to bring a held print clear of the tray.
                if phase == .interacting {
                    ground.keeping = nil
                    // Nor is it to be taken anywhere it was still waiting to go.
                    trip = nil
                    putBack()
                }
            }
            // Newly learned shapes have dealt the prints out again. What was in view stays in view.
            .onChange(of: PrintShapes.shared.revision) {
                guard ground.rest != nil else { return }
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { scroller.scrollTo(Self.rest, anchor: .top) }
            }
            .scrollDisabled(sweep != nil)
            .task(id: trip) { await go(with: scroller) }
        }
        .onAppear {
            scrolling = false
            if ground.viewport == .zero { ground.viewport = CGRect(x: 0, y: 0, width: room.width, height: room.height * 0.75) }
        }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { ground.pinchCorner = $0 }
        .simultaneousGesture(resizing)
        .accessibilityAction(named: "Larger prints") { resize(by: 1.4) }
        .accessibilityAction(named: "Smaller prints") { resize(by: 1 / 1.4) }
        .overlay { if grid.visible.isEmpty, !model.records.isEmpty { nothingLeft } }
        // The slot a lone new print comes out of takes the title's place while it is out.
        .safeAreaInset(edge: .top, spacing: 6) {
            VStack(spacing: 0) {
                let along = !besides && (model.cameraFilters.count > 1 || grid.starCount > 0)
                titleBar(besides: besides, solid: along)
                if along { rail(upright: false) }
            }
            .opacity(solo == nil ? 1 : 0).animation(.easeOut(duration: 0.3), value: solo?.id)
        }
    }

    /// One print and its place on the wood.
    private struct Lying: Identifiable {
        let record: PhotoRecord
        let frame: CGRect
        let position: Int
        var id: UUID { record.id }
    }

    /// Only what is in view, and a little either side of it, is really there. Every print keeps its own place
    /// whatever row it lands in, so a pinch slides it there and never blanks it.
    private func laidOut(_ grid: DrawerLayout, _ spread: DrawerSpread, height: CGFloat) -> some View {
        let rows = drawnRows(of: spread, height: height)
        let lying = spread.prints(in: rows).map { Lying(record: grid.visible[$0], frame: spread.frames[$0], position: $0) }
        let dates = spread.headings.filter { rows.contains($0.row) }
        return ZStack(alignment: .topLeading) {
            Color.clear.frame(width: 1, height: 1).id(Self.top).accessibilityHidden(true)
            // Stands where the print is, because the print itself may be too far off to have been drawn.
            if let trip, let goal = trip.print.flatMap({ ground.frame(of: $0) }) {
                let place = trip.whole ? DrawerFloor.lifted(goal) : goal
                peg(Self.marker, at: place.minY, height: place.height)
            }
            if let rest = ground.rest { peg(Self.rest, at: rest, height: 1) }
            ForEach(dates, id: \.title) { date in
                heading(date, prints: grid.days[date.day].records.map(\.id))
                    .offset(x: date.x, y: date.y)
                    // Read out just before the first of its prints, though two days can share a row.
                    .accessibilitySortPriority(0.5 - Double(grid.days[date.day].records.first.flatMap { grid.positions[$0.id] } ?? 0))
                    .zIndex(50)
            }
            ForEach(lying) { print in
                cell(print.record, longest: max(print.frame.width, print.frame.height))
                    .frame(width: print.frame.width, height: print.frame.height)
                    .offset(x: print.frame.minX, y: print.frame.minY)
                    .accessibilitySortPriority(-Double(print.position))
                    .zIndex(held == print.id ? 100 : (model.fresh.contains(print.id) ? 60 : Double(print.id.uuid.7) / 255))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: max(1, spread.height), alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .coordinateSpace(.named("desk"))
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { ground.woodCorner = $0 }
    }

    /// Something for the scroll view to go to, at any height on the wood.
    private func peg(_ name: String, at top: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(width: 1, height: max(0, top))
            Color.clear.frame(width: 1, height: max(1, height)).id(name)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func drawnRows(of spread: DrawerSpread, height: CGFloat) -> Range<Int> {
        var upper = seen.map { CGFloat($0.lowerBound) * Self.step } ?? 0
        var lower = seen.map { CGFloat($0.upperBound) * Self.step } ?? height
        // Fewer prints lie here than a moment ago, and the drawer has not yet scrolled back to them.
        if upper > spread.height { lower = spread.height; upper = lower - height }
        var near = max(200, spread.rows.first.map { $0.bottom - $0.top } ?? 0)
        // Read print by print, the next must be there before the drawer has scrolled to it.
        if voiceOver || switchControl { near = max(near, height) }
        return spread.rows(from: upper - near, to: lower + near)
    }

    private func note(_ now: ScrollGeometry) {
        let top = now.contentOffset.y - Self.above
        ground.viewport = CGRect(x: 0, y: top + now.contentInsets.top, width: now.containerSize.width,
                                 height: max(0, now.containerSize.height - now.contentInsets.top - now.contentInsets.bottom))
        let first = Int((top / Self.step).rounded(.down)), last = Int(((top + now.containerSize.height) / Self.step).rounded(.up))
        let steps = first...max(first, last)
        if steps != seen { seen = steps }
    }

    private func go(with scroller: ScrollViewProxy) async {
        guard let trip else { return }
        try? await Task.sleep(for: trip.delay)
        guard !Task.isCancelled else { return }
        ground.keeping = trip.print
        var anchor: UnitPoint? = .top
        if let id = trip.print {
            guard let frame = ground.frame(of: id) else { return }
            let shown = trip.whole ? DrawerFloor.showsWhole(frame, in: ground.viewport) : ground.inView(id)
            guard trip.always || !shown else { return }
            // With no anchor the drawer moves only as far as it must.
            anchor = trip.whole && DrawerFloor.lifted(frame).height <= ground.viewport.height ? nil : .center
        }
        withAnimation(trip.animated && !reduceMotion ? .default : nil) {
            scroller.scrollTo(trip.print == nil ? Self.top : Self.marker, anchor: anchor)
        }
    }

    /// A print put down is found where it lies, however far the viewer had been leafed through.
    private func returnToPrint(from start: UUID) {
        let last = model.lastViewed ?? start
        trip = Trip(print: last, animated: false)
        guard UIAccessibility.isVoiceOverRunning else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if selected == nil { spoken = last }
        }
    }

    private func swept(from start: CGPoint, to here: CGPoint, among order: [UUID]) {
        if sweep == nil {
            guard let first = ground.spread.print(at: start), order.indices.contains(first) else { return }
            sweep = (order[first], picked, !picked.contains(order[first]))
        }
        guard let sweep, let from = order.firstIndex(of: sweep.from),
              let to = ground.spread.print(at: here), order.indices.contains(to) else { return }
        let swept = Set(order[min(from, to)...max(from, to)])
        let now = sweep.picks ? sweep.before.union(swept) : sweep.before.subtracting(swept)
        if now != picked {
            picked = now
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    /// Without a pinch. The print being read out stays the one being read out, wherever it is dealt to.
    private func resize(by factor: Double) {
        let reading = spoken
        withAnimation(reduceMotion ? nil : .default) { printWidth = min(Self.largest, max(Self.smallest, printWidth * factor)) }
        guard let reading else { return }
        trip = Trip(print: reading, animated: false)
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if selected == nil { spoken = reading }
        }
    }

    private var resizing: some Gesture {
        MagnifyGesture()
            .updating($pinchingNow) { _, now, _ in now = true }
            .onChanged { value in
                guard selected == nil, solo == nil else { return }
                if pinched == nil {
                    pinched = ground.spread.print(at: ground.place(ofPinch: value.startLocation)).map { ground.spread.ids[$0] }
                }
                withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.15)) { pinching = value.magnification }
            }
            .onEnded { _ in settlePinch(felt: true) }
    }

    /// Also when the system takes the touch away, which ends no gesture.
    private func settlePinch(felt: Bool) {
        guard pinching != 1 || pinched != nil else { return }
        defer { pinched = nil }
        guard selected == nil, solo == nil else { pinching = 1; return }
        let settled = min(Self.largest, max(Self.smallest, printWidth * pinching))
        // Carried over in one step, so the prints do not shift as the fingers lift.
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { printWidth = settled; pinching = 1 }
        if felt { UISelectionFeedbackGenerator().selectionChanged() }
        // The one between the fingers may have been dealt out of sight.
        if let pinched { trip = Trip(print: pinched) }
    }

    /// A day's date on blue tape. While picking, pressing it picks the whole day.
    private func heading(_ date: DrawerSpread.Heading, prints: [UUID]) -> some View {
        let all = selecting && DrawerPicks.has(prints, in: picked)
        return Group {
            if selecting {
                Button(date.title) { pick(prints) }
                    .buttonStyle(LabelTape(tape: all ? .green : .blue, size: DrawerFloor.labelSize, lean: -0.8))
                    .accessibilityLabel("Pick everything from \(date.title)")
                    .accessibilityAddTraits(all ? [.isHeader, .isSelected] : .isHeader)
            } else {
                Text(date.title).modifier(Taped(tape: .blue, size: DrawerFloor.labelSize, lean: -0.8))
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .frame(height: DrawerFloor.labelHeight(scale: min(labelScale, DrawerFloor.largestScale)))
    }

    private func pick(_ prints: [UUID]) {
        picked = DrawerPicks.toggling(prints, in: picked)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func tapped(_ record: PhotoRecord) {
        if selecting {
            if picked.contains(record.id) { picked.remove(record.id) } else { picked.insert(record.id) }
        } else if liftingFromHold {
            // The finger that held the print is only now letting go: the tray stays.
            liftingFromHold = false
        } else if held == nil {
            model.dropPutBackOffer()
            selected = record
        } else {
            putBack()
        }
    }

    private func holding(_ record: PhotoRecord) {
        guard !selecting else { return }
        // The one before it may have left word of a save.
        clearIfDone()
        held = record.id
        liftingFromHold = true
        holdLetGo = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        // Once the tray is up, see that the print is not behind it.
        trip = Trip(print: record.id, whole: true, delay: .milliseconds(400))
    }

    private func cell(_ record: PhotoRecord, longest: CGFloat) -> some View {
        PrintThumbnail(record: record, model: model, longest: longest) { thumbnail in
            Button { tapped(record) } label: {
                PrintCard(record: record, image: thumbnail, showsStar: true)
                    .overlay(alignment: .topTrailing) {
                        if selecting { PickedTick(on: picked.contains(record.id)).padding(10) }
                    }
            }
            .accessibilityIdentifier("photo")
            .modifier(SpokenPrint(record: record, canAct: !selecting,
                                  canDelete: model.saving[record.id] == nil,
                                  star: { toggleStar(record) }, select: { startSelecting(record) },
                                  delete: { askToDelete(record) }))
            .accessibilityAddTraits(selecting && picked.contains(record.id) ? .isSelected : [])
            .accessibilityFocused($spoken, equals: record.id)
            // Lifted off the wood while it is held.
            .background { if held == record.id, !selecting { Color.black.opacity(0.5).blur(radius: 14).offset(y: 12) } }
            .scaleEffect(held == record.id && !selecting ? 1.08 : 1)
            .buttonStyle(PrintPress(held: { holding(record) }, letGo: {
                holdLetGo = .now
                // If letting go did not count as a tap, the next real tap must not be swallowed.
                Task { try? await Task.sleep(for: .milliseconds(250)); liftingFromHold = false }
            }))
            // Tipped into a drawer: each a little crooked and off its mark, corners lapping over their neighbours.
            .rotationEffect(.degrees(Tilted.angle(for: record.id)))
            .offset(x: Tilted.nudge(for: record.id).width * 0.4, y: Tilted.nudge(for: record.id).height * 0.5)
            // A lone new picture is presented on its own first, and only then takes its place here.
            .opacity(solo?.id == record.id ? 0 : 1)
            .modifier(Arrival(isFresh: model.fresh.contains(record.id) && solo?.id != record.id && !presentedSolo.contains(record.id),
                              order: freshOrder(record.id),
                              entrance: PrintEntrance(record)) {
                model.settled(record.id)
            })
        }
    }

    /// Both choices together can leave nothing out, as when the last star from a camera is taken off.
    private var nothingLeft: some View {
        VStack(spacing: 8) {
            Text(DrawerWords.nothing(camera: chosenCamera, starredOnly: starredOnly))
                .font(.custom("AvenirNext-DemiBold", size: 17)).foregroundStyle(Self.ink)
                .multilineTextAlignment(.center)
            Button("SHOW EVERYTHING") { choose(nil, starred: false) }.buttonStyle(LabelTape(tape: .green, size: 13, lean: -0.6))
        }
        .padding(24)
    }

    private var chosenCamera: String? { filter.map { id in model.cameraFilters.first { $0.id == id }?.name ?? "camera" } }

    private func choose(_ camera: String?, starred: Bool) {
        putBack()
        withAnimation(reduceMotion ? nil : .snappy) { filter = camera; starredOnly = starred }
        UISelectionFeedbackGenerator().selectionChanged()
        trip = Trip(print: nil, animated: false)
    }

    private func rail(upright: Bool) -> some View {
        DrawerRail(filters: model.cameraFilters,
                   sifting: DrawerSifting(records: model.records, camera: filter, starredOnly: starredOnly),
                   hasStars: layout.starCount > 0, filter: filter, starredOnly: starredOnly, upright: upright,
                   cameras: cameras, idle: isIdle, tucked: camerasTucked && upright,
                   taken: { id in model.records.first { $0.cameraID == id && $0.handmade != nil } },
                   choose: { choose($0, starred: $1) },
                   tuck: { withAnimation(reduceMotion ? nil : .snappy) { camerasTucked.toggle() } })
    }

    /// A finger is moving the drawer or the prints in it, or the drawer is still running on.
    private var moving: Bool { scrolling || pinchingNow || sweep != nil }

    /// Nothing open over the drawer, nothing moving in it and nothing arriving where it can be seen. New
    /// prints further down wait there until they are scrolled to, and hold nothing up.
    private var isIdle: Bool {
        let arriving = !model.fresh.isEmpty && !model.fresh.isDisjoint(with: ground.idsInView)
        return model.loadState == .ready && !moving && !arriving && solo == nil && selected == nil && held == nil && !selecting &&
            !showingBag && !showingTidy && !showingPicker && !showingProtection && !showingDeleted && !showingCredits &&
            turnedUp == nil && exports.imports.printing == nil && trial.workshop.session == nil
    }

    /// The name, how many prints are out, and the labels for tidying and picking.
    /// `solid` when the cameras lie right under it, with no gap for prints to show through.
    private func titleBar(besides: Bool, solid: Bool) -> some View {
        DrawerHeading(words: summary, picking: selecting, hasTidy: hasTidy, undoing: model.putBackOffer != nil) { titleButtons }
        .foregroundStyle(Self.ink)
        // The labels' touch areas reach past the tape and make up the rest of the margin.
        .padding(.horizontal, besides ? 22 : 18).padding(.top, 5).padding(.bottom, besides ? 8 : 6)
        .background {
            // Fade only below the labels, even when the count moves to a second row.
            let wood = DrawerRail.wood
            VStack(spacing: 0) {
                wood
                LinearGradient(colors: [wood, wood.opacity(solid ? 1 : 0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 14)
            }
            .ignoresSafeArea(edges: [.top, .horizontal])
        }
    }

    private var titleButtons: some View {
        HStack(spacing: 10) {
            if model.putBackOffer != nil { PutBackTape(model: model, size: 12) }
            else if selecting { pickAllButton } else { tidyButton }
            selectButton
        }
    }

    private var pickAllButton: some View {
        let shown = layout.order, all = DrawerPicks.has(shown, in: picked)
        return Button(all ? "PICK NONE" : "PICK ALL") { pick(shown) }
            .buttonStyle(LabelTape(tape: .blue, size: 12, lean: -0.6))
            .accessibilityLabel(all ? "Pick none" : "Pick everything shown")
            .disabled(shown.isEmpty)
    }

    private var summary: String {
        let current = layout
        guard filter != nil || starredOnly else {
            return DrawerWords.count(photos: model.records.count - current.videoCount, videos: current.videoCount)
        }
        return DrawerWords.sifted(camera: chosenCamera, starredOnly: starredOnly, shown: current.visible.count, of: model.records.count)
    }
}

/// The top of the drawer: its name, how many prints are out, and the labels for tidying and picking. It is as
/// tall while picking as before, so pressing SELECT never moves the prints: room is allowed for the labels of
/// both, and where they and the name cannot share a line, the name gives way while picking.
struct DrawerHeading<Labels: View>: View {
    let words: String
    let picking: Bool
    let hasTidy: Bool
    /// UNDO DELETE is up beside SELECT. The name gives way to it too, where there is not room for both.
    var undoing = false
    @ViewBuilder let labels: Labels

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(named: true, namedWhilePicking: true)
            line(named: true, namedWhilePicking: false)
            // The count goes underneath.
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    // Measured with the name even while it is away, so the same arrangement is chosen.
                    HStack(spacing: 10) { name; Spacer(minLength: 6); rooms }.hidden()
                    HStack(spacing: 10) { if !undoing { name }; Spacer(minLength: 0); labels }
                }
                count
            }
            // With large text the name gives way: it is only the name of the app.
            line(named: false, namedWhilePicking: false)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) { Spacer(minLength: 0); labels }
                Text(words).font(.custom("AvenirNext-Medium", size: 14)).accessibilityAddTraits(.isHeader)
            }
        }
    }

    private func line(named: Bool, namedWhilePicking: Bool) -> some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 14) { if named { name }; count; Spacer(minLength: 8); room(picking: false) }.hidden()
            HStack(spacing: 14) { if namedWhilePicking { name }; count; Spacer(minLength: 8); room(picking: true) }.hidden()
            HStack(spacing: 14) { if namedWhilePicking { name }; count; Spacer(minLength: 8); undoRoom }.hidden()
            HStack(spacing: 14) {
                if (picking || undoing ? namedWhilePicking : named) { name }
                count
                Spacer(minLength: 8)
                labels
            }
        }
    }

    private var rooms: some View {
        ZStack(alignment: .trailing) { room(picking: false); room(picking: true) }
    }

    /// As wide as the labels are, at their widest, before picking or during it.
    private func room(picking: Bool) -> some View {
        HStack(spacing: 10) {
            if picking {
                blank("PICK NONE")
                blank("DONE")
            } else {
                if hasTidy { blank("TIDY") }
                blank("SELECT")
            }
        }
    }

    private var undoRoom: some View {
        HStack(spacing: 10) { blank("UNDO DELETE"); blank("SELECT") }
    }

    private func blank(_ label: String) -> some View {
        Text(label).modifier(Taped(size: 12)).frame(minWidth: 44, minHeight: 44)
    }

    // Handwriting is kept for what is written on prints. Everything else is label tape or plain type.
    private var name: some View {
        Text("HANDMEDOWN").modifier(Taped(tape: .red, size: 17, lean: -1.2))
            .accessibilityLabel("HandMeDown")
    }

    private var count: some View {
        Text(words).font(.custom("AvenirNext-Medium", size: 14)).fixedSize()
            .accessibilityAddTraits(.isHeader)
    }
}

/// A grease-pencil tick in the corner of each print picked.
private struct PickedTick: View {
    let on: Bool

    var body: some View {
        ZStack {
            Circle().fill(on ? Color(red: 0.91, green: 0.78, blue: 0.29) : Color.black.opacity(0.35))
            Circle().strokeBorder(.white, lineWidth: 2)
            if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(.black) }
        }
        .frame(width: 26, height: 26)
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
                           let stamp = DateStamp.alone(for: record.stampDate(), digitHeight: 40) {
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

    /// The paper round a picture lying in the drawer: both sides together, and top and bottom together. The
    /// drawer is laid out from this, so it follows what `body` draws.
    static func paperRoom(_ record: PhotoRecord) -> (sides: CGFloat, margins: CGFloat) {
        let paper = Paper.stock(for: record)
        let side = record.isVideo ? 14 : paper.side, top = record.isVideo ? 7 : paper.top
        let instant = record.lookID == "instant" || record.lookID == PackCamera.peel.rawValue
        return (side * 2, top + (instant || (record.showsCaption && record.caption != nil) ? 30 : top))
    }

    /// The picture's own shape once it has been drawn (it may have been cropped or turned). Before that, the
    /// shape the drawer has kept a place for, so an upright one does not start out as a small wide blank.
    private var shape: CGFloat {
        if let image { return CGFloat(image.width) / CGFloat(image.height) }
        return PrintShapes.shared.aspect(of: record)
    }

    /// What is written under the picture: your own words if you wrote any, otherwise where and when it came from.
    private var caption: String {
        if !large, record.caption == nil {
            return record.taken(date: .abbreviated, time: .omitted)
        }
        return Self.caption(for: record)
    }

    static func caption(for record: PhotoRecord, compact: Bool = false) -> String {
        if let words = record.caption { return words }
        let name = record.handmade?.name ?? CameraCatalog.camera(id: record.cameraID).name
        if compact { return "\(name)\n\(record.taken(date: .abbreviated, time: .omitted))" }
        return "\(name) · \(record.taken(date: .abbreviated, time: .shortened))"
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
        DataRepresentation(exportedContentType: .png) { item in try await item.png() }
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
    /// An empty file would be sent as if it were the picture, so a print that will not draw says so.
    @MainActor func png() throws -> Data {
        guard let data = sheet()?.pngData() else { throw CocoaError(.fileWriteUnknown) }
        return data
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

/// How the labels under a lone new print are laid out.
enum SoloLabels {
    static let largest = DynamicTypeSize.accessibility2

    /// Whether the three need two rows. In one row they take about 145 points that do not grow with the text,
    /// and 145 that do, up to the largest size they are shown at.
    static func stack(width: CGFloat, scale: CGFloat) -> Bool { 145 + 145 * min(scale, 1.95) > width - 16 }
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
    @GestureState private var dragHeld = false
    @State private var leaving = false
    @State private var moviePaused = false
    @ScaledMetric(relativeTo: .body) private var labelScale: CGFloat = 1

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
            let aspect = image.map { CGFloat($0.width) / CGFloat($0.height) } ?? PrintShapes.shared.aspect(of: record)
            let sides = 2 * (record.isVideo ? 14 : paper.side)
            let stacked = SoloLabels.stack(width: geometry.size.width, scale: labelScale)
            let room = max(1, geometry.size.height - top - 34 - 44 - (record.isVideo ? 7 : paper.top) - 86 - (stacked ? 44 : 0))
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
                        .updating($dragHeld) { _, held, _ in held = true }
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
                Group {
                    if stacked {
                        VStack(spacing: 0) {
                            drawerLabel
                            HStack(spacing: 16) { middleLabel; deleteLabel }
                        }
                    } else {
                        HStack(spacing: 16) { drawerLabel; middleLabel; deleteLabel }
                    }
                }
                .dynamicTypeSize(...SoloLabels.largest)
                // Never wider than the screen, which would push the print off centre.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 22 + inset)
                .opacity(out >= 1 && !leaving && drag == .zero ? 1 : 0)
                .accessibilityHidden(out < 1 || leaving)
                .animation(.easeOut(duration: 0.3), value: out >= 1)
            }
        }
        .onChange(of: dragHeld) { _, held in
            // The system can take the touch away without ending the drag, which left the labels hidden.
            guard !held, !leaving, drag != .zero else { return }
            withAnimation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.4)) { drag = .zero }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { leave(toward: CGSize(width: 0, height: 1)) }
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

    private var drawerLabel: some View {
        Button("↓ DRAWER") { leave(toward: CGSize(width: 0, height: 1)) }
            .buttonStyle(LabelTape(size: 15, lean: -0.6, minimumHitHeight: 44))
            .accessibilityLabel("Put it in the drawer")
    }

    private var middleLabel: some View {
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
    }

    private var deleteLabel: some View {
        Button("DELETE") { delete() }
            .buttonStyle(LabelTape(tape: .red, size: 15, lean: -0.8, minimumHitHeight: 44))
            .accessibilityLabel(record.isVideo ? "Delete this video" : "Delete this picture")
    }

    private func leave(toward direction: CGSize) {
        guard !leaving else { return }
        Feedback.print()
        if reduceMotion { leaving = true; putAway(); return }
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

/// A handwritten note about the app. Who recorded each sound is on record in docs/CREDITS.md: all are
/// public domain and none asks for a credit.
struct AboutNote: View {
    static let privacy = URL(string: "https://handmedown.camera/privacy/")!
    static let help = URL(string: "https://handmedown.camera/support/")!

    /// Version and build together: every beta has the same version, and the help page asks for the build.
    static func version(_ info: [String: Any]) -> String {
        let version = info["CFBundleShortVersionString"] as? String ?? "1.0"
        guard let build = info["CFBundleVersion"] as? String else { return "Version \(version)" }
        return "Version \(version), build \(build)"
    }

    private static let ink = Color(red: 0.2, green: 0.15, blue: 0.1)
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("HandMeDown").font(.custom("Noteworthy-Bold", size: 28))
                Text(Device.say(duo: "Old cameras found in a drawer. Close the phone to shoot, open it to see what came out.",
                                phone: "Old cameras found in a drawer. Shoot with one, then open the drawer to see what came out.",
                                pad: "Old cameras found in a drawer. Shoot with one, then open the drawer to see what came out."))
                Text("Swipe for another camera. Hold the shutter to film. Hold a print for more.")
                Text("Your originals are always kept.").opacity(0.8)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { links }
                    VStack(alignment: .leading, spacing: 0) { links }
                }
                .padding(.top, 6)
                Text(Self.version(Bundle.main.infoDictionary ?? [:]))
                    .font(.custom("AvenirNext-Medium", size: 12)).opacity(0.7)
                    .textSelection(.enabled)
            }
            .font(.custom("Noteworthy-Light", size: 17))
            .foregroundStyle(Self.ink)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(red: 0.99, green: 0.95, blue: 0.70).ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var links: some View {
        Button("GET HELP") { openURL(Self.help) }
            .buttonStyle(LabelTape(tape: .green, size: 13, lean: -0.6))
            .accessibilityAddTraits(.isLink)
        Button("PRIVACY") { openURL(Self.privacy) }
            .buttonStyle(LabelTape(tape: .blue, size: 13, lean: 0.6))
            .accessibilityAddTraits(.isLink)
    }
}

/// Offered for a few seconds after a delete, wherever it was made: the drawer, a print in hand or Tidy.
struct PutBackTape: View {
    let model: ScrapbookModel
    var size: CGFloat = 13

    var body: some View {
        Group {
            if let offer = model.putBackOffer {
                Button(offer.label) { Task { await model.putBackDeleted() } }
                    .buttonStyle(LabelTape(tape: .green, size: size, lean: -0.6))
                    .disabled(offer.working)
                    .accessibilityLabel(offer.working ? "Putting back" : offer.changes.count == 1 ? "Undo delete" : "Undo delete, \(offer.changes.count) prints")
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.putBackOffer)
    }
}

/// A print read aloud, with what holding it offers. Holding is timed, which VoiceOver may never manage.
private struct SpokenPrint: ViewModifier {
    let record: PhotoRecord
    let canAct: Bool
    let canDelete: Bool
    let star: () -> Void
    let select: () -> Void
    let delete: () -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(PrintWords.label(record))
            .accessibilityValue(PrintWords.value(record))
            .accessibilityActions {
                if canAct {
                    Button(record.starred == true ? "Unstar" : "Star", action: star)
                    Button("Select", action: select)
                    if canDelete { Button("Delete", action: delete) }
                }
            }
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
            // On one tape where it fits, on two where its ends would run off the screen.
            ViewThatFits(in: .horizontal) {
                tape("\(first) \(second)", lean: 1).accessibilityLabel(spoken)
                VStack(spacing: 4) {
                    tape(first, lean: 1).accessibilityLabel(spoken)
                    tape(second, lean: -0.6).accessibilityHidden(true)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        }
    }

    private let second = "AND TAKE A PICTURE"
    private var first: String { Device.say(duo: "CLOSE THE PHONE", phone: "PRESS CAMERA", pad: "PRESS CAMERA") }
    private var spoken: String {
        Device.say(duo: "Nothing here yet. Close the phone and take a picture.",
                   phone: "Nothing here yet. Press Camera and take a picture.",
                   pad: "Nothing here yet. Press Camera and take a picture.")
    }

    private func tape(_ words: String, lean: Double) -> some View {
        Text(words).modifier(Taped(tape: .red, size: 13, lean: lean))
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
