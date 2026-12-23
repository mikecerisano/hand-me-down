import CryptoKit
import Foundation
import SwiftUI

/// Community cameras someone reported and no longer wants to see. Kept on this device, never sent.
struct HiddenCameras {
    static let key = "Workshop.hiddenCameras.v1"
    static let actions: Set<String> = ["hidden", "hide", "unhide"]
    let defaults: UserDefaults

    var ids: [String] { defaults.stringArray(forKey: Self.key) ?? [] }

    /// The list after the change, for the gallery to leave out.
    func perform(_ action: String, id: String?) throws -> [String] {
        switch action {
        case "hidden": break
        case "hide":
            guard let id, id.wholeMatch(of: /c-[0-9a-f]{20}/) != nil else { throw ProofError.invalidRecipe }
            if !ids.contains(id) { defaults.set(ids + [id], forKey: Self.key) }
        case "unhide": defaults.removeObject(forKey: Self.key)
        default: throw ProofError.unknownAction
        }
        return ids
    }
}

/// The web view cannot navigate or send requests. Only these typed actions leave the app.
actor WorkshopCommunity {
    enum LinkError: Error { case unavailable, damaged }
    static let shared = WorkshopCommunity()
    private static let endpoint = URL(string: "https://handmedown.camera/api/community/")!
    private static let feed = endpoint.appending(queryItems: [URLQueryItem(name: "format", value: "7")])
    private let session = URLSession(configuration: .ephemeral)
    private let receipts = "Workshop.privateReceipts.v1"

    static func cameraID(_ url: URL) -> String? {
        guard url.scheme == "handmedown", url.host == "camera", url.port == nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path == "/" + url.lastPathComponent,
              url.lastPathComponent.wholeMatch(of: /[a-z][a-z0-9-]{1,55}/) != nil else { return nil }
        return url.lastPathComponent
    }

    static func submission(_ json: String, token: String) throws -> Data {
        let revision = try RecipeRevision(Data(json.utf8))
        guard token.wholeMatch(of: /[a-f0-9]{64}/) != nil,
              let row = try JSONSerialization.jsonObject(with: revision.data) as? [String: Any],
              let parts = row["parts"] as? [[String: Any]],
              parts.filter({ ["Flash", "Flashbulb"].contains($0["kind"] as? String ?? "") }).count <= 1
        else { throw ProofError.invalidRecipe }
        return try JSONSerialization.data(withJSONObject: [
            "action":"submit", "consent":true, "recipe":row, "token":token
        ] as [String: Any])
    }

    func perform(_ input: [String:String]) async throws -> String {
        let action = input["action"]
        if let action, ["remember","receipts","confirmReceipt","forget"].contains(action) {
            var list = UserDefaults.standard.array(forKey: receipts) as? [[String:String]] ?? []
            if action == "remember" {
                guard let recipe = input["recipe"], recipe.utf8.count <= 8192 else { throw ProofError.invalidRecipe }
                let bytes = Data(recipe.utf8)
                let name = try WorkshopRecipe(json: bytes).name
                let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                if let prior = list.first(where: { $0["hash"] == hash })?["token"] { return prior }
                guard list.count < 200 else { return "full" }
                let token = SymmetricKey(size: .bits256).withUnsafeBytes { buffer in
                    buffer.map { String(format: "%02x", $0) }.joined()
                }
                list.insert(["token":token,"hash":hash,"name":name,"recipe":recipe,"uncertain":"yes"],at:0)
                UserDefaults.standard.set(list,forKey:receipts)
                return token
            }
            if action != "receipts" {
                guard let token = input["token"], let index = list.firstIndex(where: { $0["token"] == token })
                else { return "ok" }
                if action == "confirmReceipt" {
                    list[index].removeValue(forKey:"uncertain")
                    if let recipe = input["recipe"], recipe.utf8.count <= 8192 {
                        _ = try WorkshopRecipe(json:Data(recipe.utf8))
                        list[index]["recipe"] = recipe
                    }
                } else if input["explicit"] == "yes" || list[index]["uncertain"] == "yes" {
                    list.remove(at:index)
                }
                UserDefaults.standard.set(list,forKey:receipts)
                return "ok"
            }
            return String(decoding:try JSONSerialization.data(withJSONObject:list),as:UTF8.self)
        }
        var request = URLRequest(url: action == "community" ? Self.feed : Self.endpoint, timeoutInterval: 18)
        if action != "community" {
            request.httpMethod = "POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            switch action {
            case "submit":
                request.httpBody = try Self.submission(input["recipe"] ?? "",token:input["token"] ?? "")
            case "status":
                request.httpBody = try JSONSerialization.data(withJSONObject:["action":"status","token":input["token"] ?? ""])
            case "report":
                request.httpBody = try JSONSerialization.data(withJSONObject:["action":"report","id":input["id"] ?? ""])
            default: throw ProofError.unknownAction
            }
        }
        let data = try await fetch(request, allowNotice: true)
        return String(decoding:data,as:UTF8.self)
    }

    private func fetch(_ request: URLRequest, allowNotice: Bool = false) async throws -> Data {
        let (data,response) = try await session.data(for:request)
        if !allowNotice, let status = (response as? HTTPURLResponse)?.statusCode,
           status == 404 || status == 410 { throw LinkError.unavailable }
        guard let http=response as? HTTPURLResponse, http.url?.host == Self.endpoint.host,
              http.mimeType == "application/json", data.count <= 3_200_000,
              http.statusCode == 200 || (allowNotice && (400...599).contains(http.statusCode))
        else { throw ProofError.invalidRecipe }
        return data
    }

    // A failed count must never delay a local save or keep the editor open.
    func countAddition(_ id: String) async {
        guard id.wholeMatch(of: /c-[0-9a-f]{20}/) != nil else { return }
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 6)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["action":"activity", "id":id, "kind":"adds"])
        _ = try? await fetch(request)
    }

    func camera(_ id: String) async throws -> HandmadeCamera {
        guard id.wholeMatch(of: /[a-z][a-z0-9-]{1,55}/) != nil else { throw ProofError.invalidRecipe }
        let data: Data
        if id.wholeMatch(of: /c-[0-9a-f]{20}/) != nil {
            let response = try await fetch(URLRequest(url:Self.feed,timeoutInterval:18))
            guard let value = try JSONSerialization.jsonObject(with:response) as? [String:Any],
                  let rows=value["items"] as? [[String:Any]] else { throw ProofError.invalidRecipe }
            guard let row=rows.first(where:{ $0["id"] as? String == id }) else { throw LinkError.unavailable }
            guard let recipe=row["recipe"] else { throw ProofError.invalidRecipe }
            data = try JSONSerialization.data(withJSONObject:recipe)
        } else {
            let url = URL(string:"https://handmedown.camera/recipes/")!.appending(path:id+".json")
            data = try await fetch(URLRequest(url:url,timeoutInterval:18))
        }
        let revision = try RecipeRevision(data)
        return HandmadeCamera(id:revision.id,json:String(decoding:revision.data,as:UTF8.self),
                              name:try WorkshopRecipe(json:data).name,illustration:nil,
                              communityID:id.hasPrefix("c-") ? id : nil)
    }
}

/// A single presenter per window. A Safari handoff never interrupts editing,
/// an active shutter, or a transition between the two Duo screens.
@MainActor @Observable final class WorkshopRouter {
    struct Session: Identifiable {
        let id: UUID
        let camera: HandmadeCamera?
        let resume: Bool
        let gallery: Bool
        var notice: String? = nil
    }
    struct Change: Equatable {
        let id = UUID()
        let added: String?
        /// The camera that `added` took the place of, so its spot in the bag can go to the new one.
        var replaced: String? = nil
    }
    private(set) var change = Change(added:nil)
    func bagChanged(added: RecipeRevision? = nil, replacing old: String? = nil) {
        change = Change(added:added.map { "workshop." + $0.id }, replaced:old.map { "workshop." + $0 })
        waiting.append(change)
    }

    /// Changes the camera in hand hasn't taken in. Another can come before the bag has been read for the first.
    private var waiting: [Change] = []

    /// Everything since the last time, in order: which cameras took another's place, and the last one to pick up.
    func takeChanges() -> (replaced: [(old: String, new: String)], added: String?) {
        defer { waiting = [] }
        return (waiting.compactMap { change in
            guard let old = change.replaced, let new = change.added else { return nil }
            return (old: old, new: new)
        }, waiting.last(where: { $0.added != nil })?.added)
    }

    var session: Session?
    private(set) var links: [String] = []
    private(set) var dismissing = false
    private(set) var dismissals = 0
    private(set) var returnToDrawer = false
    /// Leaving with a camera to shoot with, so the drawer closes too where it can.
    private(set) var returnToCamera = false

    var next: String? { session == nil && !dismissing ? links.first : nil }

    func enqueue(_ id: String) {
        if !links.contains(id) { links.append(id) }
    }

    func open(id: UUID = UUID(), camera: HandmadeCamera?, resume: Bool = false, gallery: Bool = false, notice: String? = nil) {
        guard session == nil, !dismissing else { return }
        returnToDrawer = false
        returnToCamera = false
        session = Session(id:id, camera:camera, resume:resume, gallery:gallery, notice:notice)
    }

    /// `slot` is where the camera was written down, if it was.
    func finishLink(_ id: String, camera: HandmadeCamera?, slot: UUID = UUID()) {
        guard next == id else { return }
        links.removeFirst()
        if let camera {
            open(id:slot, camera:camera, resume:true,
                 notice:CameraLink.isSent(id) ? "A camera for you. Tap Try to hold it, or Add to bag to keep it." : nil)
        }
    }

    func close(_ exit: WorkshopExit) {
        // The bag closes on the way to the camera as well.
        guard session != nil else { return }
        close(drawer: exit != .bag)
        returnToCamera = exit == .camera
    }

    func close(drawer: Bool) {
        guard session != nil else { return }
        returnToDrawer = drawer
        returnToCamera = false
        dismissing = true
        session = nil
    }

    func didDismiss() {
        dismissing = false
        dismissals += 1
    }
}

struct WorkshopLink: ViewModifier {
    let library: PhotoLibrary
    let cameraModel: CameraModel
    let trial: HingeRouting
    @Binding var drawer: Bool
    @State private var failed = false
    @State private var failedID: String?
    @State private var problem: WorkshopCommunity.LinkError?

    func body(content: Content) -> some View {
        let router = trial.workshop
        // Observe capture state only while a link is waiting. Cancellation can
        // race a completed fetch, so check again before either presentation.
        let next = failed || trial.reading == nil || router.next == nil || cameraModel.captureInProgress ? nil : router.next
        return content
            .task(id: router.change) {
                let change = router.change
                var read = try? await WorkshopShelf.shared.carriedDesigns()
                if read == nil {
                    // Once more, in case the files were only busy.
                    do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                    read = try? await WorkshopShelf.shared.carriedDesigns()
                }
                guard let designs = read, !Task.isCancelled, change == router.change else { return }
                let news = router.takeChanges()
                for swap in news.replaced { cameraModel.finds.replace(swap.old, with:swap.new) }
                cameraModel.installHandmade(designs, pickingUp:news.added)
            }
            .onOpenURL { url in
                if let id = WorkshopCommunity.cameraID(url) ?? CameraLink.waiting(url) { router.enqueue(id) }
            }
            .task(id: next) {
                guard let id = next else { return }
                do {
                    // A camera someone sent is all in the link. Only the gallery's need fetching.
                    let result = try await CameraLink.isSent(id) ? CameraLink.camera(id) : WorkshopCommunity.shared.camera(id)
                    let slot = CameraLink.isSent(id) ? await WorkshopShelf.shared.keepSent(result) : UUID()
                    guard !Task.isCancelled, !cameraModel.captureInProgress, router.next == id else { return }
                    if trial.reading == .absent { drawer = true }
                    router.finishLink(id, camera:result, slot:slot)
                } catch {
                    guard !Task.isCancelled, !cameraModel.captureInProgress, router.next == id else { return }
                    // Leave the request at the head of the queue. Dismissing
                    // Retry re-enables the task once it is safe to present again.
                    failedID = id
                    problem = error as? WorkshopCommunity.LinkError
                    failed = true
                }
            }
            .alert("Camera unavailable",isPresented:$failed) {
                if problem == nil {
                    Button("Retry") { failed = false }
                }
                Button(problem == nil ? "Cancel" : "OK", role: .cancel) {
                    if let failedID { router.finishLink(failedID, camera:nil) }
                }
            } message: {
                switch problem {
                case .unavailable: Text("This camera is no longer available at that link.")
                case .damaged: Text("This link is incomplete, or needs a newer HandMeDown. Ask for the camera again.")
                case nil: Text("Couldn’t load this camera. Check your connection and try again.")
                }
            }
            .fullScreenCover(item:Binding(get:{router.session},set:{ if $0 == nil {router.close(drawer:false)} }),
                             onDismiss:{
                                 router.didDismiss()
                                 if router.returnToCamera { drawer = false }
                             }) { current in
                let panel = WorkshopPanel(library:library, trial:trial, camera:current.camera,
                    slot:current.id, resume:current.resume, gallery:current.gallery, editorFolds:trial.editorFolds, notice:current.notice) { exit in
                    if exit == .drawer { drawer = true }
                    router.close(exit)
                }
                ZStack(alignment:.bottom) {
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
                    if !router.links.isEmpty {
                        Text("Close Workshop to open the next camera.")
                            .font(.footnote.bold()).padding(9)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.bottom, 48).allowsHitTesting(false)
                    }
                }
            }
    }
}
