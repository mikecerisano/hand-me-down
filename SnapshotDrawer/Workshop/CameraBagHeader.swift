import SwiftUI

struct CameraBagHeader: View {
    @Environment(HingeRouting.self) private var trial
    let cameras: CameraModel?
    var close:()->Void
    @State private var saved: [HandmadeCamera]=[]
    @State private var drafts: [HandmadeDraft] = []
    private var workshopRouter: WorkshopRouter { trial.workshop }
    @AppStorage(DeviceCamera.workshopRAWKey) private var preferRAW = false
    @State private var explainRAW = false
    @State private var error: String?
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
                VStack(alignment: .leading, spacing: 4) {
                    HStack { title; Spacer(); done }
                    HStack { workshop; community }
                }
            }
            // Try still follows this preference after the last camera is removed.
            if !saved.isEmpty || preferRAW {
                HStack {
                    Text("Handmade").font(.custom("AvenirNext-Bold",size:20))
                    Spacer()
                    Button {
                        if preferRAW { preferRAW = false } else { explainRAW = true }
                    } label: {
                        Label(preferRAW ? "RAW preferred" : "Prefer RAW", systemImage: preferRAW ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline.bold()).frame(minHeight:44)
                    }.buttonStyle(.plain)
                    .accessibilityValue(preferRAW ? "On" : "Off")
                    .accessibilityIdentifier("workshop-prefer-raw")
                    .alert("Keep RAW originals?", isPresented: $explainRAW) {
                        Button("Prefer RAW") { preferRAW = true }
                        Button("Cancel",role:.cancel) {}
                    } message: {
                        Text("Handmade cameras and Try will keep larger DNG files on this device when supported. Selfies, flash, zoom and dim scenes still use HEIC. Shared cameras never change this setting.")
                    }
                }
            }
            if let error {
                HStack {
                    Text(error).font(.subheadline)
                    Button("RELOAD") { Task { await load(first: false) } }
                        .buttonStyle(LabelTape(tape: .blue, size: 12, minimumHitHeight: 44))
                }
            }
            if !saved.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:20){
                        ForEach(saved){ camera in
                            VStack(spacing: 0) {
                                Button{
                                    workshopRouter.open(camera:camera)
                                }label:{
                                    VStack(spacing:5){
                                        if let data=camera.illustration,let ui=UIImage(data:data) {
                                            Image(uiImage:ui).resizable().scaledToFit().frame(width:145,height:96).shadow(color:.black.opacity(0.45),radius:4,y:4)
                                        }else{Image(systemName:"camera.fill").font(.largeTitle).frame(width:145,height:96)}
                                        HStack(spacing: 6) {
                                            Text(camera.name).font(.custom("AvenirNext-Bold", size: 14)).lineLimit(1)
                                            Text("TRY").modifier(Taped(tape: .black, size: 10, lean: -1))
                                        }.frame(width: 145)
                                    }
                                }.buttonStyle(.plain).accessibilityIdentifier("shoot-"+camera.id)
                                    .accessibilityLabel("Try " + camera.name + " in Workshop")
                                    .accessibilityHint("Preview or edit this design. Choose Use to shoot with it outside Workshop.")
                                HStack(spacing: 8) {
                                    if let cameras {
                                        BagCameraActions(id: "workshop." + camera.id, name: camera.name, model: cameras, close: close)
                                    }
                                    RemoveDesignButton(name: camera.name, draft: false) {
                                        Task {
                                            do {
                                                try await WorkshopShelf.shared.removeCamera(camera)
                                                workshopRouter.bagChanged()
                                                await load(first: false)
                                            } catch { self.error = "Couldn’t remove this camera." }
                                        }
                                    }
                                }
                            }
                        }
                    }.padding(.horizontal,6).padding(.vertical,6)
                }.frame(height:176)
            }
            if !drafts.isEmpty {
                Text("Unfinished drafts").font(.headline)
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:20) {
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
                                        } catch { self.error = "Couldn’t discard this draft." }
                                    }
                                }
                            }
                        }
                    }
                }.font(.subheadline).frame(height:60)
            }

        }
        .disabled(workshopRouter.dismissing)
        .foregroundStyle(Color(red:0.25,green:0.16,blue:0.09))
        .task { await load(first:true) }
        .onChange(of: workshopRouter.dismissals) { _, _ in
            if workshopRouter.returnToDrawer { close() }
            else { Task { await load(first:false) } }
        }
    }
    private func load(first:Bool) async {
        do {
            saved = try await WorkshopShelf.shared.cameras()
            error = nil
        } catch {
            self.error = "Couldn’t refresh your cameras."
        }
        do {
            drafts = try await WorkshopShelf.shared.savedDrafts(excluding: Set(saved.map(\.id)))
        } catch {
            self.error = self.error == nil ? "Couldn’t refresh your drafts." : "Couldn’t refresh your cameras or drafts."
        }
        #if targetEnvironment(simulator) && DEBUG
        if first,let mode=UserDefaults.standard.string(forKey:"workshopTest"),!mode.isEmpty,mode != "shelf" {
            workshopRouter.open(camera:mode == "saved" ? saved.first : nil)
        }
        #endif
    }
}

/// Keep picking up and shelving a camera the same for every body in the bag.
struct BagCameraActions: View {
    @Environment(\.backToCamera) private var backToCamera
    let id: String
    let name: String
    let model: CameraModel
    let close: () -> Void

    var body: some View {
        let inHand = model.camera.id == id
        let carried = model.finds.isCarried(id)
        Group {
            Button(inHand ? "IN HAND" : "USE") {
                model.select(id)
                if model.camera.id == id {
                    close()
                    backToCamera?()
                }
            }
            .buttonStyle(LabelTape(tape: inHand ? .green : .blue, size: 11, lean: -0.7, minimumHitHeight: 44))
            .accessibilityLabel((inHand ? "In hand, " : "Use ") + name)
            .accessibilityIdentifier("use-\(id)")
            .disabled(model.finds.resolve(id) == nil)
            Button(carried ? "SHELVE" : "CARRY") {
                if carried {
                    if model.finds.shelve(id), inHand { model.step(1) }
                } else { model.finds.carry(id) }
            }
            .buttonStyle(LabelTape(tape: carried ? .black : .green, size: 11, lean: 0.6, minimumHitHeight: 44))
            .accessibilityLabel((carried ? "Shelve " : "Carry ") + name)
            .accessibilityIdentifier("move-\(id)")
            .disabled(carried && model.finds.carried.count == 1)
        }
        .frame(minWidth: 44, minHeight: 44)
    }
}

// Each button owns its presentation anchor, even when the tray has scrolled.
private struct RemoveDesignButton: View {
    let name: String
    let draft: Bool
    let remove: () -> Void
    @State private var confirming = false

    var body: some View {
        Button { confirming = true } label: {
            Group {
                if draft { Label("Discard", systemImage: "trash") }
                else { Image(systemName: "trash") }
            }.font(.subheadline).frame(minWidth: 44, minHeight: 44)
        }
        .foregroundStyle(Color(red: 0.52, green: 0.12, blue: 0.06))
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
