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

    var body: some View {
        ZStack {
            Color(red: 0.78, green: 0.64, blue: 0.46).ignoresSafeArea()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    HStack {
                        Text("TIDY").modifier(Taped(tape: .red, size: 17, lean: -1))
                        Spacer()
                        Button("‹ DRAWER") { dismiss() }.buttonStyle(LabelTape(size: 13))
                    }
                    ForEach(moments) { moment in
                        let keeper = keepers[moment.id] ?? moment.keeper
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Pick one to keep").font(.custom("AvenirNext-DemiBold", size: 15))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: -12) {
                                    ForEach(moment.prints, id: \.id) { value in
                                        if let record = model.records.first(where: { $0.id == value.id }) {
                                            Button {
                                                reviewing = true
                                                keepers[moment.id] = value.id
                                            } label: {
                                                printCard(record, kept: value.id == keeper)
                                            }.buttonStyle(.plain)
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
                            Text("Rejects").font(.custom("AvenirNextCondensed-Heavy", size: 22))
                            Text("Tap a print to keep it").font(.custom("AvenirNext-DemiBold", size: 15))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: -12) {
                                    ForEach(rejects, id: \.self) { id in
                                        if let record = model.records.first(where: { $0.id == id }) {
                                            Button {
                                                reviewing = true
                                                rejects.removeAll { $0 == id }
                                                Task { await model.change(id) { $0.tidyKept = true } }
                                            } label: {
                                                printCard(record, kept: false)
                                            }.buttonStyle(.plain)
                                        }
                                    }
                                }.padding(12)
                            }
                            Button("REMOVE ALL") { keeperToSave = nil; pending = rejects; confirming = true }
                                .buttonStyle(LabelTape(tape: .red, size: 13))
                        }
                    }
                }.padding(24)
            }
        }
        .alert("Drawer", isPresented: Binding(get: { model.storageError != nil }, set: { if !$0 { model.storageError = nil } })) {
            Button("OK") { model.storageError = nil; refresh() }
        } message: { Text(model.storageError ?? "") }
        .onAppear { refresh() }
        .onDisappear {
            let chosen = Array(keepers.values)
            Task { for id in chosen { await model.change(id) { $0.tidyKept = true } } }
        }
        .onChange(of: model.tidyMoments.map(\.id) + model.tidyRejects) { _, _ in
            if !reviewing { refresh() }
        }
        .alert(DeleteWords.question(videos: 0, photos: pending.count), isPresented: $confirming) {
            Button(DeleteWords.answer(videos: 0, photos: pending.count), role: .destructive) {
                let ids = pending
                let keeper = keeperToSave
                moments.removeAll { moment in moment.prints.contains { ids.contains($0.id) } }
                rejects.removeAll { ids.contains($0) }
                Task {
                    if let keeper { await model.change(keeper) { $0.tidyKept = true } }
                    await model.deleteFromTidy(ids)
                }
            }
            Button("Cancel", role: .cancel) { }
        }
    }

    private func refresh() {
        moments = model.tidyMoments
        rejects = model.tidyRejects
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
            .accessibilityLabel(kept ? "Keep this print" : "Choose this print")
    }
}
