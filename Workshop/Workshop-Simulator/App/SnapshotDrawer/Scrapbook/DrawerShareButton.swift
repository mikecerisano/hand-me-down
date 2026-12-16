import SwiftUI

/// The drawer's hold menu and the viewer both share the same print, or the actual movie.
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

struct DrawerShareButton: View {
    let records: [PhotoRecord]
    let printer: PhotoStripPrinter
    @State private var choice: ShareChoice?

    private struct ShareChoice: Identifiable {
        let id = UUID()
        let records: [PhotoRecord]
    }

    var body: some View {
        Group {
            if records.count >= 2 && records.allSatisfy({ !$0.isVideo }) {
                Button("SHARE") { choice = ShareChoice(records: records) }
            } else if !records.isEmpty {
                Self.separate(records, printer: printer, title: "SHARE")
            }
        }
        .buttonStyle(LabelTape(tape: .blue, size: 13, lean: -0.8))
        .accessibilityLabel("Share selection")
        .sheet(item: $choice) { choice in
            PhotoStripSheet(records: choice.records, printer: printer)
        }
    }

    fileprivate static func separate(_ records: [PhotoRecord], printer: PhotoStripPrinter, title: String) -> some View {
        ShareLink(items: records.map { IndividualPrint(record: $0, printer: printer) },
                  preview: { SharePreview($0.record.isVideo ? "Video" : "Photo") }) { Text(title) }
    }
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

    var body: some View {
        ZStack {
            Desk().ignoresSafeArea()
            VStack(spacing: 8) {
                if !printing {
                    Spacer()
                    Text("Share \(records.count) photos").font(.custom("AvenirNextCondensed-Heavy", size: 26))
                    DrawerShareButton.separate(records, printer: printer, title: "SHARE SEPARATELY")
                        .buttonStyle(LabelTape(tape: .blue, size: 16))
                        .accessibilityLabel("Share photos separately")
                        .frame(minHeight: 44)
                    Button(groups.count == 1 ? "MAKE PHOTO STRIP" : "MAKE \(groups.count) PHOTO STRIPS") { printing = true; attempt += 1 }
                        .buttonStyle(LabelTape(tape: .green, size: 16))
                        .accessibilityLabel("Make photo strip")
                        .frame(minHeight: 44)
                    Spacer()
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
        }
        .presentationDetents(printing ? [.large] : [.height(250)])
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
