import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// SHARE in the viewer: the print in hand on its paper, or the actual movie.
struct SinglePrintShareButton: View {
    let record: PhotoRecord
    let model: ScrapbookModel

    var body: some View {
        if record.isVideo {
            ShareLink(item: IndividualPrint(record: record, printer: model.sharePrinter),
                      preview: SharePreview("Video")) { Text("SHARE") }
                .accessibilityLabel("Share video")
        } else if let image = model.shareImage(for: record) {
            let picture = Image(decorative: image, scale: 1)
            ShareLink(item: PrintOnPaper(record: record, image: image),
                      preview: SharePreview("A print from the drawer", image: picture)) { Text("SHARE") }
                .accessibilityLabel("Share print")
        } else {
            Button("SHARE") {}
                .disabled(true).opacity(0.55)
                .accessibilityLabel("Share print").accessibilityValue("Full-size print unavailable")
        }
    }
}

/// One picked print goes out on its own paper, caption and all, just as it does from the print in hand. It is
/// developed only when somewhere asks for it, so SHARE never has to wait for the big picture.
struct PickedPrint: Transferable {
    let record: PhotoRecord
    let printer: PhotoStripPrinter

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .heic) { item in try await item.onPaper().small() }
            .suggestedFileName { "HandMeDown-\($0.record.id.uuidString.prefix(8)).heic" }
        DataRepresentation(exportedContentType: .png) { item in try await item.lossless() }
            .suggestedFileName { "HandMeDown-\($0.record.id.uuidString.prefix(8)).png" }
    }

    func onPaper() async throws -> PrintOnPaper {
        let url = await printer.library.originalURL(for: record)
        guard let image = await Thumbnailer().render(record: record, originalAt: url, longEdge: 1800) else {
            throw RenderError.renderFailed
        }
        return PrintOnPaper(record: record, image: image)
    }

    /// Fails when the paper cannot be drawn. An empty picture would be sent as if nothing were wrong.
    private func lossless() async throws -> Data {
        let data = try await onPaper().png()
        guard !data.isEmpty else { throw RenderError.renderFailed }
        return data
    }

    /// Whether there is a picture to send at all. Looking costs nothing; developing it waits until it is asked for.
    func hasOriginal() async -> Bool {
        let url = await printer.library.originalURL(for: record)
        return FileManager.default.fileExists(atPath: url.path)
    }
}

/// SHARE for whatever is held or picked. The caller says how it looks and how it is spoken.
struct DrawerShareButton<Face: View>: View {
    let records: [PhotoRecord]
    let printer: PhotoStripPrinter
    @ViewBuilder let face: () -> Face
    @State private var choice: ShareChoice?
    /// The small picture of a single print, to show at the top of the share sheet which one is going.
    @State private var glimpse: (key: String, image: CGImage)?
    /// A single print whose original is not here, so there is nothing to send.
    @State private var missing: UUID?

    private var single: PhotoRecord? { records.count == 1 ? records.first.flatMap { $0.isVideo ? nil : $0 } : nil }

    private struct ShareChoice: Identifiable {
        let id = UUID()
        let records: [PhotoRecord]
    }

    var body: some View {
        Group {
            if records.count >= 2 && records.allSatisfy({ !$0.isVideo }) {
                Button { choice = ShareChoice(records: records) } label: { face() }
            } else if let single, single.id == missing {
                Button {} label: { face() }
                    .disabled(true).opacity(0.5)
                    .accessibilityValue("Full-size print unavailable")
            } else if let single {
                let print = PickedPrint(record: single, printer: printer)
                if let glimpse, glimpse.key == PrintCache.key(single) {
                    ShareLink(item: print, preview: SharePreview("A print from the drawer", image: Image(decorative: glimpse.image, scale: 1))) { face() }
                } else {
                    ShareLink(item: print, preview: SharePreview("A print from the drawer")) { face() }
                }
            } else if !records.isEmpty {
                separateLink(records, printer: printer) { face() }
            } else {
                Button {} label: { face() }.disabled(true)
            }
        }
        .task(id: single.map { PrintCache.key($0) }) {
            guard let single else { glimpse = nil; missing = nil; return }
            let here = await PickedPrint(record: single, printer: printer).hasOriginal()
            guard !Task.isCancelled else { return }
            missing = here ? nil : single.id
            var image = await PrintCache.find(single)
            if image == nil { image = await PrintCache.earlier(single) }
            guard !Task.isCancelled else { return }
            glimpse = image.map { (PrintCache.key(single), $0) }
        }
        .sheet(item: $choice) { choice in
            // The tray's own way of being pressed stays on the tray.
            PhotoStripSheet(records: choice.records, printer: printer).buttonStyle(.automatic)
        }
    }
}

private func separateLink(_ records: [PhotoRecord], printer: PhotoStripPrinter, @ViewBuilder label: () -> some View) -> some View {
    ShareLink(items: records.map { IndividualPrint(record: $0, printer: printer) },
              preview: { SharePreview($0.record.isVideo ? "Video" : "Photo") }) { label() }
}

private struct PhotoStripSheet: View {
    let records: [PhotoRecord]
    let printer: PhotoStripPrinter
    private let groups: [PhotoStripSelection]

    init(records: [PhotoRecord], printer: PhotoStripPrinter) {
        self.records = records
        self.printer = printer
        groups = PhotoStripSelection.group(records)
    }
    @State private var printing = false
    @State private var page = 0
    @Environment(\.dismiss) private var dismiss
    @State private var strip: PhotoStrip?
    @State private var failed = false
    @State private var attempt = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder private var choices: some View {
        Text("Share \(records.count) photos").font(.custom("AvenirNextCondensed-Heavy", size: 26))
            .multilineTextAlignment(.center)
        separateLink(records, printer: printer) { Text("SHARE SEPARATELY") }
            .buttonStyle(LabelTape(tape: .blue, size: 16))
            .accessibilityLabel("Share photos separately")
            .frame(minHeight: 44)
        Button(groups.count == 1 ? "MAKE PHOTO STRIP" : "MAKE \(groups.count) PHOTO STRIPS") { printing = true; attempt += 1 }
            .buttonStyle(LabelTape(tape: .green, size: 16))
            .accessibilityLabel("Make photo strip")
            .frame(minHeight: 44)
    }

    var body: some View {
        ZStack {
            Desk().ignoresSafeArea()
            VStack(spacing: 8) {
                if !printing {
                    // With large text they may be taller than the sheet.
                    ViewThatFits(in: .vertical) {
                        VStack(spacing: 8) { choices }
                        ScrollView { VStack(spacing: 8) { choices }.frame(maxWidth: .infinity) }
                    }
                    .frame(maxHeight: .infinity)
                } else if let strip {
                    BoothTray(strip: strip, count: groups[page].prints.count)
                        .id(groups[page].id)
                } else if failed {
                    Spacer()
                    Text("Couldn’t print the strip.").font(.headline)
                    Button("TRY AGAIN") { attempt += 1 }.buttonStyle(LabelTape())
                    Spacer()
                } else {
                    Spacer()
                    ProgressView("Printing strip…")
                    Spacer()
                }
                if printing, groups.count > 1 {
                    HStack(spacing: 4) {
                        Button { changePage(-1) } label: {
                            Image(systemName: "chevron.left").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Previous strip").disabled(page == 0)
                        Text("Strip \(page + 1) of \(groups.count)").monospacedDigit()
                        Button { changePage(1) } label: {
                            Image(systemName: "chevron.right").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Next strip").disabled(page == groups.count - 1)
                    }
                }
                HStack(spacing: 20) {
                    Button("DONE") { dismiss() }.buttonStyle(LabelTape(size: 15))
                    if let strip {
                        let items = groups.map { StripItem(selection: $0, printer: printer, prepared: $0.id == groups[page].id ? strip.jpeg : nil) }
                        ShareLink(items: items, preview: { _ in SharePreview("Photo strip") }) {
                            Text(groups.count == 1 ? "SHARE STRIP" : "SHARE STRIPS")
                        }
                        .buttonStyle(LabelTape(tape: .blue, size: 15))
                        .accessibilityLabel("Share photo strip")
                    }
                }.frame(minHeight: 44)
            }
            .padding(16)
            // Any larger and the longest label is wider than a phone.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .presentationDetents(printing ? [.large] : typeSize.isAccessibilitySize ? [.medium, .large] : [.height(250)])
        .preferredColorScheme(.light)
        .task(id: attempt) {
            guard printing else { return }
            failed = false
            do {
                let result = try await printer.make(groups[page])
                try Task.checkCancellation()
                strip = result
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func changePage(_ offset: Int) {
        strip = nil
        page += offset
        attempt += 1
    }
}

/// The booth feeds the same print that goes into the share sheet.
private struct BoothTray: View {
    let strip: PhotoStrip
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fed = false
    @State private var enlarged = false

    private var pin: some View {
        Circle().fill(Color(white: 0.5)).frame(width: 5, height: 5)
            .overlay { Rectangle().fill(Color(white: 0.27)).frame(width: 3.5, height: 0.8).rotationEffect(.degrees(-28)) }
    }

    var body: some View {
        GeometryReader { space in
            let ratio = CGFloat(strip.preview.width) / CGFloat(strip.preview.height)
            let fitted = max(1, min(space.size.width - 32, (space.size.height - 32) * ratio))
            let width = enlarged ? max(fitted * 1.5, min(420, space.size.width)) : fitted
            let height = width / ratio
            ScrollView(enlarged ? [.horizontal, .vertical] : .vertical) {
                Button {
                    enlarged.toggle()
                } label: {
                    Image(decorative: strip.preview, scale: 1)
                        .resizable().frame(width: width, height: height)
                        .shadow(color: .black.opacity(0.4), radius: 4, y: 3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Photo strip, \(count) pictures")
                .accessibilityValue(enlarged ? "Enlarged" : "Whole strip")
                .accessibilityHint(enlarged ? "Show the whole strip" : "Enlarge the strip")
                .offset(y: fed ? 0 : -height)
                .padding(.top, 21).padding(.bottom, 8)
                .frame(minWidth: space.size.width)
                .overlay(alignment: .top) {
                    HStack(spacing: 4) {
                        pin
                        Capsule().fill(Color(white: 0.09))
                            .frame(width: width + 2, height: 5)
                            .shadow(color: .white.opacity(0.8), radius: 0.5, y: 1)
                        pin
                    }
                    .padding(.horizontal, 5)
                    .frame(height: 22)
                    .background(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.94), Color(white: 0.56)],
                                               startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 4))
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 2)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .scrollIndicators(.hidden)
        }
        .task {
            guard !fed else { return }
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(60)) }
            guard !Task.isCancelled else { return }
            Feedback.feedOut()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.8)) { fed = true }
        }
    }
}
