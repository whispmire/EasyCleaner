import SwiftUI

/// Pick (violet, finds the best photo) and Zip (blue, compresses), drawn from the outlines of
/// design/logo.png. Everything is a function of time, so the pictures move, blink and react.
/// design/mascots.html is the same drawing in a browser.
enum MascotScene {
    case logo, duplicates, similar, screenshots, live, videos, months, clean
}

/// Animated picture. `interactive`: the eyes follow the finger and a tap makes the heroes jump.
struct MascotView: View {
    let scene: MascotScene
    var interactive = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var look: CGPoint?
    @State private var tapped = Date.distantPast
    @State private var visible = true

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !visible)) { timeline in
                Canvas { ctx, size in
                    let side = min(size.width, size.height)
                    ctx.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
                    ctx.scaleBy(x: side / 100, y: side / 100)
                    // Reduced motion: one good-looking frame.
                    let t = reduceMotion ? 1 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                    let since = timeline.date.timeIntervalSince(tapped)
                    if since >= 0, since < 0.9 {
                        ctx.translateBy(x: 0, y: -abs(sin(since * 7)) * 12 * (1 - since / 0.9))
                    }
                    MascotArt(t: t, look: look).draw(scene, in: ctx)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 2)
                .onChanged { v in look = Self.direction(v.location, in: geo.size) }
                .onEnded { _ in look = nil }, including: interactive ? .all : .none)
            .simultaneousGesture(TapGesture().onEnded {
                tapped = Date()
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            }, including: interactive ? .all : .none)
        }
        .allowsHitTesting(interactive)
        .accessibilityHidden(true)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private static func direction(_ p: CGPoint, in size: CGSize) -> CGPoint {
        let half = max(min(size.width, size.height) / 2, 1)
        let dx = (p.x - size.width / 2) / half, dy = (p.y - size.height / 2) / half
        let length = max((dx * dx + dy * dy).squareRoot(), 1)
        return CGPoint(x: dx / length, y: dy / length)
    }
}

/// Card at the top of a section: living picture plus a line of text.
struct SectionHero: View {
    let scene: MascotScene
    let title: String
    let text: String

    var body: some View {
        HStack(spacing: 14) {
            MascotView(scene: scene, interactive: true).frame(width: 104, height: 104)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .card()
    }
}

/// Rows shrink a little under the finger.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - Drawing

private struct MascotArt {
    enum Hero { case pick, zip }
    enum Mark { case none, check, play }

    let t: Double
    let look: CGPoint?

    // MARK: Outlines, in the coordinates of design/logo.png

    static let body = outline("M 108 590 C 108 500 165 442 250 431 L 590 399 C 720 390 800 450 812 575 L 837 1030 C 840 1110 790 1160 738 1160 C 695 1160 680 1137 630 1137 C 580 1137 560 1166 505 1166 C 445 1166 430 1127 365 1127 C 305 1127 290 1161 235 1161 C 165 1161 108 1105 108 1030 Z")
    static let smallHill = outline("M 80 1018 L 235 905 C 270 878 300 876 335 898 L 520 1010 L 520 1200 L 80 1200 Z")
    static let bigHill = outline("M 80 1118 C 260 1090 370 990 370 990 L 540 830 C 585 795 625 793 670 825 L 860 962 L 860 1200 L 80 1200 Z")
    static let logoZip = outline("M 372 395 C 420 230 490 132 620 132 C 650 132 665 137 690 144 L 1030 245 C 1115 275 1155 350 1148 440 L 1070 1030 C 1060 1110 1000 1153 940 1153 C 890 1153 870 1128 820 1130 L 600 1130 L 330 600 Z")
    static let logoZipHill = outline("M 700 890 L 920 700 C 955 668 990 668 1025 702 L 1180 836 L 1180 1200 L 700 1200 Z")
    static let checkMark = outline("M 585 1020 L 642 1073 L 747 960")
    static let playMark = outline("M 610 950 L 610 1080 L 720 1015 Z")

    /// Minimal SVG path reader: absolute M, L, C, Z separated by spaces.
    private static func outline(_ s: String) -> Path {
        var path = Path()
        var numbers: [CGFloat] = []
        var command = ""
        func p(_ i: Int) -> CGPoint { CGPoint(x: numbers[i], y: numbers[i + 1]) }
        for token in s.split(separator: " ") {
            if let n = Double(token) {
                numbers.append(CGFloat(n))
                switch (command, numbers.count) {
                case ("M", 2): path.move(to: p(0)); numbers = []
                case ("L", 2): path.addLine(to: p(0)); numbers = []
                case ("C", 6): path.addCurve(to: p(4), control1: p(0), control2: p(2)); numbers = []
                default: break
                }
            } else {
                command = String(token)
                numbers = []
                if command == "Z" { path.closeSubpath() }
            }
        }
        return path
    }

    // MARK: Colours

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    private static let cyan = rgb(0x74EFFF), gold = rgb(0xFFCF3F), ink = rgb(0x060F52), blush = rgb(0xEFD9F8)

    private static func gradient(_ colors: [UInt32], _ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat)) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: colors.map(rgb)), startPoint: CGPoint(x: a.0, y: a.1), endPoint: CGPoint(x: b.0, y: b.1))
    }

    private static func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    private static func round(_ width: CGFloat, dash: [CGFloat] = []) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash)
    }

    // MARK: Time

    private func wave(_ period: Double, _ offset: Double = 0) -> CGFloat {
        CGFloat(sin((t / period + offset) * 2 * .pi))
    }

    private func blink(_ offset: Double = 0) -> CGFloat {
        let u = (t + offset).truncatingRemainder(dividingBy: 3.7)
        return u < 0.16 ? CGFloat(sin(u / 0.16 * .pi)) : 0
    }

    private func gaze(_ x: CGFloat, _ y: CGFloat) -> CGPoint { look ?? CGPoint(x: x, y: y) }

    // MARK: Heroes

    private func eye(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, tilt: Double,
                     look: CGPoint, blink: CGFloat) {
        var c = c
        c.translateBy(x: x, y: y)
        c.rotate(by: .radians(tilt))
        let h = max(ry * (1 - blink), 5)
        let white = Path(ellipseIn: CGRect(x: -rx, y: -h, width: 2 * rx, height: 2 * h))
        c.fill(white, with: .color(.white))
        c.clip(to: white)
        let px = rx * 0.52, py = ry * 0.44
        c.fill(Path(ellipseIn: CGRect(x: look.x * rx * 0.62 - px, y: look.y * ry * 0.55 - py, width: 2 * px, height: 2 * py)),
               with: .color(Self.ink))
    }

    private func figure(_ c: GraphicsContext, _ hero: Hero, look: CGPoint, blink: CGFloat) {
        var inside = c
        inside.clip(to: Self.body)
        if hero == .pick {
            inside.fill(Self.body, with: Self.gradient([0x14126B, 0x2B108A, 0x4D10C4], (250, 450), (830, 900)))
            inside.fill(Self.smallHill, with: Self.gradient([0xA060FF, 0x5A20D6], (0, 880), (0, 1160)))
            inside.fill(Self.bigHill, with: Self.gradient([0xBB78FF, 0x7A3DF0, 0x4C18C4], (0, 800), (0, 1160)))
        } else {
            inside.fill(Self.body, with: Self.gradient([0x0B62FF, 0x0A4FE8, 0x0066FF], (250, 400), (830, 1160)))
            inside.fill(Self.smallHill, with: Self.gradient([0x22C8FF, 0x0070FF], (0, 880), (0, 1160)))
            inside.fill(Self.bigHill, with: Self.gradient([0x74EFFF, 0x04BEFF, 0x0068FF], (0, 800), (0, 1160)))
        }
        eye(c, 384, 641, 67, 88, tilt: 0, look: look, blink: blink)
        eye(c, 545, 603, 67, 88, tilt: 0, look: look, blink: blink)
        c.fill(Self.circle(722, 772, 39), with: .color(Self.blush))
    }

    /// `x`, `y` is the centre and `size` the height, in a 100 x 100 scene.
    private func hero(_ c: GraphicsContext, _ kind: Hero, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, turn: CGFloat = 0,
                      look: CGPoint, blink: CGFloat, stretch: CGSize = CGSize(width: 1, height: 1), opacity: Double = 1,
                      mark: Mark = .none, outline: CGFloat = 0) {
        var c = c
        c.opacity *= opacity
        c.translateBy(x: x, y: y)
        c.rotate(by: .radians(Double(turn)))
        let s = size / 765
        c.scaleBy(x: s * stretch.width, y: s * stretch.height)
        c.translateBy(x: -472, y: -782)
        if outline > 0 { c.stroke(Self.body, with: .color(.white), style: Self.round(outline / s)) }
        figure(c, kind, look: look, blink: blink)
        switch mark {
        case .none: break
        case .check: c.stroke(Self.checkMark, with: .color(.white), style: Self.round(52))
        case .play:
            c.fill(Self.playMark, with: .color(.white))
            c.stroke(Self.playMark, with: .color(.white), style: Self.round(30))
        }
    }

    private func logo(_ c: GraphicsContext, look: CGPoint) {
        var c = c
        c.translateBy(x: 50, y: 50 + wave(3.2) * 1.2)
        c.scaleBy(x: 88 / 1070, y: 88 / 1070)
        c.translateBy(x: -628, y: -650)

        var back = c
        back.translateBy(x: 760, y: 1150)
        back.rotate(by: .radians(Double(wave(3.2)) * 0.03))
        back.translateBy(x: -760, y: -1150)
        var inside = back
        inside.clip(to: Self.logoZip)
        inside.fill(Self.logoZip, with: Self.gradient([0x0066FF, 0x084BE6, 0x0066FF], (420, 200), (1150, 1100)))
        inside.fill(Self.logoZipHill, with: Self.gradient([0x7DF0FF, 0x06C0FF, 0x0068FF], (0, 675), (0, 1100)))
        eye(back, 728, 311, 62, 84, tilt: 0.2, look: look, blink: blink())
        eye(back, 872, 361, 62, 84, tilt: 0.2, look: look, blink: blink())
        back.fill(Self.circle(1033, 625, 38), with: .color(Self.blush))
        inside.stroke(Self.body, with: .color(.white), style: Self.round(48))

        figure(c, .pick, look: look, blink: blink())
        c.stroke(Self.checkMark, with: .color(.white), style: Self.round(52))
    }

    // MARK: Props

    private func star(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, opacity: Double = 1) {
        var c = c
        c.opacity *= opacity
        var path = Path()
        for i in 0..<10 {
            let angle = -Double.pi / 2 + Double(i) * .pi / 5
            let q = i % 2 == 0 ? r : r * 0.48
            let p = CGPoint(x: x + q * CGFloat(cos(angle)), y: y + q * CGFloat(sin(angle)))
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        c.fill(path, with: .color(Self.gold))
        c.stroke(path, with: .color(Self.gold), style: Self.round(r * 0.3))
    }

    private func badge(_ c: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, keep: Bool, opacity: Double) {
        var c = c
        c.opacity *= opacity
        c.fill(Self.circle(x, y, r), with: .color(Self.rgb(keep ? 0x2ECC71 : 0xFF4D5E)))
        var p = Path()
        if keep {
            p.move(to: CGPoint(x: x - r * 0.42, y: y + r * 0.02))
            p.addLine(to: CGPoint(x: x - r * 0.1, y: y + r * 0.34))
            p.addLine(to: CGPoint(x: x + r * 0.45, y: y - r * 0.32))
        } else {
            p.move(to: CGPoint(x: x - r * 0.35, y: y - r * 0.35))
            p.addLine(to: CGPoint(x: x + r * 0.35, y: y + r * 0.35))
            p.move(to: CGPoint(x: x + r * 0.35, y: y - r * 0.35))
            p.addLine(to: CGPoint(x: x - r * 0.35, y: y + r * 0.35))
        }
        c.stroke(p, with: .color(.white), style: Self.round(r * 0.24))
    }

    // MARK: Scenes

    func draw(_ scene: MascotScene, in c: GraphicsContext) {
        switch scene {
        case .logo:
            logo(c, look: gaze(wave(5) * 0.7, 0.1))

        case .duplicates:   // a copy keeps peeking out from behind Pick
            let o = wave(3) * 3
            hero(c, .pick, 61 + o, 45, 60, turn: 0.16 + o * 0.01, look: gaze(-0.7, 0.3), blink: blink(1), opacity: 0.55, outline: 3)
            hero(c, .pick, 42 - o * 0.4, 54, 64, look: gaze(0.7, -0.3), blink: blink(), mark: .check, outline: 4)

        case .similar:      // three alike, one gets the star
            hero(c, .zip, 24, 58, 44, turn: -0.2, look: gaze(0.6, -0.2), blink: blink(1), opacity: 0.9)
            hero(c, .zip, 77, 58, 44, turn: 0.2, look: gaze(-0.8, -0.2), blink: blink(2), opacity: 0.9)
            let y = wave(2.4) * 2
            hero(c, .pick, 50, 57 + y, 58, look: gaze(0, -0.8), blink: blink(), outline: 4)
            star(c, 50, 16 + y * 1.4, 8)

        case .screenshots:  // viewfinder around Pick
            hero(c, .pick, 50, 51, 52, look: gaze(wave(4) * 0.8, 0), blink: blink(), outline: 3)
            var frame = c
            frame.translateBy(x: 50, y: 50)
            frame.scaleBy(x: 1 + wave(2.2) * 0.05, y: 1 + wave(2.2) * 0.05)
            var corner = Path()
            corner.move(to: CGPoint(x: -41, y: -25))
            corner.addLine(to: CGPoint(x: -41, y: -33))
            corner.addQuadCurve(to: CGPoint(x: -33, y: -41), control: CGPoint(x: -41, y: -41))
            corner.addLine(to: CGPoint(x: -25, y: -41))
            for _ in 0..<4 {
                frame.rotate(by: .degrees(90))
                frame.stroke(corner, with: .color(Self.cyan), style: Self.round(5))
            }

        case .live:         // the Live Photo rings turn around Zip
            var rings = c
            rings.translateBy(x: 50, y: 50)
            var pulse = rings
            pulse.opacity *= 0.55 + 0.35 * Double(wave(2))
            pulse.stroke(Self.circle(0, 0, 38), with: .color(Self.gold), lineWidth: 3)
            rings.rotate(by: .radians(t * 0.5))
            rings.stroke(Self.circle(0, 0, 46), with: .color(Self.gold), style: Self.round(3, dash: [0.1, 7.928]))
            hero(c, .zip, 50, 51, 46, look: gaze(wave(2.5) * 0.7, wave(2.5, 0.25) * 0.7), blink: blink())

        case .videos:       // Zip gets squeezed
            let w = max(0, wave(2.6)), q = w * w
            hero(c, .zip, 50, 50, 66, look: gaze(0, q * 0.6), blink: max(q * 0.5, blink()),
                 stretch: CGSize(width: 1 + q * 0.1, height: 1 - q * 0.26), mark: .play)
            for d: CGFloat in [-1, 1] {
                let y = 50 + d * (44 - q * 9)
                var arrow = Path()
                arrow.move(to: CGPoint(x: 38, y: y + d * 5))
                arrow.addLine(to: CGPoint(x: 50, y: y - d * 3))
                arrow.addLine(to: CGPoint(x: 62, y: y + d * 5))
                c.stroke(arrow, with: .color(Self.cyan), style: Self.round(5))
            }

        case .months:       // Pick sways between "delete" and "keep"
            let a = wave(3.4)
            var swing = c
            swing.translateBy(x: 50, y: 92)
            swing.rotate(by: .radians(Double(a) * 0.2))
            swing.translateBy(x: -50, y: -92)
            hero(swing, .pick, 50, 50, 54, look: gaze(a, 0.1), blink: blink(), outline: 3)
            badge(c, 13, 58, 11, keep: false, opacity: 0.45 + Double(max(0, -a)) * 0.55)
            badge(c, 87, 58, 11, keep: true, opacity: 0.45 + Double(max(0, a)) * 0.55)

        case .clean:        // both celebrate
            hero(c, .zip, 67, 50 - abs(wave(1.8)) * 5, 48, turn: 0.12, look: gaze(-0.4, -0.3), blink: 0)
            hero(c, .pick, 36, 56 - abs(wave(1.8, 0.25)) * 5, 54, look: gaze(0.4, -0.3), blink: blink(), mark: .check, outline: 4)
            let stars: [(Double, Double, Double, Double)] = [(14, 20, 5, 0), (88, 16, 6, 0.3), (52, 12, 4, 0.6)]
            for (x, y, r, o) in stars {
                let k = Double(wave(1.6, o))
                star(c, CGFloat(x), CGFloat(y), CGFloat(r * (1 + 0.2 * k)), opacity: 0.6 + 0.4 * k)
            }
        }
    }
}
