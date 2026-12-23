import SwiftUI

struct RecentlyDeletedView: View {
    let library: PhotoLibrary
    @State private var items = [DeletedPrint]()
    @State private var picked = Set<UUID>()
    @State private var loaded = false
    @State private var saving = false
    @State private var confirming = false
    @State private var failure: String?
    @State private var renderer = Thumbnailer()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if !loaded {
                ProgressView()
            } else if items.isEmpty {
                ContentUnavailableView("Nothing recently deleted", systemImage: "trash",
                                       description: Text("Deleted photos and videos stay here for 30 days."))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 106, maximum: 170), spacing: 12)], spacing: 16) {
                        ForEach(items) { item in
                            Button {
                                if !picked.insert(item.id).inserted { picked.remove(item.id) }
                            } label: {
                                DeletedTile(item: item, selected: picked.contains(item.id), renderer: renderer)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(picked.contains(item.id) ? .isSelected : [])
                        }
                    }
                    .padding()
                }
                .safeAreaInset(edge: .bottom) {
                    HStack {
                        Button("Recover") { apply(permanently: false) }
                            .buttonStyle(.borderedProminent)
                        Spacer()
                        Button("Delete Permanently", role: .destructive) { confirming = true }
                            .buttonStyle(.bordered)
                    }
                    .disabled(picked.isEmpty)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(.bar)
                }
            }
        }
        .navigationTitle("Recently Deleted")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !items.isEmpty {
                Button(picked.count == items.count ? "Deselect All" : "Select All") {
                    picked = picked.count == items.count ? [] : Set(items.map(\.id))
                }
            }
        }
        .disabled(saving)
        .overlay { if saving { ProgressView() } }
        .alert("Permanently delete \(picked.count) \(picked.count == 1 ? "item" : "items")?", isPresented: $confirming) {
            Button("Delete Permanently", role: .destructive) { apply(permanently: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can’t be undone. HandMeDown also removes these originals from your iCloud backup when backup is on. Apple Photos and separate folder copies are unchanged.")
        }
        .alert("Recently Deleted", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: { Text(failure ?? "") }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await reload()
                guard let first = items.last else { break }
                // One past its time is only still here because the phone's date can't be believed yet.
                let left = first.change.expiry.timeIntervalSinceNow
                do { try await Task.sleep(for: .seconds(left > 0 ? max(1, min(3600, left)) : 3600)) }
                catch { break }
            }
        }
    }

    private func reload() async {
        do {
            items = try await library.recentlyDeleted()
            picked.formIntersection(items.map(\.id))
        } catch {
            failure = "Couldn’t read Recently Deleted. Try again after unlocking your phone."
        }
        loaded = true
    }

    private func apply(permanently: Bool) {
        let changes = items.filter { picked.contains($0.id) }.map(\.change)
        guard !saving, !changes.isEmpty else { return }
        saving = true
        Task {
            defer { saving = false }
            do { try await library.resolveDeleted(changes, permanently: permanently) }
            catch { failure = "Some items couldn’t be changed. Check the remaining selection and try again." }
            await reload()
        }
    }
}

private struct DeletedTile: View {
    let item: DeletedPrint
    let selected: Bool
    let renderer: Thumbnailer
    @State private var thumbnail: CGImage?

    var body: some View {
        let days = item.daysLeft(at: .now)
        VStack(spacing: 5) {
            Color.secondary.opacity(0.12)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let thumbnail {
                        Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
                    } else {
                        Image(systemName: item.record.isVideo ? "film" : "photo")
                    }
                }
                .clipShape(.rect(cornerRadius: 10))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .blue)
                        .background(.black.opacity(0.35), in: Circle())
                        .font(.title2)
                        .padding(6)
                }
                .overlay(alignment: .bottomLeading) {
                    if item.record.isVideo {
                        Image(systemName: "video.fill").foregroundStyle(.white).shadow(radius: 2).padding(6)
                    }
                }
            Text(days == 1 ? "1 day left" : "\(days) days left").font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.record.isVideo ? "Video" : "Photo") from \(item.record.capturedAt.formatted()), \(days) days left")
        .task(id: item.change.time) {
            thumbnail = await renderer.render(record: item.record, originalAt: item.url, longEdge: 320, from: 550)
        }
    }
}
