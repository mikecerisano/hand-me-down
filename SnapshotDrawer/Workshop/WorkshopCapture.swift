import SwiftUI
import CoreImage
import ImageIO

/// Only the shell and its layout cross from the builder. Sensor frames stay native.
struct WorkshopShell {
    let revision: RecipeRevision
    let recipe: WorkshopRecipe
    let image: UIImage
    let finder: CGRect
    let shutter: CGRect

    init(_ payload: [String:String]) throws {
        let revision = try RecipeRevision(Data((payload["recipe"] ?? "").utf8))
        self.revision = revision
        recipe = try WorkshopRecipe(json: revision.data)
        guard let text = payload["body"], text.utf8.count < 6_000_000,
              let data = Data(base64Encoded:text),
              let source = CGImageSourceCreateWithData(data as CFData,nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
              props[kCGImagePropertyPixelWidth as String] as? Int == 1200,
              props[kCGImagePropertyPixelHeight as String] as? Int == 790,
              let shell = CGImageSourceCreateImageAtIndex(source,0,nil) else { throw ProofError.badFrame }
        image = UIImage(cgImage:shell)
        func rect(_ key:String) throws -> CGRect {
            let v = try JSONDecoder().decode([CGFloat].self,from:Data((payload[key] ?? "").utf8))
            guard v.count == 4, v.allSatisfy(\.isFinite), v[2] > 0, v[3] > 0 else { throw ProofError.badFrame }
            let rect = CGRect(x:v[0],y:v[1],width:v[2],height:v[3])
            guard CGRect(x:0,y:0,width:1200,height:790).contains(rect) else { throw ProofError.badFrame }
            return rect
        }
        finder = try rect("finder")
        shutter = try rect("shutter")
    }
}

private actor WorkshopFinder {
    private var look: WorkshopLook
    let edits: Edits
    init(_ look: WorkshopLook, edits: Edits) { self.look = look; self.edits = edits }

    func render(_ frame: CameraFrame) -> CGImage? {
        guard !Task.isCancelled else {return nil}
        // The recipe is fixed for this session. Calculate 65,537 entries only once.
        if look.liveCurve == nil {look.liveCurve = WorkshopPrint.tone(look.recipe)}
        let crop = LookRenderer.apply(edits, to:frame.image)
        let small = LookRenderer.resize(crop,longEdge:360)
        let request = RenderRequest(flashFired:false,dateStamp:nil,seed:0,isLive:true)
        let shot = look.treatment(small,request)
        return LookRenderer.context.createCGImage(shot, from:shot.extent.integral)
    }
}

@MainActor
final class WorkshopSaveTime {
    private var token = UIBackgroundTaskIdentifier.invalid
    init() {
        token = UIApplication.shared.beginBackgroundTask(withName:"Workshop print") { [weak self] in
            self?.end()
        }
    }
    func end() {
        guard token != .invalid else {return}
        let current = token
        token = .invalid
        UIApplication.shared.endBackgroundTask(current)
    }
}

struct WorkshopCapture: View {
    let shell: WorkshopShell
    let library: PhotoLibrary
    let scene: UIWindowScene
    let leave: (Bool) -> Void
    // This UIHostingController is presented by UIKit. It has its own SwiftUI
    // environment, so follow the presenting window's actual activation state.
    @State private var active = false
    @State private var source: (any CameraCapturing)?
    @State private var turn: ScreenTurn = .landscapeRight
    @State private var preview: CGImage?
    @State private var printImage: CGImage?
    @State private var busy = false
    @State private var retry = 0
    @State private var error: String?
    @State private var status = "Starting camera…"
    @State private var saved = false
    @State private var sequence = CaptureSequence()

    private var framing: Edits {
        var e = Edits()
        e.aspect = shell.recipe.aspect
        return e
    }

    var body: some View {
        VStack(spacing:6) {
            HStack {
                Button("Back") {leave(false)}.frame(minWidth:50,minHeight:44)
                Spacer()
                Text(shell.recipe.name).font(.headline).lineLimit(1)
                Spacer()
                Button("Drawer") {leave(true)}.frame(minWidth:64,minHeight:44)
            }.disabled(busy)
            GeometryReader { box in
                let scale = min(box.size.width/1200,box.size.height/790)
                ZStack {
                    Image(uiImage:shell.image).resizable().accessibilityHidden(true)
                    Color.black.overlay {
                        if let preview {
                            Image(decorative:preview,scale:1).resizable().scaledToFit()
                        }
                    }
                    .frame(width:shell.finder.width*scale,height:shell.finder.height*scale)
                    .clipShape(RoundedRectangle(cornerRadius:8*scale))
                    .position(x:shell.finder.midX*scale,y:shell.finder.midY*scale)
                    Button(action:take) {
                        Color.clear.frame(width:max(44,shell.shutter.width*scale),height:max(44,shell.shutter.height*scale))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Take photo").accessibilityIdentifier("workshop-shutter")
                        .disabled(preview == nil || busy || saved || !active || error != nil)
                        .position(x:shell.shutter.midX*scale,y:shell.shutter.midY*scale)
                }
                .frame(width:1200*scale,height:790*scale)
                .opacity(saved ? 0 : 1).allowsHitTesting(!saved).accessibilityHidden(saved)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .overlay {
                    if let printImage, saved {
                        Image(decorative:printImage,scale:1).resizable().scaledToFit()
                            .padding(10).background(.white).shadow(radius:8).padding(10)
                    }
                }
            }
            HStack {
                if busy {ProgressView().tint(.white)}
                Text(error ?? status).lineLimit(3).minimumScaleFactor(0.75)
                if error != nil {Button("Retry"){retry += 1}.frame(minHeight:44)}
                if saved {Button("Again"){printImage=nil;saved=false;status="Starting camera…"}.frame(minHeight:44)}
            }.frame(minHeight:44)
        }
        .padding(.horizontal,12).foregroundStyle(.white).tint(.yellow)
        .background(Color(red:0.06,green:0.16,blue:0.13).ignoresSafeArea())
        .background(TurnReader { next in
            turn=next
            if let source {Task {await source.turned(to:next)}}
        })
        .onAppear { active = scene.activationState == .foregroundActive }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.didActivateNotification, object: scene)) { _ in
            active = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification, object: scene)) { _ in
            active = false
        }
        .task(id: Run(active:active && !saved, retry:retry)) {
            if active && !saved {
                await sequence.run {
                    if !saved {await start()}
                }
            }
        }
    }

    private struct Run: Equatable {let active: Bool; let retry: Int}

    private func start() async {
        error=nil
        preview=nil
        status="Starting camera…"
        #if targetEnvironment(simulator) && DEBUG
        let camera: any CameraCapturing = DemoCamera()
        #else
        let camera: any CameraCapturing = DeviceCamera(workshopCapture:true)
        #endif
        let access = await camera.access()
        let allowed = access == .undetermined ? await camera.requestAccess() : access
        guard !Task.isCancelled else {return}
        guard allowed == .allowed else {error="Allow camera access in Settings or go back to samples.";return}
        source=camera
        let renderer=WorkshopFinder(WorkshopLook(id:"workshop."+shell.revision.id,recipe:shell.recipe),edits:framing)
        do {
            await camera.turned(to:turn)
            try Task.checkCancellation()
            try await camera.start()
            // Session interruptions can stop callbacks without closing the stream.
            let clock = ContinuousClock()
            var lastFrame = clock.now
            let watchdog = Task { @MainActor in
                while !Task.isCancelled {
                    do {try await Task.sleep(for:.seconds(2))} catch {return}
                    guard !busy && !saved && active else {lastFrame=clock.now;continue}
                    if clock.now - lastFrame > .seconds(6) {
                        preview=nil
                        error="Camera stopped."
                        break
                    }
                }
            }
            defer {watchdog.cancel()}
            for await frame in camera.frames {
                try Task.checkCancellation()
                if !busy, let image=await renderer.render(frame), !Task.isCancelled {
                    if preview == nil {
                        #if targetEnvironment(simulator)
                        status="Simulated camera"
                        #else
                        status="Tap the shutter"
                        #endif
                    }
                    lastFrame=clock.now
                    if error != nil {error=nil}
                    preview=image
                }
                try await Task.sleep(for:.milliseconds(55))
            }
            if !Task.isCancelled && !saved {error="Camera stopped."}
        } catch {
            if !Task.isCancelled { self.error="Camera unavailable." }
        }
        source=nil
        preview=nil
        await sequence.finishCapture()
        await camera.stop()
    }

    private func take() {
        guard let source, !busy, !saved, active, preview != nil else {return}
        busy=true
        status="Developing…"
        let when=Date(), revision=shell.revision
        let protection=WorkshopSaveTime()
        sequence.capture {
            defer {busy=false;protection.end()}
            do {
                let original=try await source.capture(flash:false)
                let record=try await library.add(original:original.data,fileExtension:original.fileExtension,
                    capturedAt:when,cameraID:"workshop."+revision.id,flashFired:original.flashFired,
                    dateStampOn:false,workshopData:revision.data)
                try? await library.numberPrint(record.id)
                let url=await library.originalURL(for:record)
                printImage=await Thumbnailer().render(record:record,originalAt:url,longEdge:1000,from:1000)
                error=nil
                saved=true
                status=printImage == nil ? "Saved. Open the drawer to view." : "In your drawer"
                UIAccessibility.post(notification:.announcement,argument:status)
            } catch {
                status="Couldn’t save. Tap the shutter to retry."
            }
        }
    }
}
