import SwiftUI

/// Section pictograms in black and white: a rounded photo card with two hills.
/// They play one short motion when they appear and again on tap, then stay still.
enum Glyph {
    case duplicates, similar, screenshots, live, videos, months, clean
}

struct GlyphView: View {
    let glyph: Glyph
    /// Replays the motion on tap. Off inside rows, where a tap opens the section.
    var replays = false
    /// Colour behind the pictogram, it shows in the gaps between shapes.
    var paper = Theme.card

    private static let duration = 0.8

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = Date.distantPast
    @State private var playing = false

    var body: some View {
        TimelineView(.animation(paused: !playing)) { timeline in
            Canvas { ctx, size in
                let side = min(size.width, size.height)
                ctx.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
                ctx.scaleBy(x: side / 100, y: side / 100)
                let raw = playing ? min(1, max(0, timeline.date.timeIntervalSince(started) / Self.duration)) : 1
                GlyphArt(p: CGFloat(Self.ease(raw)), paper: paper).draw(glyph, in: ctx)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { play() }
        .allowsHitTesting(replays)
        .accessibilityHidden(true)
        .onAppear { play() }
    }

    private func play() {
        guard !reduceMotion else { return }
        let start = Date()
        started = start
        playing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration + 0.1) {
            if started == start { playing = false }
        }
    }

    private static func ease(_ x: Double) -> Double {
        x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }
}

/// Top of a section: pictogram and one line of explanation.
struct SectionHeader: View {
    let glyph: Glyph
    let title: String
    let text: String

    var body: some View {
        HStack(spacing: 16) {
            GlyphView(glyph: glyph, replays: true).frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .card()
    }
}

/// Logo and name, used small on the main screen and large on the first launch.
struct BrandMark: View {
    var large = false

    var body: some View {
        if large {
            VStack(spacing: 14) {
                Image("Logo").resizable().scaledToFit().frame(width: 200, height: 200)
                Text("HeronaCleaner").font(.system(size: 36, weight: .bold))
                Text("Ты создаёшь воспоминания.\nМы освобождаем для них место.")
                    .font(.body).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
        } else {
            HStack(spacing: 8) {
                Image("Logo").resizable().scaledToFit().frame(width: 34, height: 34)
                Text("HeronaCleaner").font(.headline)
            }
        }
    }
}

struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(Theme.ink.opacity(configuration.isPressed ? 0.07 : 0))
    }
}

// MARK: - Drawing

/// Everything is drawn in a 100 x 100 square; `p` goes from 0 to 1 during the motion.
private struct GlyphArt {
    let p: CGFloat
    let paper: Color

    private static let ink = [Color(white: 0.26), Color(white: 0.03)]
    private static let line = Theme.ink.opacity(0.4)

    private func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }

    private static func round(_ width: CGFloat, dash: [CGFloat] = []) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash)
    }

    private static func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    private func placed(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, turn: CGFloat) -> GraphicsContext {
        var c = c
        c.translateBy(x: x, y: y)
        c.rotate(by: .radians(Double(turn)))
        return c
    }

    private func card(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, turn: CGFloat = 0,
                      _ colors: [Color], radius: CGFloat = 11, hills: Bool = true) {
        var c = placed(c, x, y, turn: turn)
        let shape = Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: radius)
        c.stroke(shape, with: .color(paper), style: Self.round(5))   // gap between overlapping shapes
        c.fill(shape, with: .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: -w / 2, y: -h / 2),
                                            endPoint: CGPoint(x: w / 2, y: h / 2)))
        guard hills else { return }
        c.clip(to: shape)
        func at(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: (u - 0.5) * w, y: (v - 0.5) * h) }
        var far = Path()
        far.move(to: at(-0.05, 0.86))
        far.addLine(to: at(0.20, 0.62))
        far.addQuadCurve(to: at(0.34, 0.62), control: at(0.27, 0.55))
        far.addLine(to: at(0.70, 1.05))
        far.addLine(to: at(-0.05, 1.05))
        far.closeSubpath()
        c.fill(far, with: .color(.white.opacity(0.30)))
        var near = Path()
        near.move(to: at(0.12, 1.05))
        near.addLine(to: at(0.58, 0.50))
        near.addQuadCurve(to: at(0.74, 0.50), control: at(0.66, 0.41))
        near.addLine(to: at(1.05, 0.86))
        near.addLine(to: at(1.05, 1.05))
        near.closeSubpath()
        c.fill(near, with: .color(.white.opacity(0.92)))
        let sun = at(0.27, 0.28)
        c.fill(Self.circle(sun.x, sun.y, min(w, h) * 0.075), with: .color(.white.opacity(0.92)))
        c.stroke(shape, with: .color(Theme.ink), lineWidth: 5)   // white hills need an edge on a light card
    }

    private func outline(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, turn: CGFloat = 0,
                         dash: [CGFloat] = []) {
        let shape = Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: 11)
        placed(c, x, y, turn: turn).stroke(shape, with: .color(Self.line), style: Self.round(3, dash: dash))
    }

    private func tick(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, scale: CGFloat) {
        guard scale > 0.01 else { return }
        var c = placed(c, x, y, turn: 0)
        c.scaleBy(x: scale, y: scale)
        c.fill(Self.circle(0, 0, r + 3), with: .color(paper))
        c.fill(Self.circle(0, 0, r), with: .color(Theme.ink))
        var mark = Path()
        mark.move(to: CGPoint(x: -r * 0.42, y: r * 0.02))
        mark.addLine(to: CGPoint(x: -r * 0.10, y: r * 0.34))
        mark.addLine(to: CGPoint(x: r * 0.45, y: -r * 0.32))
        c.stroke(mark, with: .color(.white), style: Self.round(r * 0.28))
    }

    func draw(_ glyph: Glyph, in c: GraphicsContext) {
        switch glyph {
        case .duplicates:
            outline(c, mix(46, 61), mix(54, 39), 54, 54)
            card(c, mix(50, 42), mix(50, 58), 54, 54, Self.ink)

        case .similar:
            outline(c, mix(50, 28), mix(52, 55), 42, 52, turn: -0.24 * p)
            outline(c, mix(50, 72), mix(52, 55), 42, 52, turn: 0.24 * p)
            card(c, 50, 50, 46, 58, Self.ink)
            tick(c, 72, 76, 10, scale: max(0, (p - 0.55) / 0.45))

        case .screenshots:
            card(c, 50, 50, 40, 62, Self.ink, radius: 9)
            let d = mix(30, 41)
            var corner = Path()
            corner.move(to: CGPoint(x: -d, y: -d + 13))
            corner.addLine(to: CGPoint(x: -d, y: -d + 6))
            corner.addQuadCurve(to: CGPoint(x: -d + 6, y: -d), control: CGPoint(x: -d, y: -d))
            corner.addLine(to: CGPoint(x: -d + 13, y: -d))
            for i in 0..<4 {
                placed(c, 50, 50, turn: CGFloat(i) * .pi / 2).stroke(corner, with: .color(Self.line), style: Self.round(3))
            }

        case .live:
            placed(c, 50, 50, turn: p * 1.2)
                .stroke(Self.circle(0, 0, 40), with: .color(Self.line), style: Self.round(3, dash: [0.1, 8.2776]))
            c.stroke(Self.circle(50, 50, mix(16, 28)), with: .color(Theme.ink), lineWidth: 3)
            c.fill(Self.circle(50, 50, 15), with: .linearGradient(Gradient(colors: Self.ink),
                                                                  startPoint: CGPoint(x: 35, y: 35), endPoint: CGPoint(x: 65, y: 65)))

        case .videos:       // the original size stays as a dotted frame
            outline(c, 50, 50, 76, 60, dash: [0.1, 6.3])
            let w = mix(76, 50), h = mix(60, 39), x = mix(50, 37), y = mix(50, 60.5), k = h / 39
            card(c, x, y, w, h, Self.ink, hills: false)
            var play = Path()
            play.move(to: CGPoint(x: x - 4 * k, y: y - 7 * k))
            play.addLine(to: CGPoint(x: x - 4 * k, y: y + 7 * k))
            play.addLine(to: CGPoint(x: x + 8 * k, y: y))
            play.closeSubpath()
            c.fill(play, with: .color(.white))
            c.stroke(play, with: .color(.white), style: Self.round(3))

        case .months:
            outline(c, 42, 52, 48, 62, turn: -0.05)
            card(c, mix(42, 60), mix(52, 48), 48, 62, turn: mix(-0.05, 0.2), Self.ink)

        case .clean:
            var ring = Path()
            ring.addArc(center: CGPoint(x: 50, y: 50), radius: 36, startAngle: .degrees(-90),
                        endAngle: .degrees(-90 + 360 * Double(max(p, 0.001))), clockwise: false)
            c.stroke(ring, with: .linearGradient(Gradient(colors: [Self.ink[0], Self.ink[1]]), startPoint: CGPoint(x: 15, y: 15),
                                                 endPoint: CGPoint(x: 85, y: 85)), style: Self.round(5))
            var mark = Path()
            mark.move(to: CGPoint(x: 35, y: 51))
            mark.addLine(to: CGPoint(x: 46, y: 62))
            mark.addLine(to: CGPoint(x: 66, y: 39))
            c.stroke(mark.trimmedPath(from: 0, to: p), with: .color(Theme.ink), style: Self.round(6))
        }
    }
}
