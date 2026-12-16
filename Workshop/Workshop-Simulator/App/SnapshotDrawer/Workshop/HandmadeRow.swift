import SwiftUI

struct HandmadeRow: View {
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
    @State private var selectedDraft: HandmadeDraft?
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("Handmade").font(.custom("AvenirNext-Bold",size:20))
                Spacer()
                Button("+ WORKSHOP") { session=Session(camera:nil) }
                    .buttonStyle(LabelTape(tape:.green,size:13,lean:-0.7,minimumHitHeight:44))
                    .accessibilityIdentifier("open-workshop")
            }
            if !drafts.isEmpty {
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
                                Button(role:.destructive) {selectedDraft=draft} label:{
                                    Image(systemName:"trash").frame(width:44,height:44)
                                }.accessibilityLabel("Discard draft of "+draft.camera.name)
                            }
                        }
                    }
                }.font(.subheadline).frame(height:60)
                .confirmationDialog("Discard this draft?",isPresented:Binding(get:{selectedDraft != nil},
                    set:{if !$0 {selectedDraft=nil}}),titleVisibility:.visible,presenting:selectedDraft) { draft in
                    Button("Discard "+draft.camera.name,role:.destructive) {
                        Task {
                            do {try await WorkshopShelf.shared.discardDraft(draft);drafts.removeAll{$0.id==draft.id}}
                            catch {self.error=true}
                        }
                    }
                    Button("Keep draft",role:.cancel) {}
                }
            }
            if error {Text("Couldn’t read your cameras. Reopen the bag to try again.")}
            else if saved.isEmpty {Text("Build a camera and try it on a sample scene.").font(.custom("AvenirNext-Medium",size:14))}
            else {
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(spacing:20){
                        ForEach(saved){ camera in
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
                        }
                    }.padding(.horizontal,6).padding(.vertical,6)
                }.frame(height:140)
            }
        }
        .foregroundStyle(Color(red:0.25,green:0.16,blue:0.09))
        .task { await load(first:true) }
        .fullScreenCover(item:$session,onDismiss:{Task{await load(first:false)}}) { current in
            let panel = WorkshopPanel(library:model.library,camera:current.camera,slot:current.id,resume:current.resume){drawer in
                session=nil
                if drawer{close()}
            }
            #if targetEnvironment(simulator)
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
            drafts=try await WorkshopShelf.shared.savedDrafts()
            saved=try await WorkshopShelf.shared.cameras()
            error=false
        } catch {self.error=true}
        if first,let mode=UserDefaults.standard.string(forKey:"workshopTest"),!mode.isEmpty,mode != "shelf" {
            session=Session(camera:mode == "saved" ? saved.first : nil)
        }
    }
}
