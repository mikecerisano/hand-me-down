import SwiftUI

struct CameraBagHeader: View {
    @Environment(HingeRouting.self) private var trial
    let model: ScrapbookModel
    var close:()->Void
    @State private var saved: [HandmadeCamera]=[]
    @State private var drafts: [HandmadeDraft] = []
    private struct Session: Identifiable {
        var id = UUID()
        let camera: HandmadeCamera?
        var resume = false
    }
    @State private var session: Session?
    @State private var error=false
    private var title: some View {
        Text("CAMERA BAG").modifier(Taped(tape: .blue, size: 18, lean: -1)).accessibilityAddTraits(.isHeader)
    }
    private var workshop: some View {
        Button("+ WORKSHOP") { session = Session(camera: nil) }
            .buttonStyle(LabelTape(tape: .black, size: 13, lean: -0.7, minimumHitHeight: 44))
            .accessibilityIdentifier("open-workshop")
            .accessibilityHint("Design a camera, preview a sample, then try it live.")
    }
    private var done: some View {
        Button("DONE") { close() }
            .buttonStyle(LabelTape(tape: .green, size: 14, lean: 0.8, minimumHitHeight: 44))
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            // Leave room for the shelf drop target on shallow screens.
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(); workshop; done }
                VStack(alignment: .leading, spacing: 4) {
                    HStack { title; Spacer(); done }
                    workshop
                }
            }
            if !saved.isEmpty {
                Text("Handmade").font(.custom("AvenirNext-Bold",size:20))
            }
            if error {Text("Couldn’t read your cameras. Reopen the bag to try again.")}
            else if !saved.isEmpty {
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:20){
                        ForEach(saved){ camera in
                            VStack(spacing: 0) {
                                Button{
                                    session=Session(camera:camera)
                                }label:{
                                    VStack(spacing:5){
                                        if let data=camera.illustration,let ui=UIImage(data:data) {
                                            Image(uiImage:ui).resizable().scaledToFit().frame(width:145,height:96).shadow(color:.black.opacity(0.45),radius:4,y:4)
                                        }else{Image(systemName:"camera.fill").font(.largeTitle).frame(width:145,height:96)}
                                        Text(camera.name).font(.custom("AvenirNext-Bold",size:14)).lineLimit(1).frame(width:145)
                                    }
                                }.buttonStyle(.plain).accessibilityIdentifier("shoot-"+camera.id)
                                RemoveDesignButton(name: camera.name, draft: false) {
                                    Task {
                                        do {
                                            try await WorkshopShelf.shared.removeCamera(camera)
                                            await load(first: false)
                                        } catch { self.error = true }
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
                                Button {session=Session(id:draft.id,camera:draft.camera,resume:true)} label:{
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
                                        } catch { self.error = true }
                                    }
                                }
                            }
                        }
                    }
                }.font(.subheadline).frame(height:60)
            }

        }
        .foregroundStyle(Color(red:0.25,green:0.16,blue:0.09))
        .task { await load(first:true) }
        .fullScreenCover(item:$session,onDismiss:{Task{await load(first:false)}}) { current in
            let panel = WorkshopPanel(library:model.library,trial:trial,camera:current.camera,slot:current.id,resume:current.resume){drawer in
                session=nil
                if drawer{close()}
            }
            #if targetEnvironment(simulator) && DEBUG
            if UserDefaults.standard.bool(forKey:"innerPreview") {
                GeometryReader { geo in
                    let scale = min(1, min(geo.size.width/951,geo.size.height/669))
                    panel.frame(width:951,height:669).scaleEffect(scale)
                        .frame(width:geo.size.width,height:geo.size.height)
                }.background(Color.black).ignoresSafeArea().statusBarHidden()
            } else {
                panel.ignoresSafeArea().statusBarHidden()
            }
            #else
            panel.ignoresSafeArea().statusBarHidden()
            #endif
        }
    }
    private func load(first:Bool) async {
        do {
            saved = try await WorkshopShelf.shared.cameras()
            drafts = try await WorkshopShelf.shared.savedDrafts(excluding: Set(saved.map(\.id)))
            error=false
        } catch {self.error=true}
        #if targetEnvironment(simulator) && DEBUG
        if first,let mode=UserDefaults.standard.string(forKey:"workshopTest"),!mode.isEmpty,mode != "shelf" {
            session=Session(camera:mode == "saved" ? saved.first : nil)
        }
        #endif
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
            Label(draft ? "Discard" : "Remove", systemImage: "trash")
                .font(.subheadline).frame(minWidth: 44, minHeight: 44)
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
