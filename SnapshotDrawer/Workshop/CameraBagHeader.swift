import SwiftUI

struct CameraBagHeader: View {
    @Environment(HingeRouting.self) private var trial
    /// Room for an open Duo's camera hole, before the title or after the way out.
    var leading: CGFloat = 0
    var trailing: CGFloat = 0
    var close:()->Void
    @State private var saved: [HandmadeCamera]=[]
    @State private var drafts: [HandmadeDraft] = []
    private var workshopRouter: WorkshopRouter { trial.workshop }
    @State private var error: String?
    /// Which reading of the bag is the latest. One that finishes late must not bring back what has gone.
    @State private var reading = 0
    private var title: some View {
        Text("CAMERA BAG").modifier(Taped(tape: .blue, size: 18, lean: -1)).accessibilityAddTraits(.isHeader)
    }
    private var workshop: some View {
        Button("+ WORKSHOP") { workshopRouter.open(camera: nil) }
            .buttonStyle(LabelTape(tape: .black, size: 13, lean: -0.7, minimumHitHeight: 44))
            .accessibilityIdentifier("open-workshop")
            .accessibilityHint("Design a camera, preview a sample, then try it live.")
    }
    private var community: some View {
        Button("COMMUNITY") { workshopRouter.open(camera: nil, gallery: true) }
            .buttonStyle(LabelTape(tape: .blue, size: 13, lean: 0.6, minimumHitHeight: 44))
            .accessibilityIdentifier("open-community")
            .accessibilityLabel("Community cameras")
            .accessibilityHint("Browse cameras, try them live or add them to your bag.")
    }
    private var done: some View {
        Button("DONE") { close() }
            .buttonStyle(LabelTape(tape: .green, size: 14, lean: 0.8, minimumHitHeight: 44))
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            // Leave room for the shelf drop target on shallow screens.
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(); workshop; community; done }
                    .padding(.leading, leading).padding(.trailing, trailing)
                VStack(alignment: .leading, spacing: 4) {
                    HStack { title; Spacer(); done }
                        .padding(.leading, leading).padding(.trailing, trailing)
                    HStack { workshop; community }
                }
                // Large text on a narrow screen: one to a line, with the way out first.
                VStack(alignment: .leading, spacing: 4) {
                    VStack(alignment: .leading, spacing: 4) { done; title }.padding(.leading, leading)
                    workshop
                    community
                }
            }
            // Tape cannot wrap. This is as large as it goes before it leaves a small phone's screen.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            if let error {
                HStack {
                    Text(error).font(.subheadline)
                    Button("RELOAD") { workshopRouter.bagChanged() }
                        .buttonStyle(LabelTape(tape: .blue, size: 12, minimumHitHeight: 44))
                }
            }
            if !drafts.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:20) {
                        ForEach(drafts) { draft in
                            HStack {
                                Button {workshopRouter.open(id:draft.id,camera:draft.camera,resume:true)} label:{
                                    VStack(alignment:.leading) {
                                        Label("Resume "+draft.camera.name,systemImage:"pencil").lineLimit(1)
                                        Text(draft.date,format:.dateTime.month().day().hour().minute()).font(.caption)
                                    }.frame(maxWidth:220,minHeight:44,alignment:.leading)
                                }.accessibilityIdentifier("resume-design")
                                RemoveDesignButton(name: draft.camera.name, draft: true) {
                                    Task {
                                        do {
                                            try await WorkshopShelf.shared.discardDraft(draft)
                                            drafts.removeAll { $0.id == draft.id }
                                            await load(first:false)
                                        } catch { self.error = "Couldn’t discard this draft." }
                                    }
                                }
                            }
                        }
                    }
                }.font(.subheadline)
            }

        }
        .disabled(workshopRouter.dismissing)
        .foregroundStyle(CameraBagView.ink)
        .task { await load(first:true) }
        .onChange(of: workshopRouter.change) { _, _ in Task { await load(first:false) } }
        .onChange(of: workshopRouter.dismissals) { _, _ in
            if workshopRouter.returnToDrawer { close() }
            else { Task { await load(first:false) } }
        }
    }
    private func load(first:Bool) async {
        reading += 1
        let turn = reading
        var problem: String?
        do {
            let found = try await WorkshopShelf.shared.cameras()
            if turn == reading { saved = found }
        } catch {
            problem = "Couldn’t refresh your cameras."
        }
        do {
            let found = try await WorkshopShelf.shared.savedDrafts(excluding: Set(saved.map(\.id)))
            if turn == reading { drafts = found }
        } catch {
            problem = problem == nil ? "Couldn’t refresh your drafts." : "Couldn’t refresh your cameras or drafts."
        }
        if turn == reading { error = problem }
        #if targetEnvironment(simulator) && DEBUG
        if first,let mode=UserDefaults.standard.string(forKey:"workshopTest"),!mode.isEmpty,mode != "shelf" {
            workshopRouter.open(camera:mode == "saved" ? saved.first : nil)
        }
        #endif
    }
}

extension HandmadeCamera {
    /// The saved design behind a handmade camera in the bag, for opening it again or taking it out.
    init?(_ camera: CameraSpec) {
        guard let revision = camera.workshopRevision else { return nil }
        self.init(id: revision.id, json: String(decoding: revision.data, as: UTF8.self),
                  name: camera.name, illustration: camera.workshopTile)
    }
}

/// Whether handmade cameras keep RAW originals. On to begin with. Shown while there are any, and for as long as
/// it is off: Try still follows it after the last one is removed.
struct HandmadeRAWSwitch: View {
    let hasHandmade: Bool
    @AppStorage(DeviceCamera.workshopRAWKey) private var preferRAW = true
    @State private var explaining = false

    var body: some View {
        if hasHandmade || !preferRAW {
            Button {
                if preferRAW { preferRAW = false } else { explaining = true }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label(preferRAW ? "RAW preferred" : "Prefer RAW", systemImage: preferRAW ? "checkmark.circle.fill" : "circle")
                        .font(.custom("AvenirNext-Bold", size: 14))
                    Text("For handmade cameras").font(.custom("AvenirNext-Medium", size: 13))
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(CameraBagView.ink)
            .accessibilityLabel(preferRAW ? "RAW preferred" : "Prefer RAW")
            .accessibilityValue(preferRAW ? "On" : "Off")
            .accessibilityHint("For handmade cameras")
            .accessibilityIdentifier("workshop-prefer-raw")
            .alert("Keep RAW originals?", isPresented: $explaining) {
                Button("Prefer RAW") { preferRAW = true }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Handmade cameras and Try will keep larger DNG files on this device when supported. Selfies, flash, zoom and dim scenes still use HEIC. Shared cameras never change this setting.")
            }
        }
    }
}

/// The one label under every camera: which is in hand, or a single tap to swap to it.
struct UseCameraLabel: View {
    let id: String
    let name: String
    let inHand: Bool
    let use: () -> Void

    var body: some View {
        Button(inHand ? "IN HAND" : "USE", action: use)
            .buttonStyle(LabelTape(tape: inHand ? .green : .blue, size: 11, lean: -0.7, minimumHitHeight: 44))
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityLabel((inHand ? "In hand, " : "Use ") + name)
            .accessibilityIdentifier("use-\(id)")
    }
}

// Each button owns its presentation anchor, even when the tray has scrolled.
struct RemoveDesignButton: View {
    let name: String
    let draft: Bool
    var onDark = false
    let remove: () -> Void
    @State private var confirming = false

    var body: some View {
        Button { confirming = true } label: {
            Group {
                if draft { Label("Discard", systemImage: "trash") }
                else { Image(systemName: "trash") }
            }.font(.subheadline).frame(minWidth: 44, minHeight: 44)
        }
        .foregroundStyle(onDark ? Color(red: 1, green: 0.62, blue: 0.55) : Color(red: 0.52, green: 0.12, blue: 0.06))
        .accessibilityLabel((draft ? "Discard draft of " : "Remove camera ") + name)
        .confirmationDialog(draft ? "Discard the draft of \(name)?" : "Remove \(name) from the bag?",
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(draft ? "Discard draft" : "Remove camera", role: .destructive, action: remove)
            Button(draft ? "Keep draft" : "Keep camera", role: .cancel) {}
        } message: {
            Text(draft ? "Your saved cameras and prints will stay." : "Your prints keep their original camera settings.")
        }
    }
}
