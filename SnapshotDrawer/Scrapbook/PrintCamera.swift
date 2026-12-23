import SwiftUI

/// A print made by somebody's own camera has that camera's whole recipe inside it. This gives the camera back.
@MainActor enum PrintCamera {
    enum Failure: Error { case noRecipe }

    nonisolated static func revision(_ record: PhotoRecord) -> RecipeRevision? {
        guard let data = record.workshopData, let revision = try? RecipeRevision(data),
              record.cameraID == "workshop." + revision.id else { return nil }
        return revision
    }

    /// Puts it in the bag. Putting in one that is there already changes nothing, its picture included, so then
    /// none is drawn.
    @discardableResult static func putBack(_ record: PhotoRecord, in shelf: WorkshopShelf = .shared, library: PhotoLibrary,
                                           tile: @MainActor (RecipeRevision) async -> String?) async throws -> RecipeRevision {
        guard let revision = revision(record) else { throw Failure.noRecipe }
        var request = ["action": "add", "recipe": String(decoding: revision.data, as: UTF8.self)]
        let carried = (try? await shelf.cameras())?.contains { $0.id == revision.id } ?? false
        if !carried, let tile = await tile(revision) { request["tile"] = tile }
        _ = try await shelf.perform(request, slot: UUID(), library: library)
        return revision
    }

    /// Its picture, as the Workshop would have drawn it for the bag. The camera works without one.
    static func tile(_ revision: RecipeRevision) async -> String? {
        guard let shell = try? await WorkshopBodyRenderer.render(revision) else { return nil }
        return await WorkshopTile.encoded(shell)
    }
}

/// In a row where they fit across, or one above another. The same views either way, so a sheet that one of
/// them has open stays open when the screen turns.
private struct RowOrColumn: Layout {
    var rowSpacing: CGFloat = 14
    var columnSpacing: CGFloat = 2

    private func measure(_ width: CGFloat?, _ subviews: Subviews) -> (sizes: [CGSize], row: Bool, whole: CGSize) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let gaps = CGFloat(max(0, sizes.count - 1))
        let across = sizes.reduce(0) { $0 + $1.width } + gaps * rowSpacing
        if across <= width ?? .infinity {
            return (sizes, true, CGSize(width: across, height: sizes.map(\.height).max() ?? 0))
        }
        return (sizes, false, CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.reduce(0) { $0 + $1.height } + gaps * columnSpacing))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        measure(proposal.width, subviews).whole
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (sizes, row, _) = measure(proposal.width, subviews)
        var along = row ? bounds.minX : bounds.minY
        for (view, size) in zip(subviews, sizes) {
            if row {
                view.place(at: CGPoint(x: along, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
                along += size.width + rowSpacing
            } else {
                view.place(at: CGPoint(x: bounds.midX, y: along), anchor: .top, proposal: ProposedViewSize(size))
                along += size.height + columnSpacing
            }
        }
    }
}

/// What the back of a handmade camera's print offers: the camera itself, or its recipe for somebody else.
struct PrintCameraLabels: View {
    let record: PhotoRecord
    let model: ScrapbookModel
    /// Puts the print down, for a device that then turns to its camera by itself.
    let leave: () -> Void
    @Environment(HingeRouting.self) private var trial: HingeRouting?
    @Environment(\.backToCamera) private var backToCamera
    @State private var working = false
    @State private var done = false
    @State private var note: String?
    /// Whether these labels are still in front of somebody. The camera can take seconds to draw.
    @MainActor private final class Presence { var here = true }
    @State private var presence = Presence()

    var body: some View {
        VStack(spacing: 2) {
            RowOrColumn { labels }
            if let note {
                Text(note).font(.custom("AvenirNext-DemiBold", size: 14)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { presence.here = true }
        .onDisappear { presence.here = false }
    }

    @ViewBuilder private var labels: some View {
        Button(working ? "ONE MOMENT…" : done ? "IN YOUR HAND  ✓" : "USE THIS CAMERA") { use() }
            .buttonStyle(LabelTape(tape: .green, size: 13, lean: 0.6))
            .disabled(working || done || trial == nil)
            .accessibilityHint("Puts the camera that took this in your bag, ready to shoot.")
        if let share = CameraShareButton(record, label: { Text("SHARE CAMERA") }) {
            share.buttonStyle(LabelTape(tape: .blue, size: 13, lean: -0.5))
        }
    }

    private func use() {
        guard !working, let trial else { return }
        working = true
        note = nil
        Task {
            defer { working = false }
            do {
                let revision = try await PrintCamera.putBack(record, library: model.library, tile: PrintCamera.tile)
                // The bag is read again, and this camera is picked up.
                trial.workshop.bagChanged(added: revision)
                done = true
                // Somebody who has put the print down or turned it over meanwhile is left where they are.
                guard presence.here else { return }
                Feedback.swap()
                if let backToCamera {
                    leave()
                    backToCamera()
                } else {
                    say("Close your phone to shoot with it.")
                }
            } catch {
                let words = "Couldn’t put this camera in your bag. Try again."
                if presence.here { say(words) } else { model.storageError = words }
            }
        }
    }

    private func say(_ words: String) {
        note = words
        UIAccessibility.post(notification: .announcement, argument: words)
    }
}
