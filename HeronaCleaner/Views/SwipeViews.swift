import Photos
import SwiftUI

struct MonthsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var months: [LibraryStore.Month] = []

    var body: some View {
        List {
            Section {
                SectionHeader(glyph: .months, title: "Разбор по месяцам", text: "Влево — к удалению, вправо — оставить. Подтверждение одно, в конце.")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                ForEach(months) { month in
                    NavigationLink(value: Route.month(month.id, month.title)) {
                        HStack {
                            Text(month.title)
                            Spacer()
                            Text("\(month.count)").foregroundColor(.secondary)
                        }
                    }
                    .listRowBackground(Theme.card)
                }
            }
        }
        .paperForm()
        .navigationTitle("По месяцам")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(store.$photos) { list in months = store.months(of: list) }
    }
}

struct SwipeReviewView: View {
    let monthKey: String
    let title: String

    @EnvironmentObject private var store: LibraryStore
    @State private var assets: [PHAsset] = []
    @State private var loaded = false
    @State private var index = 0
    @State private var marked: [PHAsset] = []
    @State private var history: [Bool] = []   // true = marked for deletion
    @State private var drag: CGSize = .zero
    @State private var deleting = false
    @State private var finishedText: String?
    @State private var confirmLeave = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            if !loaded {
                ProgressView()
            } else if index < assets.count {
                HStack {
                    Text("\(index + 1) из \(assets.count)").font(.subheadline.monospacedDigit())
                    Spacer()
                    Text("К удалению: \(marked.count)").font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 20)

                ZStack {
                    if index + 1 < assets.count {
                        cardView(assets[index + 1])
                            .scaleEffect(0.94)
                            .opacity(0.6)
                    }
                    cardView(assets[index])
                        .overlay(alignment: .topLeading) {
                            stamp("УДАЛИТЬ", Theme.ink).opacity(Double(max(0, -drag.width) / 120))
                        }
                        .overlay(alignment: .topTrailing) {
                            stamp("ОСТАВИТЬ", Theme.ink).opacity(Double(max(0, drag.width) / 120))
                        }
                        .offset(x: drag.width, y: drag.height * 0.2)
                        .rotationEffect(.degrees(Double(drag.width / 25)))
                        .gesture(
                            DragGesture()
                                .onChanged { drag = $0.translation }
                                .onEnded { value in
                                    if value.translation.width < -110 {
                                        decide(delete: true)
                                    } else if value.translation.width > 110 {
                                        decide(delete: false)
                                    } else {
                                        withAnimation(.spring()) { drag = .zero }
                                    }
                                }
                        )
                        .id(assets[index].localIdentifier)
                }
                .padding(.horizontal, 16)

                HStack(spacing: 28) {
                    roundButton("xmark", Theme.ink, size: 64) { decide(delete: true) }
                        .accessibilityLabel("К удалению")
                    roundButton("arrow.uturn.backward", .secondary, size: 48) { undo() }
                        .disabled(history.isEmpty)
                        .accessibilityLabel("Отменить последнее")
                    roundButton("checkmark", Theme.ink, size: 64) { decide(delete: false) }
                        .accessibilityLabel("Оставить")
                }
                .padding(.bottom, 8)
            } else {
                summary
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        // The system back swipe starts at the same edge as the "keep" swipe and would lose the marks.
        .navigationBarBackButtonHidden(true)
        .confirmationDialog("Выйти без удаления?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) { dismiss() }
        } message: {
            Text("Отмечено \(marked.count) фото. Они останутся в галерее, отметки пропадут.")
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button { if marked.isEmpty { dismiss() } else { confirmLeave = true } } label: {
                    Label("Назад", systemImage: "chevron.backward").labelStyle(.iconOnly).fontWeight(.semibold)
                }
                .disabled(deleting)
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if !marked.isEmpty && index < assets.count {
                    Button("Готово") { index = assets.count }
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            assets = store.photosInMonth(monthKey)
            loaded = true
        }
    }

    private var summary: some View {
        VStack(spacing: 18) {
            Spacer()
            GlyphView(glyph: marked.isEmpty ? .clean : .months, replays: true, paper: Theme.paper)
                .frame(width: 150, height: 150)
            if let finishedText {
                Text(finishedText).font(.headline).multilineTextAlignment(.center)
            } else if marked.isEmpty {
                Text("Месяц разобран — ничего не отмечено").font(.headline)
            } else {
                Text("Отмечено \(marked.count) фото").font(.title2.bold())
                Text(formatBytes(store.bytes(marked))).foregroundColor(.secondary)
                BarButton(title: "Удалить отмеченные", busy: deleting) {
                    deleting = true
                    Task {
                        let count = marked.count
                        if await store.delete(marked) {
                            finishedText = "Удалено \(count) фото"
                            marked.removeAll()
                            history.removeAll()
                        }
                        deleting = false
                    }
                }
                .padding(.horizontal, 32)
                Button("Вернуться к просмотру") {
                    if history.count == index { undo() } else { index = history.count }
                }
                .font(.subheadline)
            }
            Spacer()
        }
        .padding()
    }

    private func cardView(_ asset: PHAsset) -> some View {
        Theme.card
            .overlay(AssetImageView(asset: asset, pixelSide: 1400, contentMode: .fit))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .overlay(alignment: .bottomLeading) {
                if let d = asset.creationDate {
                    Text(d.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption.weight(.semibold)).foregroundColor(.white)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                        .padding(12)
                }
            }
    }

    private func stamp(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.title2.weight(.heavy))
            .foregroundColor(color)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.paper))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(color, lineWidth: 4))
            .rotationEffect(.degrees(text == "УДАЛИТЬ" ? -12 : 12))
            .padding(24)
    }

    private func roundButton(_ icon: String, _ color: Color, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundColor(color)
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.card))
        }
        .buttonStyle(.plain)
    }

    private func decide(delete: Bool) {
        guard index < assets.count else { return }
        if delete { marked.append(assets[index]) }
        history.append(delete)
        drag = .zero
        withAnimation(.easeOut(duration: 0.2)) { index += 1 }
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        if last { _ = marked.popLast() }
        drag = .zero
        index = max(0, index - 1)
    }
}
