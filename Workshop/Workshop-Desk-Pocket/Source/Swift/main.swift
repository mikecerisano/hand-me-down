import AppKit
import WebKit
import UniformTypeIdentifiers

@MainActor
final class Desk: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKScriptMessageHandlerWithReply, WKUIDelegate {
    var window: NSWindow!
    var web: WKWebView!
    private let engine = ProofEngine()
    private var pending = 0
    private var initialLoad = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = WKWebViewConfiguration()
        #if CHECKS
        config.preferences.inactiveSchedulingPolicy = .none
        #endif
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "workshop")
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1260, height: 822),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.title = "HandMeDown Camera Workshop"
        window.minSize = NSSize(width: 760, height: 600)
        window.center()
        #if CHECKS
        window.alphaValue = 0
        window.orderBack(nil)
        #else
        if let screen = window.screen {
            let frame = screen.visibleFrame.insetBy(dx: 14, dy: 14)
            window.setFrame(window.frame.intersection(frame), display: false)
        }
        installMenu()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: false)
        #endif
        guard let url = Bundle.main.url(forResource: "Workshop", withExtension: "html"),
              let markup = try? String(contentsOf: url, encoding: .utf8) else { exit(2) }
        web.loadHTMLString(markup, baseURL: nil)
    }

    private func installMenu() {
        let menu = NSMenu()
        func submenu(_ name: String) -> NSMenu {
            let item = NSMenuItem()
            menu.addItem(item)
            let m = NSMenu(title: name)
            item.submenu = m
            return m
        }
        let app = submenu("Camera Workshop")
        app.addItem(withTitle: "Quit Camera Workshop", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = submenu("File")
        for (title,id,key) in [("Open Recipe…","open","o"),("Save Recipe…","save","s"),
                               ("Try Your Photo…","pick","i"),("Proof Roll","rollOpen","p"),("Camera Bag","bagOpen","b")] {
            let item = file.addItem(withTitle: title, action: #selector(click(_:)), keyEquivalent: key)
            item.target = self
            item.representedObject = id
        }
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = submenu("Edit")
        for (name,selector,key) in [("Undo","undo:","z"),("Cut","cut:","x"),("Copy","copy:","c"),
                                    ("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.addItem(withTitle:name, action: NSSelectorFromString(selector), keyEquivalent:key)
        }
        NSApp.mainMenu = menu
    }

    @objc func click(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        web.callAsyncJavaScript("if(!document.querySelector('dialog[open]'))document.getElementById(id).click()",
                                arguments:["id":id], in:nil, in:.page, completionHandler:nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let allowed = initialLoad && action.targetFrame?.isMainFrame == true && action.request.url?.scheme == "about"
        if allowed { initialLoad = false }
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        guard frame.isMainFrame, window.attachedSheet == nil else { completionHandler(nil); return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.json,.jpeg,.png,.webP]
        panel.beginSheetModal(for: window) { result in
            completionHandler(result == .OK ? panel.urls : nil)
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.webView === web,
              let payload = message.body as? [String:String], pending < 3 else {
            replyHandler(nil,"Unavailable"); return
        }
        #if CHECKS
        FileHandle.standardError.write(Data(("Request " + (payload["action"] ?? "nil") + "\n").utf8))
        #endif
        pending += 1
        Task {
            defer { pending -= 1 }
            do {
                switch try await engine.perform(payload) {
                case .text(let text): replyHandler(text, nil)
                case .file(let file):
                    #if CHECKS
                    try testSave(file)
                    replyHandler("saved",nil)
                    #else
                    guard window.attachedSheet == nil else { throw ProofError.busy }
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = file.isPhoto ? [.png] : [.json]
                    panel.nameFieldStringValue = file.name
                    panel.message = "Choose a new filename. Existing files will be kept."
                    guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else {
                        replyHandler("cancelled",nil); return
                    }
                    try file.save(to: url)
                    replyHandler("saved", nil)
                    #endif
                }
            } catch { replyHandler(nil, "Could not complete this proof.") }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        #if CHECKS
        runChecks()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let app = NSApplication.shared
let desk = Desk()
app.delegate = desk
#if CHECKS
app.setActivationPolicy(.prohibited)
#else
app.setActivationPolicy(.regular)
#endif
app.run()
