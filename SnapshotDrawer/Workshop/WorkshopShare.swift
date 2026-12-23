import CoreTransferable
import SwiftUI
import UIKit

/// A handmade camera as a link. The whole design travels after the `#`, which browsers keep to themselves:
/// nothing about a privately shared camera reaches the website's server.
enum CameraLink {
    private static let prefix = "camera="

    /// The link to send. It opens in any browser, and the page offers to open it in the app.
    /// A camera from the community gallery has a short page of its own.
    static func web(_ revision: RecipeRevision, communityID: String? = nil) -> URL {
        if let communityID, communityID.wholeMatch(of: /c-[0-9a-f]{20}/) != nil {
            return URL(string: "https://handmedown.camera/cameras/")!.appending(path: communityID, directoryHint: .isDirectory)
        }
        return URL(string: "https://handmedown.camera/workshop/#" + prefix + code(revision))!
    }

    /// The same spelling as `copyLink` in transfer.js.
    static func code(_ revision: RecipeRevision) -> String {
        revision.data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// `handmedown://workshop#camera=…`, as a waiting link for the Workshop. It is only read when its turn comes.
    static func waiting(_ url: URL) -> String? {
        guard url.scheme == "handmedown", url.host == "workshop", url.port == nil, url.user == nil,
              url.password == nil, url.query == nil, ["", "/"].contains(url.path),
              let fragment = url.fragment, fragment.hasPrefix(prefix), fragment.utf8.count <= 11_000 else { return nil }
        return fragment
    }

    static func isSent(_ waiting: String) -> Bool { waiting.hasPrefix(prefix) }

    /// The camera inside a waiting link, checked as strictly as one from a file.
    static func camera(_ waiting: String) throws -> HandmadeCamera {
        guard isSent(waiting) else { throw WorkshopCommunity.LinkError.damaged }
        var text = String(waiting.dropFirst(prefix.count))
        guard text.wholeMatch(of: /[A-Za-z0-9_\-]+/) != nil else { throw WorkshopCommunity.LinkError.damaged }
        text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.utf8.count % 4) % 4)
        guard let data = Data(base64Encoded: text), data.count <= 8192,
              let revision = try? RecipeRevision(data), let recipe = try? WorkshopRecipe(json: revision.data)
        else { throw WorkshopCommunity.LinkError.damaged }
        return HandmadeCamera(id: revision.id, json: String(decoding: revision.data, as: UTF8.self),
                              name: recipe.name, illustration: nil)
    }
}

/// What goes with the link: the camera itself, on the drawer's wood, with its name on tape.
private struct CameraCard: View {
    let picture: UIImage
    let name: String
    let credit: String

    var body: some View {
        VStack(spacing: 16) {
            Image(uiImage: picture).resizable().scaledToFit()
                .shadow(color: .black.opacity(0.5), radius: 9, y: 7)
            Text(name).modifier(Taped(tape: .red, size: 25, lean: -1.2))
            if !credit.isEmpty {
                Text("Made by " + credit).font(.custom("AvenirNext-DemiBold", fixedSize: 16)).lineLimit(1)
                    .foregroundStyle(Color(red: 0.25, green: 0.16, blue: 0.09))
            }
        }
        .padding(30)
        .frame(width: 600, height: 510)
        .background { Desk() }
        .clipped()
        .environment(\.dynamicTypeSize, .large)
    }
}

@MainActor enum CameraShare {
    /// The picture first, then the link. If the body can't be drawn, the link still goes.
    static func items(_ revision: RecipeRevision, communityID: String? = nil) async -> [Any] {
        let link = CameraLink.web(revision, communityID: communityID)
        guard let shell = try? await WorkshopBodyRenderer.render(revision) else { return [link] }
        let camera = await WorkshopTile.picture(shell, width: 1200)
        let renderer = ImageRenderer(content: CameraCard(picture: camera, name: shell.recipe.name, credit: credit(revision)))
        renderer.scale = 2
        renderer.isOpaque = true
        guard let picture = renderer.uiImage else { return [link] }
        return [picture, link]
    }

    nonisolated static func credit(_ revision: RecipeRevision) -> String {
        let row = try? JSONSerialization.jsonObject(with: revision.data) as? [String: Any]
        return row?["by"] as? String ?? ""
    }
}

/// Shares the camera that took a print, or any other handmade camera, as a picture and a link.
struct CameraShareButton<Label: View>: View {
    let revision: RecipeRevision
    @ViewBuilder let label: () -> Label
    @State private var parcel: Parcel?
    @State private var working = false

    private struct Parcel: Identifiable {
        let id = UUID()
        let items: [Any]
    }

    /// Nil for a print that a handmade camera didn't take.
    init?(_ record: PhotoRecord, @ViewBuilder label: @escaping () -> Label) {
        guard let file = CameraRecipeFile(record) else { return nil }
        revision = file.revision
        self.label = label
    }

    /// A camera out of the bag.
    init(_ revision: RecipeRevision, @ViewBuilder label: @escaping () -> Label) {
        self.revision = revision
        self.label = label
    }

    var body: some View {
        Button {
            working = true
            Task {
                parcel = Parcel(items: await CameraShare.items(revision))
                working = false
            }
        } label: { label() }
        .disabled(working)
        .accessibilityLabel("Share this camera")
        .accessibilityHint("Sends a picture and a link. Leaves out your photo.")
        .sheet(item: $parcel) { parcel in
            ShareSheet(items: parcel.items).presentationDetents([.medium, .large]).ignoresSafeArea()
        }
    }

    private struct ShareSheet: UIViewControllerRepresentable {
        let items: [Any]
        func makeUIViewController(context: Context) -> UIActivityViewController {
            UIActivityViewController(activityItems: items, applicationActivities: nil)
        }
        func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    }
}

// A print can give its camera back even when the bag no longer has it.
// Only the approved field set travels. Never export the surrounding PhotoRecord.
struct CameraRecipeFile: Transferable {
    let revision: RecipeRevision

    init?(_ record: PhotoRecord) {
        guard let data = record.workshopData,
              let revision = try? RecipeRevision(data),
              record.cameraID == "workshop." + revision.id else { return nil }
        self.revision = revision
    }

    /// A link that opens anywhere. A bare recipe file opened nothing on the phone that received it.
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (item: CameraRecipeFile) in CameraLink.web(item.revision) })
    }
}
