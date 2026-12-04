import PianoCore
import QuartzCore
import SwiftUI

/// Grand staff drawn from the song's `Notation` (DESIGN "Staff" band). Horizontal position is
/// proportional to time and the playhead is fixed at a third of the width; the score moves under
/// it at the transport's beat, read at draw time, so the picture follows the audio clock.
struct SheetView: View {
    let play: PlayModel
    /// Up to how much larger than the 168 pt band the staff may be drawn (stage play fills the screen).
    var maxScale: CGFloat = 1
    /// Down to how much smaller it may be drawn (the Game shows a small sheet; SPEC "Modes").
    var minScale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static let clefWidth: CGFloat = 124
    nonisolated static let space: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation) { _ in
                let beat = play.displayBeat(at: CACurrentMediaTime())
                Canvas { ctx, size in
                    let k = scale(for: size)
                    ctx.scaleBy(x: k, y: k)
                    let g = Geometry(size: CGSize(width: size.width / k, height: size.height / k), beatsPerBar: play.song.beatsPerBar)
                    drawActive(&ctx, g, beat)
                    drawLoop(&ctx, g, beat)
                    drawStaves(&ctx, g)
                    drawBars(&ctx, g, beat)
                    drawRests(&ctx, g, beat)
                    drawChords(&ctx, g, beat)
                    drawPlayhead(&ctx, g, beat)
                    drawClefColumn(&ctx, g)
                    drawCountIn(&ctx, g, beat)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { p in
                let k = scale(for: geo.size)
                let g = Geometry(size: CGSize(width: geo.size.width / k, height: geo.size.height / k), beatsPerBar: play.song.beatsPerBar)
                let b = play.displayBeat(at: CACurrentMediaTime()) + (p.x / k - g.playhead) / g.perBeat
                play.tapBar(play.bar(at: b))
            }
            .accessibilityElement()
            .accessibilityLabel("Sheet music, bar \(play.bar(at: play.displayBeat(at: CACurrentMediaTime()))) of \(play.barCount)")
        }
    }

    private func scale(for size: CGSize) -> CGFloat { max(minScale, min(maxScale, size.height / 168)) }

    // MARK: Geometry

    struct Geometry {
        let size: CGSize
        let top: CGFloat
        let playhead: CGFloat
        let perBeat: CGFloat
        init(size: CGSize, beatsPerBar: Double) {
            self.size = size
            top = max(0, (size.height - 168) / 2)
            playhead = max(SheetView.clefWidth + 50, size.width / 3)
            // About two bars visible (SPEC "Phone-specific layout").
            perBeat = max(40, (size.width - SheetView.clefWidth) / CGFloat(2 * beatsPerBar))
        }
        // Room for C6 above the treble staff and C2 (two ledger lines) below the bass staff.
        var trebleBottom: CGFloat { top + 72 }
        var bassBottom: CGFloat { top + 142 }
        func bottom(_ c: Notation.Clef) -> CGFloat { c == .treble ? trebleBottom : bassBottom }
        func y(_ step: Int, _ c: Notation.Clef) -> CGFloat { bottom(c) - CGFloat(step) * SheetView.space / 2 }
        func x(_ b: Double, now: Double) -> CGFloat { playhead + CGFloat(b - now) * perBeat }
        func visible(_ x: CGFloat) -> Bool { x > SheetView.clefWidth - 40 && x < size.width + 40 }
    }

    // MARK: Drawing

    private func color(_ look: PlayModel.NoteLook) -> Color {
        switch look {
        case .hand(let h): Theme.hand(h)
        case .dim: Theme.ink3
        case .ink: Theme.staff
        case .active(let h): Theme.hand(h)
        case .verdict(let v):
            switch v {
            case .perfect: Theme.perfect
            case .good: Theme.goodInk
            case .early, .late: Theme.late
            case .wrong: Theme.wrong
            case .notHeard: Theme.miss
            }
        }
    }

    private func drawStaves(_ ctx: inout GraphicsContext, _ g: Geometry) {
        var p = Path()
        for c in [Notation.Clef.treble, .bass] {
            for i in 0..<5 {
                let y = g.y(i * 2, c)
                p.move(to: CGPoint(x: 8, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
            }
        }
        ctx.stroke(p, with: .color(Theme.staff), lineWidth: 1)
    }

    private func drawBars(_ ctx: inout GraphicsContext, _ g: Geometry, _ now: Double) {
        for (i, b) in play.notation.barlines.enumerated() {
            let x = g.x(b, now: now) - 16
            guard g.visible(x) else { continue }
            var p = Path()
            p.move(to: CGPoint(x: x, y: g.y(8, .treble))); p.addLine(to: CGPoint(x: x, y: g.y(0, .bass)))
            let last = i == play.notation.barlines.count - 1
            ctx.stroke(p, with: .color(Theme.staff), lineWidth: last ? 3 : 1)
            if !last {
                ctx.draw(Text("\(i + 1)").font(.system(size: 11, design: .serif).italic()).foregroundStyle(Theme.ink2),
                         at: CGPoint(x: x + 3, y: g.y(8, .treble) - 9), anchor: .leading)
            }
        }
    }

    private func drawLoop(_ ctx: inout GraphicsContext, _ g: Geometry, _ now: Double) {
        guard let loop = play.loop else {
            if let first = play.loopStartBar {
                let x0 = g.x(Double(first - 1) * play.song.beatsPerBar, now: now) - 16
                let x1 = g.x(Double(first) * play.song.beatsPerBar, now: now) - 16
                ctx.fill(Path(CGRect(x: x0, y: g.top + 22, width: x1 - x0, height: 132)), with: .color(Theme.ink.opacity(0.08)))
            }
            return
        }
        let x0 = g.x(loop.lowerBound, now: now) - 16, x1 = g.x(loop.upperBound, now: now) - 16
        let r = CGRect(x: x0, y: g.top + 22, width: x1 - x0, height: 132)
        ctx.fill(Path(r), with: .color(Theme.ink.opacity(0.06)))
        var edges = Path()
        for x in [x0, x1] { edges.move(to: CGPoint(x: x, y: r.minY)); edges.addLine(to: CGPoint(x: x, y: r.maxY)) }
        ctx.stroke(edges, with: .color(Theme.ink2), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
    }

    private func drawRests(_ ctx: inout GraphicsContext, _ g: Geometry, _ now: Double) {
        for r in play.notation.rests {
            var x = g.x(r.beat, now: now)
            if r.value == nil { x = g.x(r.beat + r.dur / 2, now: now) - 16 } // whole-bar rest in the middle of the bar
            guard g.visible(x) else { continue }
            drawRest(&ctx, r.value?.kind, x: x, g: g, clef: r.clef)
        }
    }

    /// Rests drawn as shapes (the Unicode rest symbols are missing from the iOS fonts).
    private func drawRest(_ ctx: inout GraphicsContext, _ kind: Notation.Value.Kind?, x: CGFloat, g: Geometry, clef: Notation.Clef) {
        let s = SheetView.space
        let ink = GraphicsContext.Shading.color(Theme.ink2)
        switch kind {
        case nil, .whole: // hangs from the 4th line
            ctx.fill(Path(CGRect(x: x - s * 0.6, y: g.y(6, clef), width: s * 1.2, height: s * 0.5)), with: ink)
        case .half: // sits on the middle line
            ctx.fill(Path(CGRect(x: x - s * 0.6, y: g.y(4, clef) - s * 0.5, width: s * 1.2, height: s * 0.5)), with: ink)
        case .quarter:
            let top = g.y(7, clef)
            var p = Path()
            p.move(to: CGPoint(x: x - s * 0.25, y: top))
            p.addLine(to: CGPoint(x: x + s * 0.35, y: top + s * 0.9))
            p.addLine(to: CGPoint(x: x - s * 0.2, y: top + s * 1.5))
            p.addLine(to: CGPoint(x: x + s * 0.35, y: top + s * 2.2))
            p.addQuadCurve(to: CGPoint(x: x - s * 0.05, y: top + s * 3.0), control: CGPoint(x: x - s * 0.55, y: top + s * 2.3))
            ctx.stroke(p, with: ink, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        case .eighth, .sixteenth:
            let flags = kind == .sixteenth ? 2 : 1
            let top = g.y(6, clef)
            var stem = Path()
            stem.move(to: CGPoint(x: x + s * 0.4, y: top))
            stem.addLine(to: CGPoint(x: x - s * 0.1, y: top + s * (1.6 + CGFloat(flags - 1))))
            ctx.stroke(stem, with: ink, lineWidth: 1.6)
            for f in 0..<flags {
                let y = top + CGFloat(f) * s
                ctx.fill(Path(ellipseIn: CGRect(x: x - s * 0.45, y: y - s * 0.1, width: s * 0.45, height: s * 0.45)), with: ink)
                var hook = Path()
                hook.move(to: CGPoint(x: x - s * 0.25, y: y + s * 0.3))
                hook.addQuadCurve(to: CGPoint(x: x + s * 0.4, y: y + CGFloat(0)), control: CGPoint(x: x + s * 0.1, y: y + s * 0.4))
                ctx.stroke(hook, with: ink, lineWidth: 1.6)
            }
        }
    }

    private func drawChords(_ ctx: inout GraphicsContext, _ g: Geometry, _ now: Double) {
        let n = play.notation
        let headW: CGFloat = 11.5, headH: CGFloat = 8.6
        // Stem ends, worked out per beam group so beamed stems meet the beam.
        var stemEnd: [Int: CGFloat] = [:]
        for ids in n.beams {
            let group = ids.compactMap { id in n.chords.first { $0.id == id } }
            guard let first = group.first, let last = group.last else { continue }
            let up = first.stem == .up
            func natural(_ c: Notation.Chord) -> CGFloat {
                let ys = c.heads.map { g.y($0.step, c.clef) }
                return up ? ys.min()! - 32 : ys.max()! + 32
            }
            let x0 = g.x(first.beat, now: now), x1 = g.x(last.beat, now: now)
            var y0 = natural(first), y1 = natural(last)
            let slope = max(-0.15, min(0.15, (y1 - y0) / max(1, x1 - x0)))
            y1 = y0 + slope * (x1 - x0)
            // Shift so no stem is shorter than 26.
            for c in group {
                let ys = c.heads.map { g.y($0.step, c.clef) }
                let yOnBeam = y0 + slope * (g.x(c.beat, now: now) - x0)
                let tip = up ? ys.min()! - 26 : ys.max()! + 26
                if up, yOnBeam > tip { y0 -= yOnBeam - tip; y1 -= yOnBeam - tip }
                if !up, yOnBeam < tip { y0 += tip - yOnBeam; y1 += tip - yOnBeam }
            }
            for c in group { stemEnd[c.id] = y0 + slope * (g.x(c.beat, now: now) - x0) }
            guard g.visible(x0) || g.visible(x1) else { continue }
            let col = color(play.look(of: first.heads[0].key))
            let dx: CGFloat = up ? headW / 2 - 0.6 : -headW / 2 + 0.6
            let levels = group.map(\.value.flags).min() ?? 1
            for level in 0..<levels {
                let off = CGFloat(level) * (up ? 7 : -7)
                var beam = Path()
                beam.move(to: CGPoint(x: x0 + dx, y: y0 + off))
                beam.addLine(to: CGPoint(x: x1 + dx, y: y1 + off))
                beam.addLine(to: CGPoint(x: x1 + dx, y: y1 + off + (up ? 4.5 : -4.5)))
                beam.addLine(to: CGPoint(x: x0 + dx, y: y0 + off + (up ? 4.5 : -4.5)))
                beam.closeSubpath()
                ctx.fill(beam, with: .color(col))
            }
        }

        for c in n.chords {
            let x = g.x(c.beat, now: now)
            guard g.visible(x) else { continue }
            let col = color(play.look(of: c.heads[0].key))
            // Ledger lines
            var ledgers = Path()
            for s in c.ledgers {
                let y = g.y(s, c.clef)
                ledgers.move(to: CGPoint(x: x - 11, y: y)); ledgers.addLine(to: CGPoint(x: x + 11, y: y))
            }
            ctx.stroke(ledgers, with: .color(Theme.staff), lineWidth: 1)
            // Heads, accidentals, dots
            for h in c.heads {
                let y = g.y(h.step, c.clef)
                let hc = color(play.look(of: h.key))
                var head = Path(ellipseIn: CGRect(x: -headW / 2, y: -headH / 2, width: headW, height: headH))
                head = head.applying(CGAffineTransform(rotationAngle: -0.35)).applying(CGAffineTransform(translationX: x, y: y))
                if c.value.filled { ctx.fill(head, with: .color(hc)) } else { ctx.stroke(head, with: .color(hc), lineWidth: 2) }
                if let a = h.accidental {
                    let glyph = a == .sharp ? "♯" : a == .flat ? "♭" : "♮"
                    ctx.draw(Text(glyph).font(.system(size: 17)).foregroundStyle(hc), at: CGPoint(x: x - 15, y: y))
                }
                for d in 0..<c.value.dots {
                    let dy: CGFloat = h.step % 2 == 0 ? -SheetView.space / 2 : 0 // dots sit in spaces
                    ctx.fill(Path(ellipseIn: CGRect(x: x + 9 + CGFloat(d) * 5, y: y + dy - 1.7, width: 3.4, height: 3.4)), with: .color(hc))
                }
            }
            // Stem and flags
            if c.value.hasStem {
                let ys = c.heads.map { g.y($0.step, c.clef) }
                let up = c.stem == .up
                let sx = x + (up ? headW / 2 - 0.6 : -headW / 2 + 0.6)
                let from = up ? ys.max()! : ys.min()!
                let to = stemEnd[c.id] ?? (up ? ys.min()! - 32 : ys.max()! + 32)
                var stem = Path()
                stem.move(to: CGPoint(x: sx, y: from)); stem.addLine(to: CGPoint(x: sx, y: to))
                ctx.stroke(stem, with: .color(col), lineWidth: 1.4)
                if c.beam == nil {
                    for f in 0..<c.value.flags {
                        let fy = to + CGFloat(f) * (up ? 7 : -7)
                        var flag = Path()
                        flag.move(to: CGPoint(x: sx, y: fy))
                        flag.addCurve(to: CGPoint(x: sx + 8, y: fy + (up ? 20 : -20)),
                                      control1: CGPoint(x: sx + 1, y: fy + (up ? 8 : -8)),
                                      control2: CGPoint(x: sx + 11, y: fy + (up ? 10 : -10)))
                        ctx.stroke(flag, with: .color(col), lineWidth: 2)
                    }
                }
            }
            // Finger numbers in the hand's row (RH above the treble staff, LH below the bass staff)
            if !c.fingers.isEmpty {
                let y = c.clef == .treble ? g.top + 10 : g.top + 162
                ctx.draw(Text(c.fingers.map(String.init).joined(separator: "\n")).font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.ink2), at: CGPoint(x: x, y: y))
            }
        }
    }

    /// Stage play: a soft band behind the step to play now, the only colour on the page.
    private func drawActive(_ ctx: inout GraphicsContext, _ g: Geometry, _ now: Double) {
        guard play.stage != nil, let step = play.current else { return }
        let x = g.x(step.beat, now: now)
        let hand: Song.Hand = step.items.contains { $0.hand == .right } ? .right : .left
        let r = CGRect(x: x - 17, y: g.top + 16, width: 34, height: 144)
        ctx.fill(Path(roundedRect: r, cornerRadius: 10), with: .color((play.wrongNote != nil ? Theme.wrong : Theme.hand(hand)).opacity(0.12)))
    }

    private func drawPlayhead(_ ctx: inout GraphicsContext, _ g: Geometry, _ now: Double) {
        guard play.stage == nil else { return } // stage play marks the step with a band instead
        var p = Path()
        p.move(to: CGPoint(x: g.playhead, y: g.top + 20)); p.addLine(to: CGPoint(x: g.playhead, y: g.top + 156))
        ctx.stroke(p, with: .color(Theme.ink.opacity(0.28)), lineWidth: 2)
    }

    private func drawClefColumn(_ ctx: inout GraphicsContext, _ g: Geometry) {
        let w = SheetView.clefWidth
        ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: g.size.height)), with: .color(Theme.sheet))
        ctx.fill(Path(CGRect(x: w, y: 0, width: 10, height: g.size.height)),
                 with: .linearGradient(Gradient(colors: [Theme.sheet, Theme.sheet.opacity(0)]), startPoint: CGPoint(x: w, y: 0), endPoint: CGPoint(x: w + 10, y: 0)))
        // Staff lines continue under the clefs.
        var lines = Path()
        for c in [Notation.Clef.treble, .bass] {
            for i in 0..<5 { let y = g.y(i * 2, c); lines.move(to: CGPoint(x: 8, y: y)); lines.addLine(to: CGPoint(x: w, y: y)) }
        }
        ctx.stroke(lines, with: .color(Theme.staff), lineWidth: 1)
        // System line and brace
        var sys = Path()
        sys.move(to: CGPoint(x: 8, y: g.y(8, .treble))); sys.addLine(to: CGPoint(x: 8, y: g.y(0, .bass)))
        ctx.stroke(sys, with: .color(Theme.staff), lineWidth: 1.5)
        // Clefs (Unicode musical symbols)
        ctx.draw(Text("\u{1D11E}").font(.system(size: 50)).foregroundStyle(Theme.staff), at: CGPoint(x: 28, y: g.y(2, .treble) - 6))
        ctx.draw(Text("\u{1D122}").font(.system(size: 36)).foregroundStyle(Theme.staff), at: CGPoint(x: 27, y: g.y(6, .bass) + 3))
        // Key signature
        let key = play.notation.key
        for c in [Notation.Clef.treble, .bass] {
            for (i, s) in Notation.signatureSteps(key, clef: c).enumerated() {
                ctx.draw(Text(key.fifths > 0 ? "♯" : "♭").font(.system(size: 17)).foregroundStyle(Theme.staff),
                         at: CGPoint(x: 52 + CGFloat(i) * 8, y: g.y(s, c)))
            }
        }
        // Time signature
        let ts = play.notation.timeSignature
        let tx = 60 + CGFloat(abs(key.fifths)) * 8 + 10
        for c in [Notation.Clef.treble, .bass] {
            for (num, step) in [(ts.0, 6), (ts.1, 2)] {
                ctx.draw(Text("\(num)").font(.system(size: 22, weight: .heavy, design: .serif)).foregroundStyle(Theme.staff),
                         at: CGPoint(x: tx, y: g.y(step, c)))
            }
        }
    }

    /// Visual metronome during the count-in (SPEC: count-in of one bar, visual always).
    private func drawCountIn(_ ctx: inout GraphicsContext, _ g: Geometry, _ now: Double) {
        guard now < 0, play.isRunning else { return }
        let perBar = Int(play.song.beatsPerBar)
        let current = perBar + Int(now.rounded(.down)) // 0-based beat of the count-in bar
        for i in 0..<perBar {
            let r = CGRect(x: g.playhead + 16 + CGFloat(i) * 22, y: g.top + 2, width: 14, height: 14)
            ctx.fill(Path(ellipseIn: r), with: .color(i <= current ? Theme.ink : Theme.line))
        }
    }
}
