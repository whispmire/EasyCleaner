import AVKit
import Photos
import SwiftUI

struct VideosView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var selection = Set<String>()
    @State private var preview: PreviewItem?
    @State private var compressItems: CompressItems?
    @State private var deleting = false
    @State private var compressed = CompressedLog.ids

    private var videos: [PHAsset] { store.videos }

    var body: some View {
        Group {
            if videos.isEmpty {
                EmptyStateView(glyph: .videos, title: "Видео нет", text: "В медиатеке не найдено видео.")
            } else {
                List {
                    Section {
                        SectionHeader(glyph: .videos, title: "Сжатие видео", text: "Сначала можно попробовать на 10 секундах, без сохранения.")
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                    Section {
                        ForEach(videos, id: \.localIdentifier) { video in
                            VideoRow(video: video, selected: selection.contains(video.localIdentifier),
                                     size: store.size(of: video),
                                     compressed: compressed.contains(video.localIdentifier)) {
                                toggle(video.localIdentifier)
                            } onPreview: {
                                preview = PreviewItem(asset: video)
                            }
                            .listRowBackground(Theme.card)
                        }
                    } header: {
                        Text(store.sizesReady
                             ? "\(videos.count) видео · \(formatBytes(store.bytes(videos))) · сначала самые большие"
                             : "Считаем размеры…")
                    }
                }
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier("videos")
            }
        }
        .background(Theme.paper.ignoresSafeArea())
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
                              enabled: !selection.isEmpty) {
                        compressItems = CompressItems(assets: videos.filter { selection.contains($0.localIdentifier) })
                    }
                    BarButton(title: "Удалить", subtitle: formatBytes(store.bytes(ids: selection)), filled: false,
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
        .sheet(item: $compressItems) { items in
            CompressView(assets: items.assets)
        }
        .onChange(of: store.revision) { _ in
            selection.formIntersection(videos.map(\.localIdentifier))
            compressed = CompressedLog.ids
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
    let compressed: Bool
    let onTap: () -> Void
    let onPreview: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundColor(selected ? Theme.ink : .secondary)
            Theme.line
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
                    .accessibilityLabel("Смотреть")
                    .padding(2)
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(size > 0 ? formatBytes(size) : "Считаем…").font(.headline)
                Text(verbatim: "\(formatDuration(video.duration)) · \(video.pixelWidth)×\(video.pixelHeight)")
                    .font(.caption).foregroundColor(.secondary)
                if compressed {
                    Text("Сжатая копия").font(.caption2.weight(.semibold)).foregroundColor(Theme.ink)
                }
                if let why = VideoCompressor.skipReason(video) {
                    Text(why).font(.caption2).foregroundColor(Theme.ink)
                }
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
    @State private var deleteOriginals = false
    @State private var trial: Trial?
    @State private var trialRunning = false
    @State private var running = false
    @State private var currentIndex = 0
    @State private var progress = 0.0
    @State private var cancel = CancelFlag()
    @State private var result: String?
    @State private var resultTitle = "Сжатие завершено"

    /// Slow-motion and cinematic clips are left alone.
    private var usable: [PHAsset] { assets.filter { VideoCompressor.skipReason($0) == nil } }
    private var sourceBytes: Int64 { store.bytes(usable) }

    private var estimatedBytes: Int64 {
        usable.reduce(0) {
            $0 + VideoCompressor.estimate(asset: $1, sourceBytes: store.size(of: $1), quality: quality)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                Section {
                    HStack {
                        stat("Сейчас", store.sizesReady ? formatBytes(sourceBytes) : "Считаем…")
                        Image(systemName: "arrow.right").foregroundColor(.secondary)
                        stat("После ≈", store.sizesReady ? formatBytes(estimatedBytes) : "…")
                    }
                    HStack {
                        Text("Экономия ≈")
                        Spacer()
                        Text(formatBytes(sourceBytes - estimatedBytes))
                            .font(.headline)
                            .foregroundStyle(Theme.ink)
                    }
                } header: {
                    Text("\(usable.count) видео")
                } footer: {
                    if usable.count < assets.count {
                        Text("Замедленные и киноэффект не сжимаются: \(assets.count - usable.count).")
                    }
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
                                    Image(systemName: "checkmark").foregroundColor(Theme.ink)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Качество")
                }

                Section {
                    Button { startTrial() } label: { Label("Попробовать на 10 секундах", systemImage: "play.rectangle.on.rectangle") }
                        .disabled(usable.isEmpty)
                } footer: {
                    Text("Сравните оригинал и сжатое. В галерею ничего не сохраняется.")
                }

                Section {
                    Toggle("После сжатия удалить оригиналы", isOn: $deleteOriginals)
                } footer: {
                    Text(store.protectionOn
                         ? "Включена защита галереи: доступна только проба. Отключить защиту можно на главном экране."
                         : "Сжатое видео сохраняется рядом с той же датой, местом и альбомами. Оригиналы удаляются, только если включить переключатель и подтвердить в окне iOS. Видео, которые почти не уменьшаются, пропускаются.")
                }
                }
                .listRowBackground(Theme.card)
            }
            .paperForm()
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
                              enabled: !usable.isEmpty && !running && !store.protectionOn && store.sizesReady) {
                        start()
                    }
                }
            }
            .overlay {
                if running {
                    ProgressOverlay(text: trialRunning ? "Проба, без сохранения" : "Видео \(currentIndex + 1) из \(usable.count)",
                                    progress: progress,
                                    onCancel: { cancel.cancel() })
                }
            }
            .sheet(item: $trial) { TrialView(trial: $0) }
            .alert(resultTitle,
                   isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
                Button("OK") { if resultTitle != "Не получилось" { dismiss() } }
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

    private func startTrial() {
        guard let asset = usable.first else { return }
        let flag = CancelFlag()
        cancel = flag
        running = true
        trialRunning = true
        progress = 0
        Task {
            do {
                let url = try await VideoCompressor.compress(
                    asset: asset, sourceBytes: store.size(of: asset), quality: quality, limit: 10, cancel: flag
                ) { p in Task { @MainActor in progress = p } }
                trial = Trial(url: url, asset: asset)
            } catch is CancellationError {
            } catch {
                resultTitle = "Не получилось"
                result = error.localizedDescription
            }
            running = false
            trialRunning = false
        }
    }

    private func start() {
        resultTitle = "Сжатие завершено"
        let assets = usable
        let flag = CancelFlag()
        cancel = flag
        running = true
        progress = 0
        KeepAwake.begin()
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
            KeepAwake.end()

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

struct Trial: Identifiable {
    let id = UUID()
    let url: URL
    let asset: PHAsset
}

/// Switches between the original and the trial result at the same moment of the video.
private struct TrialView: View {
    let trial: Trial
    @Environment(\.dismiss) private var dismiss
    @State private var showCompressed = true
    @State private var original: AVPlayer?
    @State private var compressed: AVPlayer?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker("", selection: $showCompressed) {
                    Text("Оригинал").tag(false)
                    Text("Сжатое").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                if let player = showCompressed ? compressed : original {
                    VideoPlayer(player: player)
                } else {
                    ProgressView().frame(maxHeight: .infinity)
                }
                Text("Первые 10 секунд. Файл пробы удалится, когда закроете окно.")
                    .font(.caption).foregroundColor(.secondary)
            }
            .padding(.vertical, 12)
            .navigationTitle("Сравнение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
        .task {
            compressed = AVPlayer(url: trial.url)
            compressed?.play()
            if let item = await ImageLoader.shared.playerItem(for: trial.asset) { original = AVPlayer(playerItem: item) }
        }
        .onChange(of: showCompressed) { now in
            let from = now ? original : compressed, to = now ? compressed : original
            from?.pause()
            if let t = from?.currentTime() { to?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) }
            to?.play()
        }
        .onDisappear {
            original?.pause()
            compressed?.pause()
            try? FileManager.default.removeItem(at: trial.url)
        }
    }
}
