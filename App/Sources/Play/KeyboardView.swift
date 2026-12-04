import PianoCore
import SwiftUI

/// Geometry shared by the keys and the lane, so lane bars line up with their keys.
struct KeyLayout {
    let range: ClosedRange<Int>
    let size: CGSize
    let whites: [Int]

    init(range: ClosedRange<Int>, size: CGSize) {
        self.range = range
        self.size = size
        whites = range.filter(Pitch.isWhiteKey)
    }

    var whiteWidth: CGFloat { size.width / CGFloat(max(1, whites.count)) }

    /// Horizontal extent of a key.
    func column(_ midi: Int) -> (x: CGFloat, width: CGFloat)? {
        if Pitch.isWhiteKey(midi) {
            guard let i = whites.firstIndex(of: midi) else { return nil }
            return (CGFloat(i) * whiteWidth, whiteWidth)
        }
        guard let left = whites.firstIndex(of: midi - 1) else { return nil }
        let w = whiteWidth * 0.58
        return (CGFloat(left + 1) * whiteWidth - w / 2, w)
    }

    func key(at p: CGPoint, height: CGFloat) -> Int? {
        if p.y < height * 0.62 {
            for m in range where !Pitch.isWhiteKey(m) {
                if let c = column(m), p.x >= c.x, p.x < c.x + c.width { return m }
            }
        }
        let i = Int(p.x / whiteWidth)
        return whites.indices.contains(i) ? whites[i] : nil
    }

    /// Whole octaves from a C that cover every note of the song: at least 2, at most 4
    /// (SPEC "Key view": 2 to 3 octaves; a two-hand piece like the Minuet needs 4).
    static func range(for notes: ClosedRange<Int>) -> ClosedRange<Int> {
        var lo = (notes.lowerBound / 12) * 12
        if notes.upperBound - lo < 12 { lo -= 12 } // short span: centre it in two octaves
        let octaves = max(2, min(4, (notes.upperBound - lo) / 12 + 1))
        lo = max(21, lo)
        return lo...min(108, lo + 12 * octaves)
    }
}

/// How a key should look right now (DESIGN principle 4: now / next / later, plus verdicts).
struct KeyStyle {
    enum Kind { case plain, now, next, correct, wrong }
    var kind: Kind = .plain
    var hand: Song.Hand = .right
    var finger: Int?
}

/// The keyboard band: ivory keys with C labels. Taps play notes through the touch source.
struct KeyboardView: View {
    var layout: (CGSize) -> KeyLayout
    var styles: [Int: KeyStyle]
    var onPress: (Int) -> Void
    var onRelease: (Int) -> Void
    @State private var pressed: Int?

    var body: some View {
        GeometryReader { geo in
            let k = layout(geo.size)
            Canvas { ctx, size in
                // White keys
                for m in k.whites {
                    guard let c = k.column(m) else { continue }
                    let r = CGRect(x: c.x + 0.5, y: 0, width: c.width - 1, height: size.height)
                    let path = Path(roundedRect: r, cornerSize: CGSize(width: 4, height: 4), style: .continuous)
                    let s = styles[m] ?? KeyStyle()
                    ctx.fill(path, with: .color(Theme.keyW))
                    draw(s, in: r, path: path, ctx: &ctx, black: false)
                    ctx.stroke(path, with: .color(Theme.keyEdge), lineWidth: 1)
                    if m % 12 == 0, s.kind == .plain {
                        ctx.draw(Text(Pitch.name(midi: m)).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.keyLabel),
                                 at: CGPoint(x: r.midX, y: size.height - 11))
                    }
                }
                // Black keys
                for m in k.range where !Pitch.isWhiteKey(m) {
                    guard let c = k.column(m) else { continue }
                    let r = CGRect(x: c.x, y: 0, width: c.width, height: size.height * 0.62)
                    let path = Path(roundedRect: r, cornerSize: CGSize(width: 3, height: 3), style: .continuous)
                    ctx.fill(path, with: .linearGradient(Gradient(colors: [Theme.keyB2, Theme.keyB]),
                                                          startPoint: CGPoint(x: r.midX, y: r.minY), endPoint: CGPoint(x: r.midX, y: r.maxY)))
                    draw(styles[m] ?? KeyStyle(), in: r, path: path, ctx: &ctx, black: true)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let m = k.key(at: v.location, height: geo.size.height)
                    guard m != pressed else { return }
                    if let p = pressed { onRelease(p) }
                    pressed = m
                    if let m { onPress(m) }
                }
                .onEnded { _ in
                    if let p = pressed { onRelease(p) }
                    pressed = nil
                })
            .accessibilityElement()
            .accessibilityLabel("Piano keys")
        }
    }

    private func draw(_ s: KeyStyle, in r: CGRect, path: Path, ctx: inout GraphicsContext, black: Bool) {
        let disc = min(18, r.width - 6)
        let discRect = CGRect(x: r.midX - disc / 2, y: r.maxY - disc - (black ? 8 : 14), width: disc, height: disc)
        switch s.kind {
        case .plain:
            break
        case .now:
            ctx.fill(path, with: .color(Theme.handKey(s.hand)))
            if s.hand == .left { hatch(path, r, &ctx) }
            ctx.fill(Path(ellipseIn: discRect), with: .color(.white))
            if let f = s.finger {
                ctx.draw(Text("\(f)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(Theme.handKey(s.hand)),
                         at: CGPoint(x: discRect.midX, y: discRect.midY))
            }
        case .next:
            ctx.fill(path, with: .color(Theme.handKey(s.hand).opacity(0.16)))
            ctx.stroke(path.offsetBy(dx: 0, dy: 0), with: .color(Theme.handKey(s.hand)), lineWidth: 3)
            ctx.stroke(Path(ellipseIn: discRect.insetBy(dx: 1, dy: 1)), with: .color(Theme.handKey(s.hand)), lineWidth: 2)
        case .correct:
            ctx.fill(path, with: .color(Theme.perfect))
            ctx.fill(Path(ellipseIn: discRect), with: .color(.white))
            ctx.draw(Text(Image(systemName: "checkmark")).font(.system(size: 11, weight: .black)).foregroundStyle(Theme.perfect),
                     at: CGPoint(x: discRect.midX, y: discRect.midY))
        case .wrong:
            ctx.fill(path, with: .color(Theme.wrong))
            ctx.draw(Text(Image(systemName: "xmark")).font(.system(size: 14, weight: .black)).foregroundStyle(.white),
                     at: CGPoint(x: discRect.midX, y: discRect.midY))
        }
    }

    /// Left hand: 45° hatch, so hand is never shown by colour alone (DESIGN principle 3).
    private func hatch(_ path: Path, _ r: CGRect, _ ctx: inout GraphicsContext) {
        var lines = Path()
        var x = r.minX - r.height
        while x < r.maxX {
            lines.move(to: CGPoint(x: x, y: r.maxY)); lines.addLine(to: CGPoint(x: x + r.height, y: r.minY))
            x += 7
        }
        ctx.drawLayer { l in
            l.clip(to: path)
            l.stroke(lines, with: .color(.white.opacity(0.35)), lineWidth: 2)
        }
    }
}
