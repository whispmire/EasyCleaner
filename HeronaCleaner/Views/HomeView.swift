import Photos
import SwiftUI

enum Route: Hashable {
    case duplicates, similar, screenshots, livePhotos, videos, months
    case month(String, String)
}

struct HomeView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showSettings = false
    @State private var path = NavigationPath()
    @State private var testCompress: CompressItems?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    ScanCard()
                    if store.auth == .limited { LimitedCard() }
                    ProtectionCard()
                    StorageCard()
                    if store.showRecentlyDeletedTip { RecentlyDeletedTip() }

                    sectionHeader("Фото")
                    RowGroup {
                        NavigationLink(value: Route.duplicates) {
                            CategoryRow(glyph: .duplicates, title: "Дубликаты", detail: groupDetail(store.duplicateGroups),
                                        bytes: scanned && store.sizesReady ? store.bytes(store.extras(store.duplicateGroups)) : nil)
                        }
                        RowDivider()
                        NavigationLink(value: Route.similar) {
                            CategoryRow(glyph: .similar, title: "Похожие фото", detail: groupDetail(store.similarGroups),
                                        bytes: scanned && store.sizesReady ? store.bytes(store.extras(store.similarGroups)) : nil)
                        }
                        RowDivider()
                        NavigationLink(value: Route.screenshots) {
                            CategoryRow(glyph: .screenshots, title: "Скриншоты", detail: "\(store.screenshots.count) шт.",
                                        bytes: store.sizesReady ? store.bytes(store.screenshots) : nil)
                        }
                        RowDivider()
                        NavigationLink(value: Route.livePhotos) {
                            CategoryRow(glyph: .live, title: "Live Photos", detail: "\(store.livePhotos.count) шт. · видеочасть",
                                        bytes: store.sizesReady ? store.livePairedBytes : nil)
                        }
                    }

                    sectionHeader("Видео")
                    RowGroup {
                        NavigationLink(value: Route.videos) {
                            CategoryRow(glyph: .videos, title: "Сжатие и большие видео", detail: "\(store.videos.count) видео",
                                        bytes: store.sizesReady ? store.bytes(store.videos) : nil)
                        }
                    }

                    sectionHeader("Вручную")
                    RowGroup {
                        NavigationLink(value: Route.months) {
                            CategoryRow(glyph: .months, title: "Разбор по месяцам",
                                        detail: "Влево — удалить, вправо — оставить", bytes: nil)
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(16)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("HeronaCleaner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { BrandMark() }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape.fill").accessibilityLabel("Настройки") }
                }
            }
            .navigationDestination(for: Route.self) { route in
                destination(route).toolbarRole(.editor)   // back arrow without the long app name
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $testCompress) { CompressView(assets: $0.assets) }
            .refreshable { await store.reload() }
        }
        .onAppear {
            if let route = SelfTest.initialRoute, path.isEmpty { path.append(route) }
        }
        .onChange(of: store.videos.count) { _ in
            if SelfTest.opensCompressSheet, testCompress == nil, let v = store.videos.first {
                testCompress = CompressItems(assets: [v])
            }
        }
    }

    private var scanned: Bool { store.scanState == .done }

    private func groupDetail(_ groups: [AssetGroup]) -> String {
        switch store.scanState {
        case .idle: return "Нужно сканирование"
        case .running: return "Идёт поиск…"
        case .done:
            let n = groups.count
            let extra = store.extras(groups).count
            return "\(n) \(plural(n, "группа", "группы", "групп")) · \(extra) \(plural(extra, "лишнее", "лишних", "лишних"))"
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .duplicates: GroupsView(duplicates: true)
        case .similar: GroupsView(duplicates: false)
        case .screenshots:
            AssetGridView(title: "Скриншоты", emptyText: "Скриншотов нет")
        case .livePhotos: LivePhotosView()
        case .videos: VideosView()
        case .months: MonthsView()
        case let .month(key, title): SwipeReviewView(monthKey: key, title: title)
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.leading, 4)
    }
}

/// Rows of one section share a card.
struct RowGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .buttonStyle(RowPressStyle())
            .card()
            .clipShape(RoundedRectangle(cornerRadius: 20))
    }
}

struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 82)
    }
}

struct CategoryRow: View {
    let glyph: Glyph
    let title: String
    let detail: String
    let bytes: Int64?

    var body: some View {
        HStack(spacing: 14) {
            GlyphView(glyph: glyph).frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.footnote).foregroundColor(.secondary)
            }
            Spacer()
            if let bytes {
                Text(formatBytes(bytes))
                    .font(.subheadline.monospacedDigit())
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.bold))
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
    }
}

struct StorageCard: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let s = store.storage
        let fraction = s.total > 0 ? Double(s.used) / Double(s.total) : 0
        HStack(spacing: 20) {
            ZStack {
                Circle().stroke(Theme.line, lineWidth: 12)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(Theme.ink, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.title3.bold())
            }
            .frame(width: 92, height: 92)

            VStack(alignment: .leading, spacing: 6) {
                Text("Хранилище iPhone").font(.headline)
                Text("Занято \(formatBytes(s.used)) из \(formatBytes(s.total))")
                    .font(.subheadline).foregroundColor(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.7)
                Text("Свободно \(formatBytes(s.free))")
                    .font(.subheadline).foregroundColor(.secondary)
                if store.sizesReady {
                    Text("Медиатека: \(formatBytes(store.totalMediaBytes))")
                        .font(.subheadline.weight(.semibold))
                } else {
                    HStack(spacing: 6) {
                        ProgressView().scaleEffect(0.7)
                        Text("Считаем размер медиатеки…").font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .card()
    }
}

struct ScanCard: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch store.scanState {
            case .idle:
                Text("Найдите дубликаты и похожие фото")
                    .font(.headline)
                Text("Анализ идёт только на iPhone. Первый раз может занять несколько минут — потом быстро.")
                    .font(.subheadline).foregroundColor(.secondary)
                Button { store.startScan() } label: {
                    Label("Начать сканирование", systemImage: "sparkles")
                        .font(.headline)
                        .foregroundColor(Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(RoundedRectangle(cornerRadius: 14).fill(.white))
                }
                .disabled(store.photos.isEmpty)
            case let .running(p):
                HStack {
                    Text("Сканирование…").font(.headline)
                    Spacer()
                    Text("\(Int(p * 100))%").font(.headline.monospacedDigit())
                }
                ProgressView(value: p).tint(.white)
                HStack {
                    Text("Не закрывайте приложение").font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button("Остановить") { store.cancelScan() }.font(.caption.weight(.semibold))
                }
            case .done:
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Можно освободить").font(.subheadline).foregroundColor(.secondary)
                        Text(store.sizesReady ? formatBytes(store.reclaimableBytes) : "Считаем…")
                            .font(.system(size: 38, weight: .semibold))
                            .monospacedDigit()
                    }
                    Spacer()
                    Button { Task { await store.refresh() } } label: {
                        ZStack {
                            if store.refreshing { ProgressView() } else { Image(systemName: "arrow.clockwise").font(.headline) }
                        }
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                    }
                    .disabled(store.refreshing)
                    .accessibilityLabel("Проверить новые фото")
                }
                Text("Дубликаты и похожие фото, кроме лучшего снимка в каждой группе.")
                    .font(.caption).foregroundColor(.secondary)
                if store.unreadCount > 0 {
                    Text("Не проверено: \(store.unreadCount). Эти фото есть только в iCloud, приложение их не скачивает.")
                        .font(.caption.weight(.semibold))
                }
            }
        }
        .padding(18)
        .foregroundColor(.white)
        .tint(.white)
        .background(RoundedRectangle(cornerRadius: 20).fill(Theme.ink))
        .environment(\.colorScheme, .dark)
    }
}

/// iOS gave access only to chosen photos: results would look incomplete without a reason.
struct LimitedCard: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "photo.badge.exclamationmark").font(.title2).foregroundColor(Theme.ink)
            VStack(alignment: .leading, spacing: 3) {
                Text("Доступ только к части фото").font(.subheadline.bold())
                Text("Чтобы проверить всю галерею, выберите «Полный доступ».").font(.caption).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            Button("Настройки") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .font(.caption.weight(.semibold)).foregroundColor(Theme.ink)
        }
        .padding(14)
        .card()
    }
}

/// Shows whether the library can be changed at all, with the only switch that allows it.
struct ProtectionCard: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var confirm = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Very large text: one under another instead of three narrow columns.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Image(systemName: store.protectionOn ? "lock.shield.fill" : "lock.open.fill")
                .font(.title2)
                .foregroundColor(Theme.ink)
            VStack(alignment: .leading, spacing: 3) {
                Text(store.protectionOn ? "Защита галереи включена" : "Защита выключена").font(.subheadline.bold())
                Text(store.protectionOn
                     ? "Можно всё смотреть. Удалить или сжать ничего нельзя."
                     : "Удаление и сжатие доступны. iOS всё равно спросит перед удалением.")
                    .font(.caption).foregroundColor(.secondary)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Button(store.protectionOn ? "Выключить" : "Включить") {
                if store.protectionOn { confirm = true } else { store.protectionOn = true }
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card()
        .confirmationDialog("Разрешить удаление и сжатие?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Разрешить изменения", role: .destructive) { store.protectionOn = false }
        } message: {
            Text("Само приложение ничего не удаляет: сначала вы отмечаете фото, потом подтверждаете в окне iOS.")
        }
    }
}

struct RecentlyDeletedTip: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "trash.circle.fill")
                .font(.title2)
                .foregroundColor(Theme.ink)
            VStack(alignment: .leading, spacing: 6) {
                Text("Удалено ≈ \(formatBytes(store.lastFreedBytes))").font(.subheadline.bold())
                Text("Файлы лежат в «Недавно удалённых» 30 дней. Чтобы место освободилось сразу, очистите этот альбом в приложении «Фото».")
                    .font(.caption).foregroundColor(.secondary)
                Button("Открыть «Фото»") {
                    if let url = URL(string: "photos-redirect://") { UIApplication.shared.open(url) }
                }
                .font(.caption.weight(.semibold))
            }
            Spacer(minLength: 0)
            Button { store.showRecentlyDeletedTip = false } label: {
                Image(systemName: "xmark").font(.caption.bold()).foregroundColor(.secondary)
                    .accessibilityLabel("Скрыть")
            }
        }
        .padding(14)
        .card()
    }
}

struct OnboardingView: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            BrandMark(large: true)
            VStack(alignment: .leading, spacing: 14) {
                feature("photo.stack", "Дубликаты и лучший кадр из похожих")
                feature("film", "Сжатие видео с пробой до сохранения")
                feature("livephoto", "Live Photo → обычные фото")
                feature("lock.shield", "Всё на устройстве, без интернета")
            }
            Spacer()
            Button { Task { await store.requestAccess() } } label: {
                Text("Разрешить доступ к фото")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Theme.ink))
            }
            Text("Выберите «Разрешить полный доступ», чтобы найти всё.")
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(28)
        .background(Theme.paper.ignoresSafeArea())
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundColor(Theme.ink).frame(width: 30)
            Text(text).font(.body)
        }
    }
}

struct DeniedView: View {
    var body: some View {
        VStack(spacing: 18) {
            EmptyStateView(icon: "lock.fill", title: "Нет доступа к фото",
                           text: "Откройте Настройки → HeronaCleaner → Фото и выберите «Полный доступ».")
            Button("Открыть Настройки") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.borderedProminent)
            .padding(.bottom, 60)
        }
        .background(Theme.paper.ignoresSafeArea())
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("sensitivity") private var sensitivity = 1.0
    @AppStorage("maxGapMinutes") private var maxGap = 60.0
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            Form {
                Group {
                Section {
                    VStack(alignment: .leading) {
                        Text("Насколько похожими должны быть фото")
                        Slider(value: $sensitivity, in: 0.5...1.6, step: 0.1)
                        HStack {
                            Text("Почти одинаковые").font(.caption).foregroundColor(.secondary)
                            Spacer()
                            Text("Просто похожие").font(.caption).foregroundColor(.secondary)
                        }
                    }
                    Picker("Снятые в пределах", selection: $maxGap) {
                        Text("5 минут").tag(5.0)
                        Text("15 минут").tag(15.0)
                        Text("1 часа").tag(60.0)
                        Text("4 часов").tag(240.0)
                        Text("суток").tag(1440.0)
                    }
                } header: {
                    Text("Похожие фото")
                } footer: {
                    Text("Изменения применяются сразу, без повторного сканирования.")
                }

                Section {
                    Button("Сканировать заново с нуля", role: .destructive) { confirmReset = true }
                } footer: {
                    Text("Сбрасывает кэш анализа. Обычно не нужно — новые фото подхватываются автоматически.")
                }

                if !store.keptGroups.isEmpty {
                    Section {
                        Button("Снова показывать скрытые группы (\(store.keptGroups.count))") { store.forgetKeptGroups() }
                    } footer: {
                        Text("Группы, для которых вы выбрали «Оставить все».")
                    }
                }

                Section("О приложении") {
                    Text("Ты создаёшь воспоминания. Мы освобождаем для них место.").font(.footnote.italic()).foregroundColor(.secondary)
                    LabeledContent("Версия",
                                   value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    Text("Удаление всегда подтверждается системой iOS. Удалённое попадает в «Недавно удалённые» и хранится там 30 дней.")
                        .font(.footnote).foregroundColor(.secondary)
                }
                }
                .listRowBackground(Theme.card)
            }
            .paperForm()
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .confirmationDialog("Сбросить результаты анализа?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Сбросить и сканировать", role: .destructive) {
                    store.rescanFromScratch()
                    dismiss()
                }
            }
        }
        .onDisappear { Task { await store.applySettings() } }
    }
}
