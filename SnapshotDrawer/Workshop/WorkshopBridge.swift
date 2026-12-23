import ImageIO
import SwiftUI
import WebKit

struct HandmadeCamera: Identifiable, Sendable {
    let id: String
    let json: String
    let name: String
    let illustration: Data?
    var communityID: String? = nil
    /// For a draft, the recipe of the camera it was opened from.
    var openedFrom: String? = nil
}

extension HandmadeCamera {
    func spec() throws -> CameraSpec {
        let revision = try RecipeRevision(Data(json.utf8))
        guard revision.id == id else { throw ProofError.invalidRecipe }
        let recipe = try WorkshopRecipe(json:revision.data)
        let layout = try JSONSerialization.jsonObject(with: revision.data) as? [String:Any]
        let parts = layout?["parts"] as? [[String:Any]]
        let flash = parts?.contains { ["Flash","Flashbulb"].contains($0["kind"] as? String ?? "") } ?? true
        return CameraSpec(body:.pointAndShoot, look:WorkshopLook(id:"workshop."+id,recipe:recipe),
                          name:recipe.name, era:"Workshop", trait:recipe.palette + " · " + recipe.frame,
                          shutterSound:recipe.shutterSound, hasDateStamp:false, hasFlash:flash,
                          workshopRevision:revision, workshopTile:illustration)
    }
}

struct HandmadeDraft: Identifiable, Sendable {
    let id:UUID
    let camera:HandmadeCamera
    let date:Date
}

actor WorkshopShelf {
    // A scratch drawer must never read or change the user's bag, drafts or thumbnails.
    static let shared = WorkshopShelf(root: PhotoLibrary.scratchDirectory ?? .applicationSupportDirectory)
    private let engine: ProofEngine
    private let art: URL
    private let drafts: WorkshopDrafts

    init(root: URL) {
        engine = ProofEngine(root: root)
        art = root.appending(path: "CameraTiles")
        drafts = WorkshopDrafts(root: root.appending(path: "HandmadeDrafts"))
    }

    func carriedDesigns() async throws -> [CameraSpec] {
        try await cameras().map { try $0.spec() }
    }

    func savedDrafts(excluding saved: Set<String> = []) throws -> [HandmadeDraft] {
        try drafts.entries().compactMap { entry in
            guard let revision = try? RecipeRevision(entry.data), !saved.contains(revision.id), let recipe = try? WorkshopRecipe(json:revision.data) else {return nil}
            let camera=HandmadeCamera(id:revision.id,json:String(decoding:entry.data,as:UTF8.self),
                                      name:recipe.name,illustration:nil,
                                      openedFrom:entry.openedFrom.map { String(decoding:$0,as:UTF8.self) })
            return HandmadeDraft(id:entry.id,camera:camera,date:entry.date)
        }
    }

    func discardDraft(_ draft:HandmadeDraft) throws {
        try drafts.remove(draft.id,matching:Data(draft.camera.json.utf8))
    }

    func removeCamera(_ camera: HandmadeCamera) async throws {
        let data = Data(camera.json.utf8)
        guard try RecipeRevision(data).id == camera.id else { throw ProofError.invalidRecipe }
        _ = try await engine.perform(["action":"remove", "recipe":camera.json])
        try? FileManager.default.removeItem(at:art.appending(path:camera.id))
        forgetDrafts(of: camera.id)
    }

    /// A draft just like a camera in the bag is hidden while the camera is there. When that camera goes, its
    /// twin goes too, or it would turn up as something to resume. One with any change of its own stays.
    private func forgetDrafts(of id: String, except slot: UUID? = nil) {
        for entry in (try? drafts.entries()) ?? [] where entry.id != slot {
            guard let revision = try? RecipeRevision(entry.data), revision.id == id else { continue }
            try? drafts.remove(entry.id, matching: entry.data)
        }
    }

    /// Writes down a camera somebody sent, before anyone can walk away from it. Returns the draft it is in.
    /// One already in the bag needs none, and trouble here must not keep the Workshop from opening.
    func keepSent(_ camera: HandmadeCamera) async -> UUID {
        let slot = UUID()
        if let bag = try? await cameras(), bag.contains(where: { $0.id == camera.id }) { return slot }
        if let known = try? savedDrafts().first(where: { $0.camera.id == camera.id }) { return known.id }
        try? drafts.store(Data(camera.json.utf8), in: slot)
        return slot
    }

    func cameras() async throws -> [HandmadeCamera] {
        guard case .text(let rows) = try await engine.perform(["action":"list"]),
              let list = try JSONSerialization.jsonObject(with:Data(rows.utf8)) as? [String:Any],
              let entries = list["rows"] as? [[String:Any]] else { throw ProofError.invalidRecipe }
        return try entries.map { entry in
            let rev = try RecipeRevision(JSONSerialization.data(withJSONObject:entry["recipe"] as Any))
            return HandmadeCamera(id:rev.id,json:String(decoding:rev.data,as:UTF8.self),
                name:try WorkshopRecipe(json:rev.data).name,
                illustration:try? Data(contentsOf:art.appending(path:rev.id)))
        }
    }

    nonisolated static func sample(_ path: String?) throws -> String {
        guard let path, ["assets/pier.png","assets/neon.jpg","assets/pub.jpg","assets/dogs.jpg"].contains(path),
              let url = Bundle.main.url(forResource: "workshop-" + path.dropFirst(7), withExtension: "bin")
        else { throw ProofError.badFrame }
        let type = path.hasSuffix(".jpg") ? "jpeg" : "png"
        return "data:image/" + type + ";base64," + (try Data(contentsOf: url)).base64EncodedString()
    }

    func perform(_ request:[String:String], slot:UUID, library:PhotoLibrary) async throws -> ProofReply {
        switch request["action"] {
        case "draft":
            guard let raw=request["recipe"],raw.utf8.count<=8192 else {throw ProofError.invalidRecipe}
            let rev=try RecipeRevision(Data(raw.utf8))
            let origin=request["origin"].flatMap { text -> Data? in
                guard text.utf8.count<=8192 else {return nil}
                return try? RecipeRevision(Data(text.utf8)).data
            }
            try drafts.store(rev.data,in:slot,openedFrom:origin)
            return .text("ok")
        case "sample":
            return .text(try Self.sample(request["name"]))
        // A sample is only a proof. The native shutter is the sole drawer writer.
        case "capture": throw ProofError.unknownAction
        case "add","replace","remove":
            let rev = try RecipeRevision(Data((request["recipe"] ?? "").utf8))
            let result = try await engine.perform(request)
            if request["action"] != "remove" {try? drafts.remove(slot,matching:rev.data)}
            if request["action"] == "replace", let old = request["replacing"], old != rev.id {
                // The bag has already refused anything but a plain camera ID.
                try? FileManager.default.removeItem(at:art.appending(path:old))
                forgetDrafts(of: old)
            }
            // The bench may still be showing the camera taken out, and its own draft is what keeps that safe.
            if request["action"] == "remove" {forgetDrafts(of: rev.id, except: slot)}
            let target = art.appending(path:rev.id)
            if request["action"] == "remove" {try? FileManager.default.removeItem(at:target)}
            else if let text = request["tile"], text.utf8.count < 400_000, let png = Data(base64Encoded:text),
                    let src = CGImageSourceCreateWithData(png as CFData,nil),
                    let props = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [String:Any],
                    props[kCGImagePropertyPixelWidth as String] as? Int == 360,
                    props[kCGImagePropertyPixelHeight as String] as? Int == 237 {
                try? FileManager.default.createDirectory(at:art,withIntermediateDirectories:true)
                try? png.write(to:target,options:.atomic)
            }
            return result
        default: return try await engine.perform(request)
        }
    }
}

/// Where someone goes when they leave the Workshop. `camera` is the camera they just put in their bag.
enum WorkshopExit { case bag, drawer, camera }

struct WorkshopPanel: UIViewControllerRepresentable {
    let library: PhotoLibrary
    let trial: HingeRouting
    var camera: HandmadeCamera?
    let slot:UUID
    var resume: Bool
    let gallery: Bool
    let editorFolds: Int
    /// Said once the bench is ready.
    let notice: String?
    var exit: (WorkshopExit)->Void
    func makeUIViewController(context:Context) -> Controller { Controller(owner:self) }
    func updateUIViewController(_ controller:Controller,context:Context) {
        controller.handleFold()
    }
    static func dismantleUIViewController(_ c:Controller,coordinator:()) {
        c.foldTask?.cancel()
        c.owner.trial.end(c.owner.slot)
        c.web.configuration.userContentController.removeScriptMessageHandler(forName:"workshop",contentWorld:.page)
        c.web.stopLoading()
    }

    final class Controller: UIViewController, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
        let owner: WorkshopPanel
        let web: WKWebView
        private let opening = UIStackView()
        private let progress = UIActivityIndicatorView(style: .medium)
        // Overlap the bundled sample read with WebKit startup. Do not queue
        // it behind the bag scan or keep a web process alive while shooting.
        private let openingScene = Task.detached(priority: .userInitiated) {
            try WorkshopShelf.sample("assets/pier.png")
        }
        private let start = Date()
        private var loading = true
        private var draftSlot: UUID
        private var lastFold: Int
        fileprivate var foldTask: Task<Void, Never>?
        private var editorReady = false
        private var pending = 0
        private var remote = 0
        private var recovery = WorkshopRecovery()
        private var sharing = false
        private var addedInTry = false
        private let feel = PartFeel()
        private var leavingWithCamera = false

        init(owner:WorkshopPanel) {
            self.owner = owner
            draftSlot = owner.slot
            lastFold = owner.editorFolds
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            web = WKWebView(frame:.zero,configuration:configuration)
            super.init(nibName:nil,bundle:nil)
            configuration.userContentController.addScriptMessageHandler(self,contentWorld:.page,name:"workshop")
        }
        required init?(coder:NSCoder) { nil }
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = UIColor(red:0.063,green:0.161,blue:0.133,alpha:1)
            web.navigationDelegate=self
            web.scrollView.contentInsetAdjustmentBehavior = .never
            web.scrollView.bounces=false
            // WKWebView's outer pan must not drag the toolbar away. Nested
            // controls and the preview each own their own CSS scroll region.
            web.scrollView.isScrollEnabled=false
            web.translatesAutoresizingMaskIntoConstraints=false
            view.addSubview(web)
            let safe=view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([web.topAnchor.constraint(equalTo:safe.topAnchor),
               web.bottomAnchor.constraint(equalTo:view.keyboardLayoutGuide.topAnchor),
               web.leadingAnchor.constraint(equalTo:safe.leadingAnchor),web.trailingAnchor.constraint(equalTo:safe.trailingAnchor)])
            // WebKit's own cancel button cannot respond before the first page loads.
            let title = UILabel()
            title.text = "Camera Workshop"
            title.font = .preferredFont(forTextStyle: .title2)
            title.textColor = .white
            title.adjustsFontForContentSizeCategory = true
            progress.color = .white
            let back = UIButton(configuration: .filled(), primaryAction: UIAction(title: "Back to bag") { [weak self] _ in
                guard let self, !opening.isHidden else { return }
                route(recovery.exit(drawer: false))
                web.stopLoading()
            })
            back.configuration?.baseBackgroundColor = UIColor(red: 1, green: 0.81, blue: 0.38, alpha: 1)
            back.configuration?.baseForegroundColor = view.backgroundColor
            back.configuration?.buttonSize = .large
            opening.axis = .vertical
            opening.alignment = .center
            opening.spacing = 14
            opening.translatesAutoresizingMaskIntoConstraints = false
            [title, progress, back].forEach(opening.addArrangedSubview)
            view.addSubview(opening)
            NSLayoutConstraint.activate([opening.centerXAnchor.constraint(equalTo: web.centerXAnchor),
                                         opening.centerYAnchor.constraint(equalTo: web.centerYAnchor)])
            loadEditor()
        }
        func handleFold() {
            // A share completion can arrive before UIKit finishes dismissing
            // the sheet and before the bridge promise unlocks the web editor.
            guard foldTask == nil, editorReady, !sharing,
                  owner.trial.shouldLeaveEditor(slot: owner.slot, after: lastFold) else { return }
            foldTask = Task { [weak self] in
                guard let self else { return }
                defer { self.foldTask = nil }
                while !Task.isCancelled, editorReady, !recovery.exited, !recovery.terminated,
                      owner.trial.shouldLeaveEditor(slot: owner.slot, after: lastFold) {
                    let fold = owner.trial.editorFolds
                    if sharing { return } // Completion resumes the pending fold.
                    if presentedViewController == nil {
                        // A busy editor asks for another turn. Once exitWorkshop
                        // accepts, its draft checks and confirmation own the exit.
                        let accepted: Bool? = await withCheckedContinuation { continuation in
                            web.callAsyncJavaScript("""
                                if (locked || switching) return false;
                                return (await exitWorkshop('fold', {generation})) !== 'stale'
                                """, arguments: ["generation": String(fold)], in: nil, in: .page) { result in
                                continuation.resume(returning: (try? result.get()) as? Bool)
                            }
                        }
                        guard let accepted else { return }
                        if accepted { lastFold = fold; continue }
                    }
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                }
            }
        }
        private func loadEditor() {
            editorReady = false
            opening.isHidden = false
            progress.startAnimating()
            web.isHidden = true
            loading=true
            guard let url=Bundle.main.url(forResource:"Mobile",withExtension:"html") else {route(recovery.exit(drawer:false));return}
            web.isOpaque=false
            guard let html=try? String(contentsOf:url,encoding:.utf8) else {route(recovery.exit(drawer:false));return}
            web.loadHTMLString(html,baseURL:nil)
        }
        func webView(_ webView: WKWebView,decidePolicyFor action:WKNavigationAction) async -> WKNavigationActionPolicy {
            guard loading,action.targetFrame?.isMainFrame==true,action.request.url?.scheme=="about" else{return .cancel}
            loading=false
            return .allow
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            recovery.lostPage()
            restoreIfNeeded()
        }
        private func restoreIfNeeded() {
            let busy = sharing || pending != 0 || presentedViewController != nil
            route(recovery.resume(busy:busy))
        }
        private func route(_ route:WorkshopRecovery.Destination) {
            switch route {
            case .wait: break
            case .reload: loadEditor()
            case .exit(let drawer): owner.exit(leavingWithCamera ? .camera : drawer ? .drawer : .bag)
            }
        }
        override func viewDidAppear(_ animated:Bool) {
            super.viewDidAppear(animated)
            restoreIfNeeded()
        }
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
            guard !recovery.exited else { return }
            web.isHidden = false
            progress.stopAnimating()
            opening.isHidden = true
            FileHandle.standardError.write(Data("Workshop loaded\n".utf8))
            let restoring = recovery.reloaded
            #if targetEnvironment(simulator) && DEBUG
            let mode = restoring ? "" : UserDefaults.standard.string(forKey:"workshopTest") ?? ""
            #else
            let mode = ""
            #endif
            let recipe = recovery.lastRecipe ?? owner.camera?.json ?? ""
            let origin = recovery.lastRecipe == nil ? owner.camera?.openedFrom : recovery.lastOrigin
            let notice = "Workshop restarted. Check your last changes."
            web.callAsyncJavaScript("""
                if (sourceID) window.gallerySource={id:sourceID,recipe:JSON.parse(sourceRecipe)};
                await bootMobile(recipe,mode,resume,gallery,origin); if (notice) say(notice); return true
                """,
                arguments:["sourceID":owner.camera?.communityID ?? "", "sourceRecipe":owner.camera?.json ?? "",
                           "recipe":recipe,"origin":origin ?? "","mode":mode,"resume":restoring || owner.resume,
                           "gallery":owner.gallery && !restoring,
                           "notice":restoring ? notice : owner.notice ?? ""],in:nil,in:.page){ result in
                FileHandle.standardError.write(Data("Workshop test finished in \(Date().timeIntervalSince(self.start)) s\n".utf8))
                if case .success = result { self.editorReady = true; self.handleFold() }
                if case .failure(let error)=result {FileHandle.standardError.write(Data("Workshop load error \(error)\n".utf8))}
            }
        }
        /// `folder` held a file made for this sheet, and goes when the sheet does.
        private func presentShare(_ items: [Any], folder: URL?, reply: @escaping @MainActor (Any?, String?) -> Void) {
            let share=UIActivityViewController(activityItems:items,applicationActivities:nil)
            share.popoverPresentationController?.sourceView=view
            share.popoverPresentationController?.sourceRect=CGRect(x:view.bounds.midX,y:0,width:1,height:1)
            sharing=true
            share.completionWithItemsHandler={ [weak self] _,sent,_,_ in
                if let folder { try? FileManager.default.removeItem(at:folder) }
                reply(sent ? "saved":"cancelled",nil)
                self?.sharing=false
                self?.handleFold()
                if let self, self.recovery.terminated {
                    self.route(self.recovery.resume(busy:self.pending != 0))
                }
            }
            present(share, animated: true) { [weak self] in
                #if DEBUG && targetEnvironment(simulator)
                // Some simulators reject physical hinge commands and
                // the ordinary test hinge is behind this system sheet.
                if DebugOverrides.hinge == .fullyOpen, UserDefaults.standard.bool(forKey: "testShareFold") {
                    self?.owner.trial.hingeChanged(.closed)
                }
                #endif
            }
        }
        /// Try can put its camera in the bag without going back to the editor. The editor hears about it afterwards.
        private func tryBag(_ shell: WorkshopShell, _ payload: [String: String]) -> WorkshopTryBag {
            let revision = shell.revision, slot = draftSlot, library = owner.library, router = owner.trial.workshop
            let origin = payload["origin"].flatMap { try? RecipeRevision(Data($0.utf8)).id }
            let place: @MainActor @Sendable () async -> BagPlace? = {
                guard let cameras = try? await WorkshopShelf.shared.cameras() else { return nil }
                return BagPlace.of(revision, openedFrom: origin, in: cameras)
            }
            return WorkshopTryBag(place: place) { [weak self] old in
                let isNew = await place() != .inBag
                var request = ["action": "add", "recipe": String(decoding: revision.data, as: UTF8.self)]
                if let old {
                    request["action"] = "replace"
                    request["replacing"] = old
                }
                if isNew { request["tile"] = await WorkshopTile.encoded(shell) }
                _ = try await WorkshopShelf.shared.perform(request, slot: slot, library: library)
                router.bagChanged(added: revision, replacing: old)
                self?.addedInTry = true
                if isNew, let id = payload["communityID"] {
                    Task { await WorkshopCommunity.shared.countAddition(id) }
                }
            }
        }
        func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage,
                                   replyHandler:@escaping @MainActor (Any?,String?)->Void) {
            guard !recovery.exited, !recovery.terminated, message.frameInfo.isMainFrame, message.webView===web,
               let payload=message.body as? [String:String], let action=payload["action"] else{replyHandler(nil,"Unavailable");return}
            // Before everything else: a tap in the hand is only right at once, and it must not use up a save's turn.
            if action == "feel" {
                feel.play(payload["kind"])
                replyHandler("ok",nil)
                return
            }
            // Nor may a full queue of saves keep a reported camera on screen. At once also keeps hide and unhide in order.
            if HiddenCameras.actions.contains(action) {
                if let ids = try? HiddenCameras(defaults: .standard).perform(action, id: payload["id"]),
                   let list = try? JSONEncoder().encode(ids) {
                    replyHandler(String(decoding: list, as: UTF8.self), nil)
                } else { replyHandler(nil, "Couldn’t hide this camera.") }
                return
            }
            if action == "fold" {
                // Draft persistence may have outlasted the fold that requested it.
                guard let generation = payload["generation"].flatMap(Int.init),
                      owner.trial.acceptsFoldExit(slot: owner.slot, generation: generation) else {
                    replyHandler("stale", nil)
                    return
                }
                replyHandler("ok", nil)
                route(recovery.exit(drawer: false))
                return
            }
            if action=="leave" || action=="drawer" {
                replyHandler("ok",nil);route(recovery.exit(drawer:action=="drawer"));return
            }
            if action=="live" {
                guard presentedViewController == nil, let scene = view.window?.windowScene,
                      let shell = try? WorkshopShell(payload) else {replyHandler(nil,"Camera unavailable");return}
                owner.trial.begin(owner.slot)
                addedInTry = false
                let bag = tryBag(shell, payload)
                let screen = WorkshopCapture(shell:shell,library:owner.library,scene:scene,trial:owner.trial,bag:bag) { [weak self] destination, saveFailed in
                    guard let self, !self.recovery.exited, !self.recovery.leavingForDrawer else {return}
                    self.recovery.leavingForDrawer = destination != .edit
                    self.leavingWithCamera = destination == .camera
                    self.dismiss(animated:true) { [weak self] in
                        guard let self else {return}
                        self.owner.trial.end(self.owner.slot)
                        if destination != .edit {self.route(self.recovery.exit(drawer:true));return}
                        if self.recovery.terminated {self.restoreIfNeeded();return}
                        self.web.callAsyncJavaScript("finishLive(added, saveFailed)",
                                                     arguments:["added":self.addedInTry, "saveFailed":saveFailed],
                                                     in:nil, in:.page, completionHandler:nil)
                    }
                }
                let host = UIHostingController(rootView:screen)
                host.modalPresentationStyle = .fullScreen
                present(host,animated:true)
                replyHandler("ok",nil)
                return
            }
            if action == "branch" {
                guard let raw = payload["recipe"], raw.utf8.count <= 8192 else {
                    replyHandler(nil,"Invalid camera"); return
                }
                let newSlot = UUID()
                pending += 1
                Task { [self] in
                    defer { pending -= 1; restoreIfNeeded() }
                    var draft = ["action":"draft","recipe":raw]
                    draft["origin"] = payload["origin"]
                    if payload["store"] == "yes" {
                        do {
                            _ = try await WorkshopShelf.shared.perform(draft,slot:newSlot,library:owner.library)
                        } catch {
                            replyHandler(nil,"Couldn’t save the imported camera.")
                            return
                        }
                    }
                    draftSlot = newSlot
                    recovery.didSave(draft)
                    replyHandler("ok",nil)
                }
                return
            }
            // Network latency must never consume a local write or dismissal slot.
            if ["submit","community","status","report"].contains(action) {
                guard remote < 6 else { replyHandler(nil,"Please try again."); return }
                remote += 1
                Task { [self] in
                    defer { remote -= 1 }
                    do { replyHandler(try await WorkshopCommunity.shared.perform(payload),nil) }
                    catch { replyHandler(nil,"Couldn’t reach the gallery.") }
                }
                return
            }
            if action == "share" {
                guard let raw = payload["recipe"], raw.utf8.count <= 8192,
                      let revision = try? RecipeRevision(Data(raw.utf8)), !sharing, presentedViewController == nil else {
                    replyHandler(nil,"Couldn’t share this camera."); return
                }
                // Drawing the picture takes a moment. A fold waits for it, as it does for the sheet.
                sharing = true
                Task { [self] in
                    let items = await CameraShare.items(revision, communityID:payload["communityID"])
                    guard presentedViewController == nil, view.window != nil, !recovery.exited else {
                        sharing = false
                        replyHandler(nil,"Couldn’t share this camera.")
                        handleFold()
                        restoreIfNeeded()
                        return
                    }
                    presentShare(items, folder:nil, reply:replyHandler)
                }
                return
            }
            guard pending < 3 || action == "draft" else { replyHandler(nil,"Please try again.");return }
            let slot = draftSlot
            pending+=1
            Task { [self] in
                defer {
                    pending-=1
                    restoreIfNeeded()
                }
                do {
                    if action == "sample", payload["name"] == "assets/pier.png" {
                        replyHandler(try await openingScene.value, nil)
                        return
                    }
                    if ["remember","receipts","forget","confirmReceipt"].contains(action) {
                        let response = try await WorkshopCommunity.shared.perform(payload)
                        replyHandler(response,nil)
                        return
                    }
                    switch try await WorkshopShelf.shared.perform(payload,slot:slot,library:owner.library) {
                    case .text(let result):
                        if ["add","replace","remove"].contains(action) {
                            let added = action == "remove" ? nil : try? RecipeRevision(Data((payload["recipe"] ?? "").utf8))
                            owner.trial.workshop.bagChanged(added:added, replacing:payload["replacing"])
                        }
                        if slot == draftSlot { recovery.didSave(payload) }
                        replyHandler(result,nil)
                        if action == "add" || action == "replace", let id = payload["communityID"] {
                            Task { await WorkshopCommunity.shared.countAddition(id) }
                        }
                    case .file(let file):
                        guard presentedViewController==nil,view.window != nil else{throw ProofError.busy}
                        let folder=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
                        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                        let url=folder.appending(path:file.name)
                        do {try file.save(to:url)} catch {try? FileManager.default.removeItem(at:folder);throw error}
                        presentShare([url], folder:folder, reply:replyHandler)
                    }
                }catch{
                    replyHandler(nil,"Couldn’t save. Your previous print is safe.")
                }
            }
        }
    }
}
