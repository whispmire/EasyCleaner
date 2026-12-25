import Photos
import SwiftUI

/// Duplicates / similar photos, grouped. Nothing is selected until the user asks for it.
struct GroupsView: View {
    let duplicates: Bool
    @EnvironmentObject private var store: LibraryStore
    @State private var selection = Set<String>()
    @State private var opened: OpenedShot?
    @State private var deleting = false
    @State private var confirmWhole = false

    private var groups: [AssetGroup] { duplicates ? store.duplicateGroups : store.similarGroups }

    var body: some View {
        Group {
            if groups.isEmpty && store.isPreparing {
                VStack(spacing: 14) {
                    ProgressView()
                    Text("Готовим результаты…").font(.subheadline).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.scanState != .done && groups.isEmpty {
                EmptyStateView(glyph: .similar, title: "Сначала сканирование",
                               text: "Вернитесь на главный экран и запустите сканирование.")
            } else if groups.isEmpty {
                EmptyStateView(glyph: .clean, title: "Всё чисто",
                               text: duplicates ? "Дубликатов не найдено." : "Похожих фото не найдено.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        summary
                        ForEach(groups) { group in
                            GroupCard(group: group, selection: $selection) { opened = OpenedShot(group: group, id: $0.localIdentifier) }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(duplicates ? "Дубликаты" : "Похожие фото")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button("Выбрать все лишние") { selectRecommended() }
                    Button("Снять выделение") { selection.removeAll() }
                } label: {
                    Image(systemName: "checklist").accessibilityLabel("Выделение")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !groups.isEmpty {
                BottomBar {
                    BarButton(title: "Удалить \(selection.count)",
                              subtitle: formatBytes(store.bytes(ids: selection)),
                              enabled: !selection.isEmpty, busy: deleting) {
                        if wholeGroups > 0 && !store.protectionOn { confirmWhole = true } else { deleteSelected() }
                    }
                }
            }
        }
        .confirmationDialog("В \(wholeGroups) \(plural(wholeGroups, "группе", "группах", "группах")) отмечены все фото",
                            isPresented: $confirmWhole, titleVisibility: .visible) {
            Button("Оставить лучшие") { selection.subtract(groups.map(\.bestId)) }
            Button("Удалить всё отмеченное", role: .destructive) { deleteSelected() }
        } message: {
            Text("После удаления от этих снимков не останется ни одной копии.")
        }
        .sheet(item: $opened) { ShotViewer(group: $0.group, current: $0.id, selection: $selection) }
        .onChange(of: store.revision) { _ in
            selection.formIntersection(groups.flatMap { $0.assets.map(\.localIdentifier) })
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
            GlyphView(glyph: duplicates ? .duplicates : .similar, replays: true)
                .frame(width: 84, height: 84)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .card()
    }

    /// Groups where nothing would be left.
    private var wholeGroups: Int {
        groups.filter { g in g.assets.allSatisfy { selection.contains($0.localIdentifier) } }.count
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
            if !group.reasons.isEmpty {
                Label("Лучшее: " + group.reasons.joined(separator: ", "), systemImage: "star.fill")
                    .font(.caption).foregroundColor(Theme.ink)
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
        .contextMenu {
            Button {
                store.keepGroup(group)
                selection.subtract(group.assets.map(\.localIdentifier))
            } label: { Label("Оставить все, не предлагать", systemImage: "hand.raised") }
        }
    }
}

struct OpenedShot: Identifiable {
    let group: AssetGroup
    let id: String
}

/// Full-screen paging through one group, to compare the shots before deciding.
struct ShotViewer: View {
    let group: AssetGroup
    @State var current: String
    @Binding var selection: Set<String>
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TabView(selection: $current) {
                ForEach(group.assets, id: \.localIdentifier) { asset in
                    AssetImageView(asset: asset, pixelSide: 2400, contentMode: .fit)
                        .tag(asset.localIdentifier)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Theme.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if current == group.bestId {
                        Label(group.reasons.isEmpty ? "Лучшее" : "Лучшее: " + group.reasons.joined(separator: ", "),
                              systemImage: "star.fill")
                            .font(.subheadline.weight(.semibold)).foregroundColor(Theme.ink)
                    }
                    BottomBar {
                        let marked = selection.contains(current)
                        BarButton(title: marked ? "Не удалять" : "Отметить к удалению",
                                  filled: !marked) {
                            if marked { selection.remove(current) } else { selection.insert(current) }
                        }
                    }
                }
            }
            .navigationTitle("\((group.assets.firstIndex { $0.localIdentifier == current } ?? 0) + 1) из \(group.assets.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Оставить все") {
                        store.keepGroup(group)
                        selection.subtract(group.assets.map(\.localIdentifier))
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
    }
}
