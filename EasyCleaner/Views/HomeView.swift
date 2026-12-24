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
                    BrandHeader()
                    ProtectionCard()
                    StorageCard()
                    ScanCard()
                    if store.showRecentlyDeletedTip { RecentlyDeletedTip() }

                    sectionHeader("Фото")
                    NavigationLink(value: Route.duplicates) {
                        CategoryRow(scene: .duplicates, title: "Дубликаты",
                                    detail: groupDetail(store.duplicateGroups),
                                    bytes: scanned ? store.bytes(store.extras(store.duplicateGroups)) : nil)
                    }
                    NavigationLink(value: Route.similar) {
                        CategoryRow(scene: .similar, title: "Похожие фото",
                                    detail: groupDetail(store.similarGroups),
                                    bytes: scanned ? store.bytes(store.extras(store.similarGroups)) : nil)
                    }
                    NavigationLink(value: Route.screenshots) {
                        CategoryRow(scene: .screenshots, title: "Скриншоты",
                                    detail: "\(store.screenshots.count) шт.",
                                    bytes: store.sizesReady ? store.bytes(store.screenshots) : nil)
                    }
                    NavigationLink(value: Route.livePhotos) {
                        CategoryRow(scene: .live, title: "Live Photos",
                                    detail: "\(store.livePhotos.count) шт. · видео-часть",
                                    bytes: store.sizesReady ? store.livePairedBytes : nil)
                    }

                    sectionHeader("Видео")
                    NavigationLink(value: Route.videos) {
                        CategoryRow(scene: .videos, title: "Сжатие и большие видео",
                                    detail: "\(store.videos.count) видео",
                                    bytes: store.sizesReady ? store.bytes(store.videos) : nil)
                    }

                    sectionHeader("Ручной разбор")
                    NavigationLink(value: Route.months) {
                        CategoryRow(scene: .months, title: "Свайпы по месяцам",
                                    detail: "Влево — удалить, вправо — оставить", bytes: nil)
                    }
                }
                .buttonStyle(PressableStyle())
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Pick & Zip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
                }
            }
            .navigationDestination(for: Route.self) { route in
                destination(route)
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
            return "\(n) \(plural(n, "группа", "группы", "групп")) · \(extra) лишних"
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
        Text(text.uppercased())
            .font(.caption.weight(.bold))
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.leading, 4)
    }
}

struct CategoryRow: View {
    let scene: MascotScene
    let title: String
    let detail: String
    let bytes: Int64?

    var body: some View {
        HStack(spacing: 14) {
            MascotView(scene: scene).frame(width: 62, height: 62)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundColor(.secondary)
            }
            Spacer()
            if let bytes {
                Text(formatBytes(bytes))
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white.opacity(0.9))
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.bold))
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .card()
        .contentShape(Rectangle())
    }
}

struct StorageCard: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        let s = store.storage
        let fraction = s.total > 0 ? Double(s.used) / Double(s.total) : 0
        HStack(spacing: 20) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.1), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(Theme.brand, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int((fraction * 100).rounded()))%")
                    .font(.title3.bold())
            }
            .frame(width: 92, height: 92)

            VStack(alignment: .leading, spacing: 6) {
                Text("Хранилище iPhone").font(.headline)
                Text("Занято \(formatBytes(s.used)) из \(formatBytes(s.total))")
                    .font(.subheadline).foregroundColor(.secondary)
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
                Text("Pick найдёт дубликаты и похожие фото")
                    .font(.headline)
                Text("Анализ идёт только на iPhone. Первый раз может занять несколько минут — потом быстро.")
                    .font(.subheadline).foregroundColor(.secondary)
                Button { store.startScan() } label: {
                    Label("Начать сканирование", systemImage: "sparkles")
                        .font(.headline)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.brand))
                }
                .disabled(store.photos.isEmpty)
            case let .running(p):
                MascotView(scene: .similar, interactive: true).frame(height: 110).frame(maxWidth: .infinity)
                HStack {
                    Text("Pick смотрит фото…").font(.headline)
                    Spacer()
                    Text("\(Int(p * 100))%").font(.headline.monospacedDigit())
                }
                ProgressView(value: p).tint(Theme.accent)
                HStack {
                    Text("Не закрывайте приложение").font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button("Остановить") { store.cancelScan() }.font(.caption.weight(.semibold))
                }
            case .done:
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Можно освободить").font(.subheadline).foregroundColor(.secondary)
                        Text(formatBytes(store.reclaimableBytes))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.brand)
                    }
                    Spacer()
                    Button { store.startScan() } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.headline)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Color.white.opacity(0.1)))
                    }
                }
                Text("Дубликаты и похожие фото, кроме лучшего снимка в каждой группе.")
                    .font(.caption).foregroundColor(.secondary)
                if store.unreadCount > 0 {
                    Text("Не проверено: \(store.unreadCount). Эти фото есть только в iCloud, приложение их не скачивает.")
                        .font(.caption).foregroundColor(.orange)
                }
            }
        }
        .padding(18)
        .card()
    }
}

struct BrandHeader: View {
    var body: some View {
        VStack(spacing: 6) {
            MascotView(scene: .logo, interactive: true).frame(height: 170)
            Text("Pick & Zip").font(.system(.largeTitle, design: .rounded).weight(.heavy))
            Text("Ты создаёшь воспоминания.\nМы освобождаем для них место.")
                .font(.subheadline).foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
    }
}

/// Shows whether the library can be changed at all, with the only switch that allows it.
struct ProtectionCard: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var confirm = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: store.protectionOn ? "lock.shield.fill" : "lock.open.fill")
                .font(.title2)
                .foregroundColor(store.protectionOn ? .green : .orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(store.protectionOn ? "Защита галереи включена" : "Защита выключена").font(.subheadline.bold())
                Text(store.protectionOn
                     ? "Можно всё смотреть. Удалить или сжать ничего нельзя."
                     : "Удаление и сжатие доступны. iOS всё равно спросит перед удалением.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            Button(store.protectionOn ? "Выключить" : "Включить") {
                if store.protectionOn { confirm = true } else { store.protectionOn = true }
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(Theme.accent)
        }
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
                .foregroundColor(.orange)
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
            BrandHeader()
            VStack(alignment: .leading, spacing: 14) {
                feature("photo.stack", "Pick находит дубликаты и лучший кадр")
                feature("film", "Zip сжимает видео и освобождает место")
                feature("livephoto", "Live Photo → обычные фото")
                feature("lock.shield", "Всё на устройстве, без интернета")
            }
            Spacer()
            Button { Task { await store.requestAccess() } } label: {
                Text("Разрешить доступ к фото")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Theme.brand))
            }
            Text("Выберите «Разрешить полный доступ», чтобы найти всё.")
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(28)
        .background(Theme.background.ignoresSafeArea())
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundColor(Theme.accent).frame(width: 30)
            Text(text).font(.body)
        }
    }
}

struct DeniedView: View {
    var body: some View {
        VStack(spacing: 18) {
            EmptyStateView(icon: "lock.fill", title: "Нет доступа к фото",
                           text: "Откройте Настройки → Pick & Zip → Фото и выберите «Полный доступ».")
            Button("Открыть Настройки") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.borderedProminent)
            .padding(.bottom, 60)
        }
        .background(Theme.background.ignoresSafeArea())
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
                    Text("Pick находит дубликаты и помогает сохранить лучшие фотографии. Zip сжимает видео и освобождает память.")
                        .font(.footnote)
                    Text("You make memories. We make room.").font(.footnote.italic()).foregroundColor(.secondary)
                    LabeledContent("Версия",
                                   value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    Text("Удаление всегда подтверждается системой iOS. Удалённое попадает в «Недавно удалённые» и хранится там 30 дней.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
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
        .onDisappear { Task { await store.regroup() } }
    }
}
