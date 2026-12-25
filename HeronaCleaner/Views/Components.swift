import AVKit
import Photos
import SwiftUI

/// Loads a PHAsset image asynchronously.
struct AssetImageView: View {
    let asset: PHAsset
    var pixelSide: CGFloat = 320
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?
    @State private var missing = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if missing {
                Image(systemName: "icloud.slash").foregroundColor(.secondary)   // only in iCloud, no connection
            } else {
                ProgressView()
            }
        }
        .task(id: asset.localIdentifier) {
            image = await ImageLoader.shared.image(
                for: asset, side: pixelSide,
                contentMode: contentMode == .fill ? .aspectFill : .aspectFit)
            missing = image == nil && !Task.isCancelled
        }
    }
}

/// Thumbnail with selection state. The parent decides the size.
struct SelectableThumb: View {
    let asset: PHAsset
    let selected: Bool
    var isBest = false
    var caption: String?
    let onTap: () -> Void
    let onPreview: () -> Void

    var body: some View {
        Theme.line
            .overlay(AssetImageView(asset: asset, pixelSide: 360))
            .clipped()
            .overlay {
                if selected {
                    Color.black.opacity(0.25)
                }
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, selected ? Theme.ink : Color.black.opacity(0.25))
                    .shadow(radius: 2)
                    .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if isBest {
                    Label("Лучшее", systemImage: "star.fill")
                        .font(.caption2.bold())
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Capsule().fill(Theme.ink))
                        .foregroundColor(.white)
                        .padding(6)
                }
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    if asset.mediaType == .video {
                        Image(systemName: "play.fill").font(.system(size: 9))
                        Text(formatDuration(asset.duration))
                    }
                    if let caption {
                        Text(caption)
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .padding(5)
                .opacity(asset.mediaType == .video || caption != nil ? 1 : 0)
            }
            .overlay(alignment: .bottomTrailing) {
                Button(action: onPreview) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.black.opacity(0.5)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Открыть")
                .padding(5)
            }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.ink, lineWidth: 3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("thumb")
    }
}

struct PreviewItem: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
}

struct BottomBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) { content }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background(Theme.paper)
            .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 0.5) }
    }
}

struct BarButton: View {
    let title: String
    var subtitle: String?
    /// The main action is solid black, the second one an outline.
    var filled = true
    var enabled = true
    var busy = false
    let action: () -> Void

    /// Nothing chosen yet: a plain grey button whose text can still be read.
    private var textColor: Color {
        guard enabled else { return Theme.ink.opacity(0.5) }
        return filled ? .white : Theme.ink
    }

    private var fillColor: Color {
        guard enabled else { return filled ? Theme.line : Theme.paper }
        return filled ? Theme.ink : Theme.paper
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                if busy {
                    ProgressView().tint(filled ? .white : Theme.ink)
                } else {
                    Text(title).font(.headline)
                    if let subtitle {
                        Text(subtitle).font(.caption).opacity(0.85)
                    }
                }
            }
            .foregroundColor(textColor)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 14).fill(fillColor))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(enabled ? Theme.ink : Theme.line, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .disabled(!enabled || busy)
    }
}

struct EmptyStateView: View {
    var icon = ""
    var glyph: Glyph?
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            if let glyph {
                GlyphView(glyph: glyph, replays: true, paper: Theme.paper).frame(width: 150, height: 150)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 52))
                    .foregroundStyle(Theme.ink)
            }
            Text(title).font(.title3.bold())
            Text(text)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 20).fill(Theme.card))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }

    /// System forms and lists on the app's white background.
    func paperForm() -> some View {
        scrollContentBackground(.hidden).background(Theme.paper.ignoresSafeArea())
    }
}

/// Full-screen preview of a photo or video.
struct AssetPreview: View {
    let asset: PHAsset
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.paper.ignoresSafeArea()
                if asset.mediaType == .video {
                    if let player {
                        VideoPlayer(player: player)
                    } else {
                        ProgressView()
                    }
                } else {
                    AssetImageView(asset: asset, pixelSide: 2400, contentMode: .fit)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if let d = asset.creationDate {
                        Text(d.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline.weight(.semibold))
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        .task {
            guard asset.mediaType == .video else { return }
            if let item = await ImageLoader.shared.playerItem(for: asset) {
                let p = AVPlayer(playerItem: item)
                player = p
                p.play()
            }
        }
        .onDisappear { player?.pause() }
    }
}
