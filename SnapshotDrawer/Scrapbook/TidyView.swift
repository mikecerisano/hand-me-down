import SwiftUI

/// Prints to look over before anything is removed from the drawer.
struct TidyView: View {
    let model: ScrapbookModel
    @Environment(\.dismiss) private var dismiss
    @State private var keepers: [UUID: UUID] = [:]
    @State private var pending: [UUID] = []
    @State private var keeperToSave: UUID?
    @State private var confirming = false
    @State private var moments: [TidyMoment] = []
    @State private var rejects: [UUID] = []
    @State private var reviewing = false
    @State private var saving = false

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
                        let keeper = keepers[moment.id] ?? moment.keeper
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Pick one to keep").font(.custom("AvenirNext-DemiBold", size: 15))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: -12) {
                                    ForEach(Array(moment.prints.enumerated()), id: \.element.id) { index, value in
                                        if let record = model.records.first(where: { $0.id == value.id }) {
                                            Button {
                                                reviewing = true
                                                keepers[moment.id] = value.id
                                            } label: {
                                                printCard(record, kept: value.id == keeper)
                                            }.buttonStyle(.plain)
                                                .accessibilityLabel("Print \(index + 1) of \(moment.prints.count), \(description(record))")
                                                .accessibilityValue(value.id == keeper ? "Keep" : "")
                                                .accessibilityAddTraits(value.id == keeper ? .isSelected : [])
                                                .accessibilityHint("Choose this print to keep")
                                                .zIndex(value.id == keeper ? 1 : 0)
                                        }
                                    }
                                }.padding(12)
                            }
                            Button("KEEP 1, REMOVE \(moment.prints.count - 1)") {
                                keeperToSave = keeper
                                pending = moment.prints.map(\.id).filter { $0 != keeper }
                                confirming = true
                            }.buttonStyle(LabelTape(tape: .red, size: 13))
                        }
                    }
                    if !rejects.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Dark or blurry?").font(.custom("AvenirNextCondensed-Heavy", size: 22))
                            Text("Tap any print you want to keep.").font(.custom("AvenirNext-DemiBold", size: 15))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: -12) {
                                    ForEach(rejects, id: \.self) { id in
                                        if let record = model.records.first(where: { $0.id == id }) {
                                            Button {
                                                save(removing: [], keeping: id)
                                            } label: {
                                                printCard(record, kept: false)
                                            }.buttonStyle(.plain)
                                                .accessibilityLabel("Keep \(description(record))")
                                                .accessibilityHint("Removes this print from Tidy suggestions")
                                        }
                                    }
                                }.padding(12)
                            }
                            Button("REMOVE \(rejects.count)") { keeperToSave = nil; pending = rejects; confirming = true }
                                .buttonStyle(LabelTape(tape: .red, size: 13))
                        }
                    }
                }.padding(24)
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .alert("Drawer", isPresented: Binding(get: { model.storageError != nil }, set: { if !$0 { model.storageError = nil } })) {
            Button("OK") { model.storageError = nil }
        } message: { Text(model.storageError ?? "") }
        .onAppear { refresh() }
        .onDisappear {
            let chosen = Set(keepers.values)
            if !chosen.isEmpty { Task { await model.resolveTidy(keeping: chosen) } }
        }
        .onChange(of: model.tidyMoments) { if !reviewing { refresh() } }
        .onChange(of: model.tidyRejects) { if !reviewing { refresh() } }
        .alert(DeleteWords.question(videos: 0, photos: pending.count), isPresented: $confirming) {
            Button(DeleteWords.answer(videos: 0, photos: pending.count), role: .destructive) {
                save(removing: pending, keeping: keeperToSave)
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("You can recover these items in Recently Deleted for 30 days.")
        }
    }

    private func save(removing ids: [UUID], keeping keeper: UUID?) {
        guard !saving else { return }
        reviewing = true
        saving = true
        Task {
            defer { saving = false }
            let kept = Set([keeper].compactMap { $0 })
            guard await model.resolveTidy(removing: Set(ids), keeping: kept) else { return }
            let decided = kept.union(ids)
            moments.removeAll { moment in moment.prints.contains { decided.contains($0.id) } }
            rejects.removeAll { decided.contains($0) }
            keepers = keepers.filter { !decided.contains($0.value) }
        }
    }

    private func refresh() {
        moments = model.tidyMoments
        rejects = model.tidyRejects
    }

    private func description(_ record: PhotoRecord) -> String {
        let when = record.capturedAt.formatted(date: .abbreviated, time: .standard)
        return (record.showsCaption ? record.caption : nil).map { "\($0), \(when)" } ?? "photo taken \(when)"
    }

    private func printCard(_ record: PhotoRecord, kept: Bool) -> some View {
        PrintThumbnail(record: record, model: model) { thumbnail in
            PrintCard(record: record, image: thumbnail)
        }
            .frame(width: 110, height: 130)
            .rotationEffect(.degrees(Double(Int(record.id.uuid.0) % 9) - 4))
            .shadow(color: .black.opacity(0.35), radius: 4, y: 3)
            .overlay(alignment: .bottom) {
                if kept { Text("KEEP").modifier(Taped(tape: .green, size: 11, lean: -1)).offset(y: 8) }
            }
    }
}
