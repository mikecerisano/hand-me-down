import SwiftUI

/// Which copies of which prints have gone to Photos while the viewer has been open. A copy counts only for as
/// long as the print is still what was saved.
struct SavedCopies: Equatable {
    private var kept: [UUID: [ScrapbookModel.CopyKind: String]] = [:]

    /// Everything that shows in a copy of this kind.
    static func key(_ record: PhotoRecord, as kind: ScrapbookModel.CopyKind) -> String {
        switch kind {
        case .original: "original"
        case .finished: PrintCache.key(record)
        case .paper: "\(PrintCache.key(record)) \(record.finish ?? "") \(record.finishSeed.map { "\($0)" } ?? "own") \(record.showsCaption) \(record.caption ?? "")"
        }
    }

    mutating func add(_ record: PhotoRecord, as kind: ScrapbookModel.CopyKind) {
        kept[record.id, default: [:]][kind] = Self.key(record, as: kind)
    }

    func has(_ record: PhotoRecord, as kind: ScrapbookModel.CopyKind) -> Bool {
        kept[record.id]?[kind] == Self.key(record, as: kind)
    }
}

/// The whole print on its paper as a picture for Photos. Unlike a print that is shared it lies on something,
/// because Photos shows anything see-through on black or white as it likes.
@MainActor enum PaperCopy {
    private static let width: CGFloat = 560

    /// Pixels to a point, so that the picture on the paper keeps its own detail.
    nonisolated static func scale(picture: CGFloat, side: CGFloat) -> CGFloat {
        min(6, max(3, picture / max(1, 560 - side * 2)))
    }

    static func jpeg(of record: PhotoRecord, picture: CGImage) -> Data? {
        let sheet = PrintCard(record: record, image: picture, large: true)
            .frame(width: width)
            .padding(44)
            .background(Color(red: 0.93, green: 0.915, blue: 0.885))
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = scale(picture: CGFloat(picture.width), side: Paper.stock(for: record).side)
        renderer.isOpaque = true
        return renderer.uiImage?.jpegData(compressionQuality: 0.92)
    }
}

/// The other ways to keep or send a photo, behind one small label: SAVE and SHARE each still do the usual thing at once.
struct MoreCopies: View {
    let record: PhotoRecord
    let model: ScrapbookModel
    let saved: SavedCopies
    let save: (ScrapbookModel.CopyKind) -> Void

    var body: some View {
        Menu {
            Section("Save to Photos") {
                item("Print on its paper", saved: "Print on its paper, saved", icon: "photo.on.rectangle.angled", kind: .paper)
                item("Unfiltered photo", saved: "Unfiltered photo, saved", icon: "camera", kind: .original)
            }
            Section("Share") {
                ShareLink(item: IndividualPrint(record: record, printer: model.sharePrinter), preview: SharePreview("Photo")) {
                    Label("Photo without the paper", systemImage: "photo")
                }
            }
        } label: {
            Image(systemName: "chevron.down")
                .modifier(Taped(size: 13, lean: 0.8))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More ways to save and share")
    }

    private func item(_ name: String, saved done: String, icon: String, kind: ScrapbookModel.CopyKind) -> some View {
        let complete = saved.has(record, as: kind)
        return Button(complete ? done : name, systemImage: complete ? "checkmark" : icon) { save(kind) }
            .disabled(complete || model.saving[record.id] != nil)
    }
}
