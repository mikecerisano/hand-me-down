import SwiftUI

/// Prints to look over before anything is removed from the drawer.
struct TidyView: View {
    let model: ScrapbookModel
    @Environment(\.dismiss) private var dismiss
    /// The prints tapped to lie uppermost in their groups, the latest last. Nothing is decided until a button is pressed.
    @State private var picks: [UUID] = []
    /// The one being looked at among the dark and blurry.
    @State private var reject: UUID?
    @State private var pending: [UUID] = []
    @State private var keeperToSave: UUID?
    @State private var confirming = false
    @State private var saving = false
    /// Straight from the drawer, so nothing is offered here that has since been starred, kept or removed.
    private var moments: [TidyMoment] { model.tidyMoments }
    private var rejects: [UUID] { model.tidyRejects }

    var body: some View {
        ZStack {
            Color(red: 0.78, green: 0.64, blue: 0.46).ignoresSafeArea()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    HStack {
                        Text("TIDY").modifier(Taped(tape: .red, size: 17, lean: -1))
                        Spacer()
                        if saving { ProgressView().accessibilityLabel("Saving choices") }
                        Button("‹ DRAWER") { dismiss() }.buttonStyle(LabelTape(size: 13))
                    }
                    if moments.isEmpty && rejects.isEmpty {
                        Text("All caught up. Nothing else to tidy.")
                            .font(.custom("AvenirNext-DemiBold", size: 16))
                    }
                    ForEach(moments) { moment in
                        let ids = moment.prints.map(\.id)
                        let keeper = TidyPile.keeper(of: moment, picks: picks)
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Pick one to keep, or keep them all").font(.custom("AvenirNext-DemiBold", size: 15))
                            TidyPile(ids: ids, shown: keeper, tag: "KEEP", model: model) { id in
                                picks.removeAll { ids.contains($0) }
                                picks.append(id)
                            }
                            choices {
                                Button("KEEP 1, REMOVE \(ids.count - 1)") {
                                    keeperToSave = keeper
                                    pending = ids.filter { $0 != keeper }
                                    confirming = true
                                }.buttonStyle(LabelTape(tape: .red, size: 13))
                                Button("KEEP ALL") { save(removing: [], keeping: Set(ids)) }
                                    .buttonStyle(LabelTape(tape: .green, size: 13))
                                    .accessibilityHint("Keeps all \(ids.count) and stops suggesting them")
                            }
                        }
                    }
                    if let shown = TidyPile.shown(reject, in: rejects) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Dark or blurry?").font(.custom("AvenirNextCondensed-Heavy", size: 22))
                            Text("Tap a print to see it larger.").font(.custom("AvenirNext-DemiBold", size: 15))
                            TidyPile(ids: rejects, shown: shown, tag: nil, model: model) { id in
                                reject = id
                            }
                            choices {
                                Button("KEEP THIS ONE") { save(removing: [], keeping: [shown]) }
                                    .buttonStyle(LabelTape(tape: .green, size: 13))
                                    .accessibilityHint("Keeps the print you picked and stops suggesting it")
                                if rejects.count > 1 {
                                    Button("KEEP ALL") { save(removing: [], keeping: Set(rejects)) }
                                        .buttonStyle(LabelTape(tape: .green, size: 13))
                                }
                                Button("REMOVE \(rejects.count)") { keeperToSave = nil; pending = rejects; confirming = true }
                                    .buttonStyle(LabelTape(tape: .red, size: 13))
                            }
                        }
                    }
                }.padding(24)
            }
            // The last group can always be scrolled clear of it.
            .safeAreaInset(edge: .bottom, spacing: 0) { PutBackTape(model: model).padding(.bottom, 14) }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .alert("That didn’t work", isPresented: Binding(get: { model.storageError != nil }, set: { if !$0 { model.storageError = nil } })) {
            Button("OK") { model.storageError = nil }
        } message: { Text(model.storageError ?? "") }
        .alert(DeleteWords.question(videos: 0, photos: pending.count), isPresented: $confirming) {
            Button(DeleteWords.answer(videos: 0, photos: pending.count), role: .destructive) {
                save(removing: pending, keeping: Set([keeperToSave].compactMap { $0 }))
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(DeleteWords.recovery(count: pending.count))
        }
    }

    /// Side by side where there is room, one under another where there is not.
    private func choices<Labels: View>(@ViewBuilder _ labels: () -> Labels) -> some View {
        let buttons = labels()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { buttons }
            VStack(alignment: .leading, spacing: 0) { buttons }
        }
    }

    private func save(removing ids: [UUID], keeping kept: Set<UUID>) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            await model.resolveTidy(removing: Set(ids), keeping: kept)
        }
    }
}

/// A pile of prints to choose from: the one on top large enough to judge, and all of them in a row beneath.
struct TidyPile: View {
    let ids: [UUID]
    let shown: UUID
    /// What is stuck to the one on top, when being on top means it is kept.
    let tag: String?
    let model: ScrapbookModel
    var pick: (UUID) -> Void
    @Environment(\.verticalSizeClass) private var heightClass

    /// The print on top: the one picked, for as long as it is still in the pile.
    static func shown(_ picked: UUID?, in ids: [UUID]) -> UUID? {
        if let picked, ids.contains(picked) { return picked }
        return ids.first
    }

    /// The one a group would keep: the one last picked in it, or else the best of those still there.
    static func keeper(of moment: TidyMoment, picks: [UUID]) -> UUID {
        picks.last { pick in moment.prints.contains { $0.id == pick } } ?? moment.keeper
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let record = record(shown) {
                PrintThumbnail(record: record, model: model) { thumbnail in
                    PrintCard(record: record, image: model.large[record.id]?.image ?? thumbnail)
                }
                .id(record.id)
                .frame(maxWidth: 440)
                .frame(height: heightClass == .compact ? 220 : 310)
                .frame(maxWidth: .infinity)
                // Sharpness can only be judged on the big picture.
                .task(id: record.id) { await model.loadLarge(for: record) }
                // The row says which one this is, and VoiceOver gains nothing from its being bigger.
                .accessibilityHidden(true)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: -8) {
                    ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                        if let record = record(id) {
                            Button { pick(id) } label: { small(record, chosen: id == shown) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Print \(index + 1) of \(ids.count), \(description(record))" + (tag == nil ? fault(id) : ""))
                                .accessibilityValue(id == shown && tag != nil ? "Keep" : "")
                                .accessibilityAddTraits(id == shown ? .isSelected : [])
                                .accessibilityHint(tag == nil ? "Shows this print larger" : "Shows this print larger and makes it the one to keep. Nothing is removed yet.")
                                .zIndex(id == shown ? 1 : 0)
                        }
                    }
                }.padding(12)
            }
        }
    }

    private func record(_ id: UUID) -> PhotoRecord? { model.records.first { $0.id == id } }

    /// The reason can only be seen, so it is said as well.
    private func fault(_ id: UUID) -> String { model.tidyFaults[id].map { ", " + $0.rawValue } ?? "" }

    private func description(_ record: PhotoRecord) -> String {
        let when = record.capturedAt.formatted(date: .abbreviated, time: .standard)
        return (record.showsCaption ? record.caption : nil).map { "\($0), \(when)" } ?? "photo taken \(when)"
    }

    private func small(_ record: PhotoRecord, chosen: Bool) -> some View {
        PrintThumbnail(record: record, model: model, longest: 112) { thumbnail in
            PrintCard(record: record, image: thumbnail)
        }
        .frame(width: 96, height: 112)
        .rotationEffect(.degrees(Double(Int(record.id.uuid.0) % 9) - 4))
        .shadow(color: .black.opacity(0.35), radius: 4, y: 3)
        .offset(y: chosen ? -5 : 0)
        .overlay(alignment: .bottom) {
            if chosen {
                Group {
                    if let tag { Text(tag).modifier(Taped(tape: .green, size: 11, lean: -1)) }
                    else { Capsule().fill(LabelTape.Tape.green.color).frame(width: 40, height: 5) }
                }
                .offset(y: 8)
            }
        }
        .contentShape(Rectangle())
    }
}
