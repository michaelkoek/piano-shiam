import PianoCore
import QuartzCore
import SwiftUI

/// Play screen, Recital Stand layout (DESIGN "Layout of the play screen"):
/// controls 44 · staff 168 · falling lane 72 · felt 5 · keys 95 · lip 18.
struct PlayView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var play: PlayModel
    private let initialMode: PlayModel.Mode

    init(song: Song, mode: PlayModel.Mode = .wait) {
        _play = State(initialValue: PlayModel(song: song))
        initialMode = mode
    }

    private var keyRange: ClosedRange<Int> { KeyLayout.range(for: play.song.midiRange ?? 60...72) }

    var body: some View {
        VStack(spacing: 0) {
            ControlsBar(play: play, onBack: { dismiss() })
                .frame(height: 44)
            // Game: a small sheet and a tall falling lane (SPEC "Modes": sheet small, falling notes on).
            SheetView(play: play, minScale: play.mode == .game ? 0.55 : 1)
                .frame(height: play.mode == .game ? 92 : nil)
                .frame(maxHeight: play.mode == .game ? 92 : .infinity)
                .background(Theme.sheet)
                .overlay(alignment: .topTrailing) {
                    // Listen mode: how closely the sound follows the sheet (Phase 2 pass check).
                    if play.mode == .listen, let s = play.syncText {
                        Text(s).font(Theme.rounded(11, weight: .medium)).foregroundStyle(Theme.ink3).padding(.trailing, 12).padding(.top, 4)
                    }
                }
            LaneView(play: play, range: keyRange)
                .frame(height: play.mode == .game ? nil : 72)
                .frame(maxHeight: play.mode == .game ? .infinity : 72)
                .background(Theme.fall)
            Theme.felt.frame(height: 5)
            TimelineView(.animation(paused: play.mode == .wait)) { _ in
                KeyboardView(layout: { KeyLayout(range: keyRange, size: $0) }, styles: keyStyles(beat: play.displayBeat(at: CACurrentMediaTime())),
                             onPress: { play.pressKey($0) }, onRelease: { play.releaseKey($0) })
            }
            .frame(height: 95)
            Theme.walnut.frame(height: 18)
        }
        // The walnut lip holds the home indicator (DESIGN), so the staff gets its full 168 pt.
        .ignoresSafeArea(.container, edges: .bottom)
        .background(alignment: .bottom) {
            // Walnut cheeks fill the corners outside the safe area.
            VStack(spacing: 0) { Theme.paper; Theme.walnut.frame(height: 118) }.ignoresSafeArea()
        }
        .overlay {
            if let r = play.result {
                ResultCard(summary: r, title: play.song.title, onAgain: { play.restart() }, onDone: { dismiss() },
                           onBar: { play.practiceBar($0) })
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
        .persistentSystemOverlays(.hidden)
        .task {
            await play.start(app: app)
            if initialMode != .wait { play.setMode(initialMode) }
            // Debug/screenshot hook: `-openMode listen|practice` starts a run straight away.
            if let m = UserDefaults.standard.string(forKey: "openMode").flatMap({ PlayModel.Mode(rawValue: $0.capitalized) }) {
                play.setMode(m)
                if m != .wait { play.togglePlay() }
            }
        }
        .onDisappear { play.stop() }
    }

    private func keyStyles(beat: Double) -> [Int: KeyStyle] {
        var s: [Int: KeyStyle] = [:]
        switch play.mode {
        case .wait:
            return play.waitKeyStyles
        case .game:
            break // SPEC: no key hints in the Game, only right/wrong flashes
        case .listen, .practice:
            // Key hints: the next notes outlined, notes due now filled (Listen: what is sounding).
            for t in play.song.tracks where play.mode == .listen || play.hands.contains(t.hand) {
                for n in t.notes {
                    if n.start > beat, n.start - beat <= 1 { s[n.midi] = s[n.midi] ?? KeyStyle(kind: .next, hand: t.hand, finger: n.finger) }
                    if n.start <= beat + 0.05, beat < n.start + n.dur - 0.05, beat >= 0 { s[n.midi] = KeyStyle(kind: .now, hand: t.hand, finger: n.finger) }
                }
            }
        }
        for (m, f) in play.flashes { s[m] = KeyStyle(kind: f == .correct ? .correct : .wrong) }
        return s
    }
}

extension PlayModel {
    /// Wait mode keys: the step to play filled, the step after it outlined, plus right/wrong flashes.
    var waitKeyStyles: [Int: KeyStyle] {
        var s: [Int: KeyStyle] = [:]
        if let n = next { for i in n.items { s[i.midi] = KeyStyle(kind: .next, hand: i.hand, finger: i.finger) } }
        if let c = current {
            for i in c.items where !played.contains(i.midi) { s[i.midi] = KeyStyle(kind: .now, hand: i.hand, finger: i.finger) }
        }
        for (m, f) in flashes { s[m] = KeyStyle(kind: f == .correct ? .correct : .wrong) }
        return s
    }
}

private struct ControlsBar: View {
    @Environment(AppModel.self) private var app
    let play: PlayModel
    var onBack: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) { Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)) }
                .buttonStyle(CapsuleButtonStyle())
                .accessibilityLabel("Back")
            VStack(alignment: .leading, spacing: 0) {
                Text(play.song.title).font(Theme.serif(16)).foregroundStyle(Theme.ink).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.ink2).lineLimit(1)
                }
            }
            .frame(minWidth: 70, maxWidth: 190, alignment: .leading)
            .layoutPriority(-1)
            Spacer(minLength: 4)
            Picker("Mode", selection: Binding(get: { play.mode }, set: { play.setMode($0) })) {
                ForEach(PlayModel.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 236)
            .fixedSize()
            Menu {
                ForEach(PlayModel.tempos, id: \.self) { t in
                    Button("\(Int(t))%") { play.setTempo(t) }
                }
            } label: { Text("\(Int(play.tempoPercent))%").font(Theme.rounded(15)).fixedSize() }
                .buttonStyle(CapsuleButtonStyle())
                .fixedSize()
                .accessibilityLabel("Tempo \(Int(play.tempoPercent)) percent")
            if play.songHands.count > 1 {
                Menu {
                    Button("Right hand") { play.setHands([.right]) }
                    Button("Left hand") { play.setHands([.left]) }
                    Button("Both hands") { play.setHands([.left, .right]) }
                } label: { Text(handsLabel).font(.system(size: 15, weight: .semibold)).fixedSize() }
                    .buttonStyle(CapsuleButtonStyle())
                    .fixedSize()
            }
            Button { play.toggleLoopEditing() } label: { Image(systemName: play.loop != nil ? "repeat.circle.fill" : "repeat") }
                .buttonStyle(CapsuleButtonStyle(prominent: play.isEditingLoop))
                .accessibilityLabel(play.loop != nil ? "Clear loop" : "Set loop")
            if play.mode == .wait {
                Button("I played it") { play.skip() }
                    .buttonStyle(CapsuleButtonStyle())
                    .fixedSize()
                    .disabled(play.result != nil)
            } else {
                Button { play.togglePlay() } label: { Image(systemName: play.isRunning ? "pause.fill" : "play.fill") }
                    .buttonStyle(CapsuleButtonStyle(prominent: !play.isRunning))
                    .accessibilityLabel(play.isRunning ? "Pause" : "Play")
            }
            Button { play.restart() } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(CapsuleButtonStyle())
                .accessibilityLabel("Start again")
            MicMeter(snapshot: app.snapshot, running: app.isRunning).fixedSize()
        }
        .padding(.horizontal, 10)
        .background(Theme.paper)
    }

    private var handsLabel: String {
        play.hands == [.right] ? "R" : play.hands == [.left] ? "L" : "L+R"
    }

    private var subtitle: String {
        if play.isEditingLoop { return play.loopStartBar == nil ? "Tap the first bar of the loop" : "Tap the last bar of the loop" }
        if let m = play.micState { return m }
        let bar = play.bar(at: max(0, play.displayBeat(at: CACurrentMediaTime())))
        return "\(play.mode.rawValue) · bar \(bar) of \(play.barCount)"
    }
}

/// Live level plus the note the microphone hears (DESIGN "mic meter").
struct MicMeter: View {
    var snapshot: LiveSnapshot
    var running: Bool

    var body: some View {
        let rms = snapshot.frame?.estimate?.rms ?? 0
        let level = running ? max(0, min(1, (20 * log10(max(rms, 1e-6)) + 60) / 50)) : 0
        HStack(spacing: 5) {
            Image(systemName: running ? "mic.fill" : "mic.slash").font(.system(size: 12)).foregroundStyle(Theme.ink2)
            Capsule().fill(Theme.line).frame(width: 22, height: 6)
                .overlay(alignment: .leading) { Capsule().fill(Theme.ink2).frame(width: 22 * level, height: 6) }
            Text(snapshot.currentNote.map(Pitch.name(midi:)) ?? "–")
                .font(Theme.rounded(15)).foregroundStyle(Theme.ink).frame(minWidth: 34, alignment: .leading)
        }
        .padding(.horizontal, 9)
        .frame(height: 34)
        .background(Capsule().fill(Theme.chip))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(running ? "Microphone hears \(snapshot.currentNote.map(Pitch.name(midi:)) ?? "nothing")" : "Microphone off")
    }
}

/// Wait: now / next bars over their keys. Listen and Practice: notes fall towards the keys over
/// the next two beats. The waiting chip sits at the far left, away from the active columns.
private struct LaneView: View {
    let play: PlayModel
    let range: ClosedRange<Int>

    var body: some View {
        GeometryReader { geo in
            let k = KeyLayout(range: range, size: geo.size)
            ZStack(alignment: .topLeading) {
                TimelineView(.animation(paused: play.mode == .wait)) { _ in
                    let beat = play.displayBeat(at: CACurrentMediaTime())
                    Canvas { ctx, size in
                        if play.mode == .wait { waitLane(&ctx, k, size) } else { fallingLane(&ctx, k, size, beat) }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                if play.mode == .game, play.streak >= 3 {
                    Text("Streak \(play.streak)")
                        .font(Theme.rounded(13, weight: .bold)).foregroundStyle(Theme.ink2)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Capsule().fill(Theme.chip))
                        .padding(6)
                        .accessibilityLabel("\(play.streak) notes in a row")
                }
                if let c = play.current {
                    let waiting = c.items.filter { !play.played.contains($0.midi) }.map { Pitch.name(midi: $0.midi) }.joined(separator: " + ")
                    Text("Waiting for \(waiting)")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink2)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Capsule().fill(Theme.chip))
                        .padding(6)
                        .opacity(waiting.isEmpty ? 0 : 1)
                }
            }
        }
    }

    private func waitLane(_ ctx: inout GraphicsContext, _ k: KeyLayout, _ size: CGSize) {
        do {
            if let n = play.next {
                for i in n.items {
                    guard let c = k.column(i.midi) else { continue }
                    let p = Path(roundedRect: CGRect(x: c.x + 3, y: 6, width: c.width - 6, height: 22), cornerRadius: 5)
                    ctx.fill(p, with: .color(Theme.handKey(i.hand).opacity(0.16)))
                    ctx.stroke(p, with: .color(Theme.handKey(i.hand)), lineWidth: 3)
                }
            }
            if let c = play.current {
                for i in c.items where !play.played.contains(i.midi) {
                    guard let col = k.column(i.midi) else { continue }
                    let r = CGRect(x: col.x + 3, y: 32, width: col.width - 6, height: size.height - 34)
                    ctx.fill(Path(roundedRect: r, cornerRadius: 5), with: .color(Theme.handKey(i.hand)))
                    if let f = i.finger {
                        ctx.draw(Text("\(f)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white), at: CGPoint(x: r.midX, y: r.midY))
                    }
                }
            }
        }
    }

    private func fallingLane(_ ctx: inout GraphicsContext, _ k: KeyLayout, _ size: CGSize, _ beat: Double) {
        // Game: notes fall for 2 seconds whatever the tempo, so fast songs do not crowd the lane.
        let horizon = play.mode == .game ? 2.0 / play.secondsPerBeat : 2.0
        let perBeat = size.height / horizon
        if play.mode == .game { drawHitLine(&ctx, size) }
        for t in play.song.tracks where play.mode == .listen || play.hands.contains(t.hand) {
            for (i, n) in t.notes.enumerated() where n.start < beat + horizon && n.start + n.dur > beat {
                guard let c = k.column(n.midi) else { continue }
                let bottom = size.height - CGFloat(n.start - beat) * perBeat
                let top = size.height - CGFloat(n.start + n.dur - beat) * perBeat
                guard bottom > 8 else { continue } // just entering: nothing to show yet
                let r = CGRect(x: c.x + 3, y: max(0, top), width: c.width - 6, height: max(4, min(size.height, bottom) - max(0, top) - 2))
                let look = play.look(of: NoteKey(hand: t.hand, index: i))
                let col: Color
                switch look {
                case .verdict(.perfect): col = Theme.perfect
                case .verdict(.good): col = Theme.good
                case .verdict(.early), .verdict(.late): col = Theme.late
                case .verdict: col = Theme.miss
                default: col = Theme.handKey(t.hand)
                }
                ctx.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(col))
                if play.mode == .game, case .hand = look, let f = n.finger, r.height >= 16, c.width >= 14 {
                    ctx.draw(Text("\(f)").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.white),
                             at: CGPoint(x: r.midX, y: r.maxY - 8))
                }
            }
        }
        if play.mode == .game { drawPops(&ctx, k, size) }
    }

    /// Where the falling notes meet the keys.
    private func drawHitLine(_ ctx: inout GraphicsContext, _ size: CGSize) {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: size.height - 1)); p.addLine(to: CGPoint(x: size.width, y: size.height - 1))
        ctx.stroke(p, with: .color(Theme.ink.opacity(0.35)), lineWidth: 2)
    }

    /// Verdicts rise from the hit line over their key and fade (DESIGN: every verdict has its glyph).
    private func drawPops(_ ctx: inout GraphicsContext, _ k: KeyLayout, _ size: CGSize) {
        let now = CACurrentMediaTime()
        for p in play.pops {
            let age = now - p.at
            guard age < 0.8, let c = k.column(p.midi) else { continue }
            let (glyph, word, col): (String, String, Color) = switch p.verdict {
            case .perfect: ("✓", "Perfect", Theme.perfect)
            case .good: ("✓", "Good", Theme.goodInk)
            case .early: ("←", "Early", Theme.late)
            case .late: ("→", "Late", Theme.late)
            case .wrong: ("✕", "Wrong", Theme.wrong)
            case .notHeard: ("–", "Missed", Theme.miss)
            }
            var g = ctx
            g.opacity = 1 - max(0, age - 0.4) / 0.4
            let y = size.height - 22 - CGFloat(age) * 30
            let disc = CGRect(x: c.x + c.width / 2 - 10, y: y - 10, width: 20, height: 20)
            if p.verdict == .good {
                g.fill(Path(ellipseIn: disc), with: .color(Theme.fall))
                g.stroke(Path(ellipseIn: disc.insetBy(dx: 1, dy: 1)), with: .color(col), lineWidth: 2)
            } else {
                g.fill(Path(ellipseIn: disc), with: .color(col))
            }
            g.draw(Text(glyph).font(.system(size: 13, weight: .heavy)).foregroundStyle(p.verdict == .good ? col : .white), at: CGPoint(x: disc.midX, y: disc.midY))
            g.draw(Text(word).font(.system(size: 11, weight: .bold)).foregroundStyle(col), at: CGPoint(x: disc.midX, y: disc.minY - 8))
        }
    }
}

/// End of a run. Brass is allowed here (DESIGN principle 2: Home and Results only).
/// Scored runs add stars (Game), the stats and a per-bar heat strip whose bars open as a loop.
struct ResultCard: View {
    let summary: PlayModel.ResultSummary
    let title: String
    var onAgain: () -> Void
    var onDone: () -> Void
    var onBar: ((Int) -> Void)?

    var body: some View {
        ZStack {
            Theme.ink.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 10) {
                if let stars = summary.stars { StarRow(stars: stars) }
                Text(summary.headline).font(Theme.serif(26)).foregroundStyle(Theme.ink)
                Text(title).font(Theme.serif(16, weight: .regular).italic()).foregroundStyle(Theme.ink2)
                HStack(spacing: 22) {
                    ForEach(Array(summary.stats.enumerated()), id: \.offset) { _, s in
                        VStack(spacing: 2) {
                            Text(s.0).font(Theme.rounded(s.0.count > 6 ? 17 : 22, weight: .bold)).foregroundStyle(Theme.brass)
                            Text(s.1).font(.system(size: 12)).foregroundStyle(Theme.ink2)
                        }
                    }
                }
                if let note = summary.starsNote {
                    Text(note).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                } else if let best = summary.bestStars, let stars = summary.stars, best > stars {
                    Text("Best: \(best) star\(best == 1 ? "" : "s")").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
                if let score = summary.score, !score.bars.isEmpty {
                    HeatStrip(bars: score.bars, onBar: onBar)
                }
                HStack(spacing: 12) {
                    Button("Play again", action: onAgain).buttonStyle(CapsuleButtonStyle())
                    Button("Done", action: onDone).buttonStyle(CapsuleButtonStyle(prominent: true))
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 18)
            .frame(maxWidth: 640)
            .background(RoundedRectangle(cornerRadius: 22).fill(Theme.card).shadow(color: .black.opacity(0.15), radius: 20, y: 8))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.brass.opacity(0.5), lineWidth: 1.5))
        }
    }
}

/// Three stars, earned ones in brass (SPEC: 1 at 70%, 2 at 85%, 3 at 95%).
struct StarRow: View {
    let stars: Int
    var size: CGFloat = 26

    var body: some View {
        HStack(spacing: size * 0.25) {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: i < stars ? "star.fill" : "star")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(i < stars ? Theme.brass : Theme.line)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stars) of 3 stars")
    }
}

/// Where the mistakes were: one cell per bar in verdict colours (SPEC "Run result").
/// Tapping a bar opens it as a loop in Practice mode.
struct HeatStrip: View {
    let bars: [RunScore.Bar]
    var onBar: ((Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                ForEach(bars, id: \.number) { b in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color(b.heat))
                        .frame(height: 22)
                        .frame(maxWidth: 28)
                        .contentShape(Rectangle())
                        .onTapGesture { if b.heat != nil { onBar?(b.number) } }
                        .accessibilityElement()
                        .accessibilityLabel("Bar \(b.number): \(b.notes == 0 ? "no notes" : "\(b.hits) of \(b.notes) right")")
                        .accessibilityAddTraits(onBar != nil && b.heat != nil ? .isButton : [])
                }
            }
            Text(onBar == nil ? "Bars from first to last" : "Tap a bar to practise it in a loop")
                .font(.system(size: 11)).foregroundStyle(Theme.ink3)
        }
    }

    private func color(_ h: RunScore.Bar.Heat?) -> Color {
        switch h {
        case .clean: Theme.perfect
        case .mostly: Theme.good
        case .shaky: Theme.late
        case .poor: Theme.wrong
        case nil: Theme.chip
        }
    }
}
