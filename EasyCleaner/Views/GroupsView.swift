import Photos
import SwiftUI

/// Duplicates / similar photos, grouped; the best shot of each group is kept by default.
struct GroupsView: View {
    let duplicates: Bool
    @EnvironmentObject private var store: LibraryStore
    @State private var selection = Set<String>()
    @State private var didInit = false
    @State private var preview: PreviewItem?
    @State private var deleting = false

    private var groups: [AssetGroup] { duplicates ? store.duplicateGroups : store.similarGroups }

    var body: some View {
        Group {
            if store.scanState != .done && groups.isEmpty {
                EmptyStateView(icon: "sparkles", title: "Сначала сканирование",
                               text: "Вернитесь на главный экран и запустите сканирование.")
            } else if groups.isEmpty {
                EmptyStateView(icon: "checkmark.seal.fill", title: "Всё чисто",
                               text: duplicates ? "Дубликатов не найдено." : "Похожих фото не найдено.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        summary
                        ForEach(groups) { group in
                            GroupCard(group: group, selection: $selection) { preview = PreviewItem(asset: $0) }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(duplicates ? "Дубликаты" : "Похожие фото")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button("Выбрать все лишние") { selectRecommended() }
                    Button("Снять выделение") { selection.removeAll() }
                } label: {
                    Image(systemName: "checklist")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !groups.isEmpty {
                BottomBar {
                    BarButton(title: "Удалить \(selection.count)",
                              subtitle: formatBytes(store.bytes(ids: selection)),
                              enabled: !selection.isEmpty, busy: deleting) {
                        deleteSelected()
                    }
                }
            }
        }
        .sheet(item: $preview) { AssetPreview(asset: $0.asset) }
        .onAppear { initSelectionIfNeeded() }
        .onChange(of: groups.count) { _ in
            if !didInit {
                initSelectionIfNeeded()
            } else {
                let valid = Set(groups.flatMap { $0.assets.map(\.localIdentifier) })
                selection.formIntersection(valid)
            }
        }
    }

    private var summary: some View {
        let extras = store.extras(groups)
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(groups.count) \(plural(groups.count, "группа", "группы", "групп"))")
                    .font(.headline)
                Text("Лишних: \(extras.count) · \(formatBytes(store.bytes(extras)))")
                    .font(.subheadline).foregroundColor(.secondary)
            }
            Spacer()
            Image(systemName: duplicates ? "square.on.square.fill" : "photo.stack.fill")
                .font(.title)
                .foregroundStyle(Theme.brand)
        }
        .padding(16)
        .card()
    }

    /// Preselect the extras once groups are available (the scan may finish after the screen opens).
    private func initSelectionIfNeeded() {
        guard !didInit, !groups.isEmpty else { return }
        selectRecommended()
        didInit = true
    }

    private func selectRecommended() {
        selection = Set(store.extras(groups).map(\.localIdentifier))
    }

    private func deleteSelected() {
        let assets = groups.flatMap(\.assets).filter { selection.contains($0.localIdentifier) }
        deleting = true
        Task {
            if await store.delete(assets) {
                selection.subtract(assets.map(\.localIdentifier))
            }
            deleting = false
        }
    }
}

private struct GroupCard: View {
    let group: AssetGroup
    @Binding var selection: Set<String>
    let onPreview: (PHAsset) -> Void
    @EnvironmentObject private var store: LibraryStore

    private var extraIds: [String] {
        group.assets.map(\.localIdentifier).filter { $0 != group.bestId }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(group.assets.count) фото · \(formatBytes(store.bytes(group.assets)))")
                        .font(.subheadline.weight(.semibold))
                    if let d = group.assets.first?.creationDate {
                        Text(d.formatted(date: .long, time: .shortened))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                Spacer()
                let allExtrasSelected = extraIds.allSatisfy { selection.contains($0) }
                Button(allExtrasSelected ? "Снять" : "Выбрать лишние") {
                    if allExtrasSelected {
                        selection.subtract(group.assets.map(\.localIdentifier))
                    } else {
                        selection.formUnion(extraIds)
                        selection.remove(group.bestId)
                    }
                }
                .font(.caption.weight(.semibold))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(group.assets, id: \.localIdentifier) { asset in
                        let id = asset.localIdentifier
                        SelectableThumb(asset: asset, selected: selection.contains(id),
                                        isBest: id == group.bestId,
                                        caption: formatBytes(store.size(of: asset)),
                                        onTap: {
                                            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
                                        },
                                        onPreview: { onPreview(asset) })
                        .frame(width: 132, height: 132)
                    }
                }
            }
        }
        .padding(12)
        .card()
    }
}
