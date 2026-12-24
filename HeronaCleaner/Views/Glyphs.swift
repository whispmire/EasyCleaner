import SwiftUI

/// Section pictograms cut from the logo itself: the slanted photo with mountains, lake and sun, the film
/// strip and the spark. Black and white, the sun is the only colour. They play one short motion when
/// they appear and again on tap, then stay still.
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

/// Scenes are 100 x 100, `p` goes from 0 to 1 during the motion. The photo is drawn in the
/// coordinates of design/logo.png.
private struct GlyphArt {
    let p: CGFloat
    let paper: Color

    private static let frame = outline("M 190 884 L 240 690 C 262 575 272 455 365 426 L 744 311 L 828 768 Z")
    private static let peak = outline("M 257 665 L 428 510 L 657 686 C 570 645 500 610 450 565 C 475 615 505 648 548 674 C 510 658 470 640 445 619 C 415 645 380 668 328 687 C 385 648 420 600 424 538 Z")
    private static let smallPeak = outline("M 588 628 L 664 567 L 802 671 C 750 652 705 625 673 597 C 685 622 700 640 723 656 C 698 645 678 632 662 618 L 616 648 Z")
    private static let peakBody = outline("M 257 665 L 428 510 L 657 686 L 657 760 L 257 760 Z")
    private static let smallPeakBody = outline("M 588 628 L 664 567 L 802 671 L 802 760 L 520 760 Z")
    private static let smallPeakRidge = outline("M 588 628 L 664 567 L 802 671")

    /// Minimal SVG path reader: absolute M, L, C, Z separated by spaces.
    private static func outline(_ s: String) -> Path {
        var path = Path()
        var n: [CGFloat] = []
        var command = ""
        for token in s.split(separator: " ") {
            guard let value = Double(token) else {
                command = String(token)
                n = []
                if command == "Z" { path.closeSubpath() }
                continue
            }
            n.append(CGFloat(value))
            if command == "C" {
                guard n.count == 6 else { continue }
                path.addCurve(to: CGPoint(x: n[4], y: n[5]), control1: CGPoint(x: n[0], y: n[1]), control2: CGPoint(x: n[2], y: n[3]))
            } else {
                guard n.count == 2 else { continue }
                let point = CGPoint(x: n[0], y: n[1])
                if command == "M" { path.move(to: point) } else { path.addLine(to: point) }
            }
            n = []
        }
        return path
    }

    private func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }

    private static func ellipse(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: 2 * rx, height: 2 * ry))
    }

    private static func soft(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineJoin: .round) }

    private func placed(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, turn: CGFloat = 0) -> GraphicsContext {
        var c = c
        c.translateBy(x: x, y: y)
        c.rotate(by: .radians(Double(turn)))
        return c
    }

    // MARK: Parts of the logo

    /// Mountains, lake and the sun behind them. `rise`: 0 hidden, 1 as in the logo.
    private func landscape(_ c: GraphicsContext, ink: Color, back: Color, rise: CGFloat) {
        c.fill(Self.ellipse(619, 660 + (521 - 660) * rise, 87, 87), with: .color(Theme.sun))
        c.fill(Self.smallPeakBody, with: .color(back))
        c.stroke(Self.smallPeakRidge, with: .color(back), style: Self.soft(22))
        c.fill(Self.peakBody, with: .color(back))
        c.fill(Self.peak, with: .color(ink))
        c.fill(Self.smallPeak, with: .color(ink))
        c.fill(Self.ellipse(516, 728, 235, 8), with: .color(ink))
        c.fill(Self.ellipse(507, 758, 144, 7), with: .color(ink))
    }

    /// `x`, `y` is the centre and `size` the width. `gap` separates the photo from what lies behind it.
    private func photo(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, turn: CGFloat = 0,
                       plain: Bool = false, gap: CGFloat = 30) {
        var c = placed(c, x, y, turn: turn)
        c.scaleBy(x: size / 600, y: size / 600)
        c.translateBy(x: -509, y: -598)
        if gap > 0 { c.stroke(Self.frame, with: .color(paper), style: Self.soft(gap * 2 + 16)) }
        c.fill(Self.frame, with: .color(Theme.ink))
        c.stroke(Self.frame, with: .color(Theme.ink), style: Self.soft(16))
        guard !plain else { return }
        c.clip(to: Self.frame)
        landscape(c, ink: .white, back: Theme.ink, rise: 1)
    }

    private func spark(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        guard r > 0.2 else { return }
        let k = r * 0.16
        var path = Path()
        path.move(to: CGPoint(x: x, y: y - r))
        path.addQuadCurve(to: CGPoint(x: x + r, y: y), control: CGPoint(x: x + k, y: y - k))
        path.addQuadCurve(to: CGPoint(x: x, y: y + r), control: CGPoint(x: x + k, y: y + k))
        path.addQuadCurve(to: CGPoint(x: x - r, y: y), control: CGPoint(x: x - k, y: y + k))
        path.addQuadCurve(to: CGPoint(x: x, y: y - r), control: CGPoint(x: x - k, y: y - k))
        c.fill(path, with: .color(Theme.ink))
    }

    /// Film strip that widens to the right, like the one under the photo in the logo.
    private static func strip(_ x: CGFloat, width: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: x, y: 25))
        path.addLine(to: CGPoint(x: x + width, y: 20))
        path.addLine(to: CGPoint(x: x + width, y: 80))
        path.addLine(to: CGPoint(x: x, y: 75))
        path.closeSubpath()
        return path
    }

    // MARK: Scenes

    func draw(_ glyph: Glyph, in c: GraphicsContext) {
        switch glyph {
        case .duplicates:
            photo(c, mix(46, 63), mix(56, 37), 62, plain: true, gap: 0)
            photo(c, mix(50, 41), mix(52, 60), 66)

        case .similar:
            photo(c, mix(50, 27), mix(56, 54), 48, turn: -0.30 * p, plain: true, gap: 0)
            photo(c, mix(50, 74), mix(56, 58), 48, turn: 0.24 * p, plain: true, gap: 22)
            photo(c, 50, 57, 62)
            spark(c, 80, 19, 15 * max(0, (p - 0.5) / 0.5))

        case .screenshots:
            photo(c, 50, 51, 54, gap: 0)
            let d = mix(33, 43)
            var corner = Path()
            corner.move(to: CGPoint(x: -d, y: -d + 15))
            corner.addLine(to: CGPoint(x: -d, y: -d))
            corner.addLine(to: CGPoint(x: -d + 15, y: -d))
            for i in 0..<4 {
                placed(c, 50, 50, turn: CGFloat(i) * .pi / 2).stroke(corner, with: .color(Theme.ink), lineWidth: 5)
            }

        case .live:
            c.fill(Self.ellipse(50, 50, 15, 15), with: .color(Theme.sun))
            let ring = mix(17, 27)
            c.stroke(Self.ellipse(50, 50, ring, ring), with: .color(Theme.ink), lineWidth: 5)
            var ray = Path()
            ray.move(to: CGPoint(x: 0, y: -38))
            ray.addLine(to: CGPoint(x: 0, y: -44))
            for i in 0..<16 {
                placed(c, 50, 50, turn: p * .pi / 4 + CGFloat(i) * .pi / 8).stroke(ray, with: .color(Theme.ink), lineWidth: 5)
            }

        case .videos:       // the original length stays as a dashed outline
            let left: CGFloat = 7, w = mix(86, 58)
            c.stroke(Self.strip(left, width: 86), with: .color(Theme.ink.opacity(0.3)), style: StrokeStyle(lineWidth: 2.5, dash: [4, 4]))
            let film = Self.strip(left, width: w)
            c.fill(film, with: .color(Theme.ink))
            c.stroke(film, with: .color(Theme.ink), style: Self.soft(3))
            for i in 0..<5 {
                let along = (CGFloat(i) + 0.5) / 5
                for y in [32 - 5 * along, 68 + 5 * along] {
                    let hole = CGRect(x: left + w * along - 2.8, y: y - 2.8, width: 5.6, height: 5.6)
                    c.fill(Path(roundedRect: hole, cornerRadius: 1.2), with: .color(.white))
                }
            }
            let middle = left + w / 2
            var play = Path()
            play.move(to: CGPoint(x: middle - 6, y: 40))
            play.addLine(to: CGPoint(x: middle - 6, y: 60))
            play.addLine(to: CGPoint(x: middle + 11, y: 50))
            play.closeSubpath()
            c.fill(play, with: .color(.white))

        case .months:
            photo(c, 40, 54, 60, plain: true, gap: 0)
            photo(c, mix(40, 62), mix(54, 47), 60, turn: 0.26 * p)

        case .clean:        // sunrise
            var view = placed(c, 50, 54)
            view.scaleBy(x: 0.155, y: 0.155)
            view.translateBy(x: -530, y: -625)
            landscape(view, ink: Theme.ink, back: paper, rise: p)
            spark(c, 22, 24, 11 * max(0, (p - 0.6) / 0.4))
        }
    }
}
