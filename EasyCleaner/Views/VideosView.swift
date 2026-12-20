import Photos
import SwiftUI

struct VideosView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var selection = Set<String>()
    @State private var preview: PreviewItem?
    @State private var compressItems: CompressItems?
    @State private var deleting = false

    private var videos: [PHAsset] { store.videos }

    var body: some View {
        Group {
            if videos.isEmpty {
                EmptyStateView(icon: "film", title: "Видео нет", text: "В медиатеке не найдено видео.")
            } else {
                List {
                    Section {
                        ForEach(videos, id: \.localIdentifier) { video in
                            VideoRow(video: video, selected: selection.contains(video.localIdentifier),
                                     size: store.size(of: video)) {
                                toggle(video.localIdentifier)
                            } onPreview: {
                                preview = PreviewItem(asset: video)
                            }
                            .listRowBackground(Color.white.opacity(0.04))
                        }
                    } header: {
                        Text(store.sizesReady
                             ? "\(videos.count) видео · \(formatBytes(store.bytes(videos))) · сначала самые большие"
                             : "Считаем размеры…")
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Видео")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !selection.isEmpty {
                    Button("Снять") { selection.removeAll() }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !videos.isEmpty {
                BottomBar {
                    BarButton(title: "Сжать \(selection.count)",
                              subtitle: selection.isEmpty ? "выберите видео" : formatBytes(store.bytes(ids: selection)),
                              color: Theme.accent, enabled: !selection.isEmpty) {
                        compressItems = CompressItems(assets: videos.filter { selection.contains($0.localIdentifier) })
                    }
                    BarButton(title: "Удалить", subtitle: formatBytes(store.bytes(ids: selection)),
                              enabled: !selection.isEmpty, busy: deleting) {
                        let chosen = videos.filter { selection.contains($0.localIdentifier) }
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
        .sheet(item: $compressItems, onDismiss: {
            let valid = Set(videos.map(\.localIdentifier))
            selection.formIntersection(valid)
        }) { items in
            CompressView(assets: items.assets)
        }
    }

    private func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }
}

struct CompressItems: Identifiable {
    let id = UUID()
    let assets: [PHAsset]
}

private struct VideoRow: View {
    let video: PHAsset
    let selected: Bool
    let size: Int64
    let onTap: () -> Void
    let onPreview: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundColor(selected ? Theme.accent : .secondary)
            Color.white.opacity(0.06)
                .overlay(AssetImageView(asset: video, pixelSide: 200))
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .bottomTrailing) {
                    Button(action: onPreview) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.white, Color.black.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .padding(2)
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(formatBytes(size)).font(.headline)
                Text("\(formatDuration(video.duration)) · \(video.pixelWidth)×\(video.pixelHeight)")
                    .font(.caption).foregroundColor(.secondary)
                if let d = video.creationDate {
                    Text(d.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

struct CompressView: View {
    let assets: [PHAsset]

    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var quality: CompressionQuality = .high
    @State private var deleteOriginals = true
    @State private var running = false
    @State private var currentIndex = 0
    @State private var progress = 0.0
    @State private var cancel = CancelFlag()
    @State private var result: String?

    private var sourceBytes: Int64 { store.bytes(assets) }

    private var estimatedBytes: Int64 {
        assets.reduce(0) {
            $0 + VideoCompressor.estimate(asset: $1, sourceBytes: store.size(of: $1), quality: quality)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        stat("Сейчас", formatBytes(sourceBytes))
                        Image(systemName: "arrow.right").foregroundColor(.secondary)
                        stat("После ≈", formatBytes(estimatedBytes))
                    }
                    HStack {
                        Text("Экономия ≈")
                        Spacer()
                        Text(formatBytes(sourceBytes - estimatedBytes))
                            .font(.headline)
                            .foregroundStyle(Theme.brand)
                    }
                } header: {
                    Text("\(assets.count) видео")
                }

                Section {
                    ForEach(CompressionQuality.allCases) { q in
                        Button { quality = q } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(q.title).foregroundColor(.primary)
                                    Text(q.detail).font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                if quality == q {
                                    Image(systemName: "checkmark").foregroundColor(Theme.accent)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Качество")
                }

                Section {
                    Toggle("Удалить оригиналы", isOn: $deleteOriginals)
                } footer: {
                    Text("Сжатое видео сохраняется в медиатеку с той же датой и геопозицией. Оригиналы удаляются только после вашего подтверждения и попадают в «Недавно удалённые». Видео, которые почти не уменьшаются, пропускаются.")
                }
            }
            .navigationTitle("Сжатие видео")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }.disabled(running)
                }
            }
            .safeAreaInset(edge: .bottom) {
                BottomBar {
                    BarButton(title: "Сжать", subtitle: "≈ −\(formatBytes(sourceBytes - estimatedBytes))",
                              color: Theme.accent, enabled: !assets.isEmpty && !running) {
                        start()
                    }
                }
            }
            .overlay {
                if running {
                    ProgressOverlay(text: "Видео \(currentIndex + 1) из \(assets.count)",
                                    progress: progress,
                                    onCancel: { cancel.cancel() })
                }
            }
            .alert("Сжатие завершено",
                   isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
                Button("OK") { dismiss() }
            } message: {
                Text(result ?? "")
            }
        }
        .interactiveDismissDisabled(running)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(value).font(.title3.bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func start() {
        let flag = CancelFlag()
        cancel = flag
        running = true
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        let chosenQuality = quality
        let shouldDelete = deleteOriginals

        Task {
            var done: [PHAsset] = []
            var saved: Int64 = 0
            var failed = 0
            var skipped = 0
            var lastError: String?

            for (i, asset) in assets.enumerated() {
                if flag.isCancelled { break }
                currentIndex = i
                progress = 0
                let source = store.size(of: asset)
                do {
                    let url = try await VideoCompressor.compress(
                        asset: asset, sourceBytes: source, quality: chosenQuality, cancel: flag
                    ) { p in
                        Task { @MainActor in
                            if currentIndex == i { progress = p }
                        }
                    }
                    let newSize = VideoCompressor.fileSize(url)
                    if source > 0 && newSize >= Int64(Double(source) * 0.92) {
                        try? FileManager.default.removeItem(at: url)
                        skipped += 1
                        continue
                    }
                    try await VideoCompressor.saveToLibrary(url: url, original: asset)
                    saved += max(0, source - newSize)
                    done.append(asset)
                } catch is CancellationError {
                    break
                } catch {
                    failed += 1
                    lastError = error.localizedDescription
                }
            }

            var deleted = false
            if shouldDelete && !done.isEmpty {
                deleted = await store.delete(done)
            }
            await store.reload()
            running = false
            UIApplication.shared.isIdleTimerDisabled = false

            var lines = ["Сжато: \(done.count) из \(assets.count)."]
            if !done.isEmpty {
                lines.append(deleted || !shouldDelete
                             ? "Экономия ≈ \(formatBytes(saved))."
                             : "Оригиналы не удалены — экономии пока нет.")
            }
            if skipped > 0 { lines.append("Пропущено (уже оптимальны): \(skipped).") }
            if failed > 0 { lines.append("Ошибок: \(failed). \(lastError ?? "")") }
            if flag.isCancelled { lines.append("Остановлено.") }
            result = lines.joined(separator: "\n")
        }
    }
}
