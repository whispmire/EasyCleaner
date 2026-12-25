import Photos
import SwiftUI

private let gridColumns = [GridItem(.adaptive(minimum: 105), spacing: 4)]

/// Generic selectable grid (used for screenshots).
struct AssetGridView: View {
    let title: String
    let emptyText: String

    @EnvironmentObject private var store: LibraryStore
    @State private var selection = Set<String>()
    @State private var preview: PreviewItem?
    @State private var deleting = false

    private var assets: [PHAsset] { store.screenshots }

    var body: some View {
        Group {
            if assets.isEmpty {
                EmptyStateView(glyph: .screenshots, title: "Пусто", text: emptyText)
            } else {
                ScrollView {
                    SectionHeader(glyph: .screenshots, title: "\(assets.count) \(plural(assets.count, "скриншот", "скриншота", "скриншотов"))",
                                text: "Старые чеки, карты и переписки. Отметьте ненужные.")
                        .padding(12)
                    LazyVGrid(columns: gridColumns, spacing: 4) {
                        ForEach(assets, id: \.localIdentifier) { asset in
                            let id = asset.localIdentifier
                            SelectableThumb(asset: asset, selected: selection.contains(id),
                                            onTap: { toggle(id) },
                                            onPreview: { preview = PreviewItem(asset: asset) })
                            .aspectRatio(1, contentMode: .fit)
                        }
                    }
                    .padding(4)
                }
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(selection.count == assets.count && !assets.isEmpty ? "Снять все" : "Выбрать все") {
                    if selection.count == assets.count {
                        selection.removeAll()
                    } else {
                        selection = Set(assets.map(\.localIdentifier))
                    }
                }
                .disabled(assets.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !assets.isEmpty {
                BottomBar {
                    BarButton(title: "Удалить \(selection.count)",
                              subtitle: formatBytes(store.bytes(ids: selection)),
                              enabled: !selection.isEmpty, busy: deleting) {
                        let chosen = assets.filter { selection.contains($0.localIdentifier) }
                        deleting = true
                        Task {
                            if await store.delete(chosen) { selection.removeAll() }
                            deleting = false
                        }
                    }
                }
            }
        }
        .sheet(item: $preview) { AssetPreview(asset: $0.asset) }
        .onChange(of: store.revision) { _ in selection.formIntersection(assets.map(\.localIdentifier)) }
    }

    private func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }
}

/// Live Photos: convert to still photos (drops the video part) or delete.
struct LivePhotosView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var selection = Set<String>()
    @State private var preview: PreviewItem?
    @State private var working = false
    @State private var progressText = ""
    @State private var resultText: String?
    @State private var confirmConvert = false
    @State private var deleting = false
    @State private var cancel = CancelFlag()

    private var assets: [PHAsset] { store.livePhotos }

    private var selectedPairedBytes: Int64 {
        selection.reduce(0) { $0 + (store.pairedVideoSizes[$1] ?? 0) }
    }

    var body: some View {
        Group {
            if assets.isEmpty {
                EmptyStateView(glyph: .live, title: "Live Photo нет",
                               text: "Здесь появятся Live Photo — их можно превратить в обычные фото и сэкономить место.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(glyph: .live, title: "Live Photo в обычное фото",
                                    text: "Видеочасть удаляется. Дата, место, альбомы и «Избранное» сохранятся.")
                            .padding(8)
                        LazyVGrid(columns: gridColumns, spacing: 4) {
                            ForEach(assets, id: \.localIdentifier) { asset in
                                let id = asset.localIdentifier
                                SelectableThumb(asset: asset, selected: selection.contains(id),
                                                caption: formatBytes(store.pairedVideoSizes[id] ?? 0),
                                                onTap: {
                                                    if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
                                                },
                                                onPreview: { preview = PreviewItem(asset: asset) })
                                .aspectRatio(1, contentMode: .fit)
                            }
                        }
                    }
                    .padding(4)
                }
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle("Live Photos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(selection.count == assets.count && !assets.isEmpty ? "Снять все" : "Выбрать все") {
                    if selection.count == assets.count {
                        selection.removeAll()
                    } else {
                        selection = Set(assets.map(\.localIdentifier))
                    }
                }
                .disabled(assets.isEmpty || working)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !assets.isEmpty {
                BottomBar {
                    BarButton(title: "В фото", subtitle: "−\(formatBytes(selectedPairedBytes))",
                              enabled: !selection.isEmpty, busy: working) {
                        if store.protectionOn { store.showLockedAlert = true } else { confirmConvert = true }
                    }
                    BarButton(title: "Удалить", subtitle: formatBytes(store.bytes(ids: selection)), filled: false,
                              enabled: !selection.isEmpty, busy: deleting) {
                        let chosen = assets.filter { selection.contains($0.localIdentifier) }
                        deleting = true
                        Task {
                            if await store.delete(chosen) { selection.removeAll() }
                            deleting = false
                        }
                    }
                    .disabled(working)
                }
            }
        }
        .overlay {
            if working {
                ProgressOverlay(text: progressText, onCancel: { cancel.cancel() })
            }
        }
        .confirmationDialog("Превратить \(selection.count) Live Photo в обычные фото?", isPresented: $confirmConvert,
                            titleVisibility: .visible) {
            Button("Превратить") { convert() }
        } message: {
            Text("Сначала сохранятся обычные копии. Потом iOS отдельно спросит, удалять ли оригиналы.")
        }
        .alert("Готово", isPresented: Binding(get: { resultText != nil }, set: { if !$0 { resultText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(resultText ?? "")
        }
        .sheet(item: $preview) { AssetPreview(asset: $0.asset) }
        .navigationBarBackButtonHidden(working)
        .onChange(of: store.revision) { _ in
            if !working { selection.formIntersection(assets.map(\.localIdentifier)) }
        }
    }

    private func convert() {
        let chosen = assets.filter { selection.contains($0.localIdentifier) }
        guard !chosen.isEmpty else { return }
        let flag = CancelFlag()
        cancel = flag
        working = true
        KeepAwake.begin()
        Task {
            var converted: [PHAsset] = []
            var failed = 0
            var lastError = ""
            for (i, asset) in chosen.enumerated() {
                if flag.isCancelled { break }
                progressText = "Конвертация \(i + 1) из \(chosen.count)…"
                do {
                    try await LivePhotoConverter.convertToStill(asset)
                    converted.append(asset)
                } catch {
                    failed += 1
                    lastError = error.localizedDescription
                }
            }
            progressText = "Удаление оригиналов…"
            var deleted = false
            if !converted.isEmpty {
                deleted = await store.delete(converted)
            }
            await store.reload()
            selection.removeAll()
            working = false
            KeepAwake.end()
            var text = "Сконвертировано: \(converted.count)."
            if failed > 0 { text += " Ошибок: \(failed). \(lastError)" }
            if flag.isCancelled { text += " Остановлено." }
            if !converted.isEmpty && !deleted {
                text += " Оригиналы не удалены — в медиатеке теперь есть и Live Photo, и обычные копии."
            }
            resultText = text
        }
    }
}

struct ProgressOverlay: View {
    let text: String
    var progress: Double?
    var onCancel: (() -> Void)?

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 16) {
                if let progress {
                    ProgressView(value: progress).tint(Theme.ink).frame(width: 200)
                    Text("\(Int(progress * 100))%").font(.title2.bold().monospacedDigit())
                } else {
                    ProgressView().scaleEffect(1.4)
                }
                Text(text).font(.subheadline).multilineTextAlignment(.center)
                Text("Не сворачивайте приложение").font(.caption).foregroundColor(.secondary)
                if let onCancel {
                    Button("Отмена", role: .cancel, action: onCancel)
                        .buttonStyle(.bordered)
                }
            }
            .padding(28)
            .background(RoundedRectangle(cornerRadius: 24).fill(Theme.paper))
            .padding(40)
        }
    }
}
