import CryptoKit
import Foundation
import SwiftUI

/// The web view cannot navigate or send requests. Only these typed actions leave the app.
actor WorkshopCommunity {
    static let shared = WorkshopCommunity()
    private static let endpoint = URL(string: "https://handmedown.camera/api/community/")!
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
        if action == "remember" || action == "receipts" {
            var list = UserDefaults.standard.array(forKey: receipts) as? [[String:String]] ?? []
            if action == "remember" {
                guard let recipe = input["recipe"], recipe.utf8.count <= 8192 else { throw ProofError.invalidRecipe }
                let bytes = Data(recipe.utf8)
                let name = try WorkshopRecipe(json: bytes).name
                let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                if let prior = list.first(where: { $0["hash"] == hash })?["token"] { return prior }
                let token = SymmetricKey(size: .bits256).withUnsafeBytes { buffer in
                    buffer.map { String(format: "%02x", $0) }.joined()
                }
                list.insert(["token":token,"hash":hash,"name":name],at:0)
                UserDefaults.standard.set(Array(list.prefix(100)),forKey:receipts)
                return token
            }
            return String(decoding:try JSONSerialization.data(withJSONObject:list),as:UTF8.self)
        }
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 18)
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
            let response = try await fetch(URLRequest(url:Self.endpoint,timeoutInterval:18))
            guard let value = try JSONSerialization.jsonObject(with:response) as? [String:Any],
                  let rows=value["items"] as? [[String:Any]],
                  let row=rows.first(where:{ $0["id"] as? String == id }), let recipe=row["recipe"]
            else { throw ProofError.invalidRecipe }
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

/// A link only previews an approved design. Adding it or using the camera
/// requires a separate tap. Never replace a draft or fire the shutter on open.
struct WorkshopLink: ViewModifier {
    let library: PhotoLibrary
    let trial: HingeRouting
    @State private var incoming: String?
    @State private var camera: HandmadeCamera?
    @State private var slot = UUID()
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                guard camera == nil, trial.phase == .idle, let id=WorkshopCommunity.cameraID(url) else { return }
                incoming = id
            }
            .task(id: incoming) {
                guard let id=incoming else { return }
                do {
                    let result = try await WorkshopCommunity.shared.camera(id)
                    guard !Task.isCancelled else { return }
                    slot = UUID()
                    camera = result
                } catch {
                    if !Task.isCancelled { failed=true }
                }
                if !Task.isCancelled { incoming=nil }
            }
            .alert("Camera unavailable",isPresented:$failed) {
                Button("OK",role:.cancel) {}
            } message: { Text("Check your connection or choose another camera from the gallery.") }
            .fullScreenCover(item:$camera) { design in
                WorkshopPanel(library:library,trial:trial,camera:design,slot:slot,resume:true) { _ in
                    camera=nil
                }.ignoresSafeArea().statusBarHidden()
            }
    }
}
