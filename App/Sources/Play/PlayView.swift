import PianoCore
import SwiftUI

/// Wait-mode play screen, Recital Stand layout (DESIGN "Layout of the play screen"):
/// controls 44 · note strip (the staff arrives in Phase 2) · falling lane 72 · felt 5 · keys 95 · lip 18.
struct PlayView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var play: PlayModel

    init(song: Song) { _play = State(initialValue: PlayModel(song: song)) }

    private var keyRange: ClosedRange<Int> { KeyLayout.range(for: play.song.midiRange ?? 60...72) }

    var body: some View {
        VStack(spacing: 0) {
            ControlsBar(play: play, onBack: { dismiss() })
                .frame(height: 44)
            NoteStrip(play: play)
                .frame(maxHeight: .infinity)
                .background(Theme.sheet)
            LaneView(play: play, range: keyRange)
                .frame(height: 72)
                .background(Theme.fall)
            Theme.felt.frame(height: 5)
            KeyboardView(layout: { KeyLayout(range: keyRange, size: $0) }, styles: keyStyles,
                         onPress: { play.pressKey($0) }, onRelease: { play.releaseKey($0) })
                .frame(height: 95)
            Theme.walnut.frame(height: 18)
        }
        .background(alignment: .bottom) {
            // Walnut cheeks fill the corners outside the safe area.
            VStack(spacing: 0) { Theme.paper; Theme.walnut.frame(height: 118) }.ignoresSafeArea()
        }
        .overlay { if let s = play.summary { ResultCard(summary: s, title: play.song.title, onAgain: { play.restart() }, onDone: { dismiss() }) } }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
        .persistentSystemOverlays(.hidden)
        .task { await play.start(app: app) }
        .onDisappear { play.stop() }
    }

    private var keyStyles: [Int: KeyStyle] {
        var s: [Int: KeyStyle] = [:]
        if let n = play.next {
            for i in n.items { s[i.midi] = KeyStyle(kind: .next, hand: i.hand, finger: i.finger) }
        }
        if let c = play.current {
            for i in c.items where !play.played.contains(i.midi) { s[i.midi] = KeyStyle(kind: .now, hand: i.hand, finger: i.finger) }
        }
        for (m, f) in play.flashes { s[m] = KeyStyle(kind: f == .correct ? .correct : .wrong) }
        return s
    }
}

private struct ControlsBar: View {
    @Environment(AppModel.self) private var app
    let play: PlayModel
    var onBack: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onBack) { Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)) }
                .buttonStyle(CapsuleButtonStyle())
                .accessibilityLabel("Back")
            VStack(alignment: .leading, spacing: 0) {
                Text(play.song.title).font(Theme.serif(17)).foregroundStyle(Theme.ink).lineLimit(1)
                Text("Wait mode · bar \(play.bar) of \(play.barCount)").font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
            Spacer(minLength: 8)
            if let m = play.micState {
                Text(m).font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
            Button("I played it") { play.skip() }
                .buttonStyle(CapsuleButtonStyle())
                .disabled(play.summary != nil)
            Button { play.restart() } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(CapsuleButtonStyle())
                .accessibilityLabel("Start again")
            MicMeter(snapshot: app.snapshot, running: app.isRunning)
        }
        .padding(.horizontal, 12)
        .background(Theme.paper)
    }
}

/// Live level plus the note the microphone hears (DESIGN "mic meter"): builds trust and makes
/// detection problems obvious.
struct MicMeter: View {
    var snapshot: LiveSnapshot
    var running: Bool

    var body: some View {
        let rms = snapshot.frame?.estimate?.rms ?? 0
        let level = running ? max(0, min(1, (20 * log10(max(rms, 1e-6)) + 60) / 50)) : 0
        HStack(spacing: 6) {
            Image(systemName: running ? "mic.fill" : "mic.slash").font(.system(size: 13)).foregroundStyle(Theme.ink2)
            Capsule().fill(Theme.line).frame(width: 34, height: 6)
                .overlay(alignment: .leading) { Capsule().fill(Theme.ink2).frame(width: 34 * level, height: 6) }
            Text(snapshot.currentNote.map(Pitch.name(midi:)) ?? "–")
                .font(Theme.rounded(16)).foregroundStyle(Theme.ink).frame(minWidth: 38, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(Capsule().fill(Theme.chip))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(running ? "Microphone hears \(snapshot.currentNote.map(Pitch.name(midi:)) ?? "nothing")" : "Microphone off")
    }
}

/// The steps of the song in order, the current one under a playhead at one third of the width.
/// Stands in for the staff until Phase 2; follows the now / next / later grammar.
private struct NoteStrip: View {
    let play: PlayModel
    private let spacing: CGFloat = 64

    var body: some View {
        GeometryReader { geo in
            let head = geo.size.width / 3
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Theme.ink.opacity(0.12)).frame(width: 2).offset(x: head - 1)
                ForEach(play.steps) { step in
                    StepChip(step: step, state: state(of: step), result: play.results[step.id], played: play.played)
                        .frame(width: spacing)
                        .position(x: head + CGFloat(step.id - play.stepIndex) * spacing, y: geo.size.height / 2)
                }
                if play.current == nil, play.summary == nil {
                    Text("Done").font(Theme.serif(22)).foregroundStyle(Theme.ink2).position(x: head, y: geo.size.height / 2)
                }
            }
            .animation(.easeOut(duration: 0.22), value: play.stepIndex)
            .clipped()
        }
    }

    private func state(of step: PlayStep) -> StepChip.State {
        if step.id < play.stepIndex { return .done }
        if step.id == play.stepIndex { return .now }
        if step.id == play.stepIndex + 1 { return .next }
        return .later
    }
}

private struct StepChip: View {
    enum State { case done, now, next, later }
    let step: PlayStep
    let state: State
    let result: PlayModel.StepResult?
    let played: Set<Int>

    var body: some View {
        VStack(spacing: 6) {
            ForEach(step.items.reversed(), id: \.midi) { item in
                VStack(spacing: 4) {
                    Text(Pitch.name(midi: item.midi))
                        .font(Theme.rounded(state == .now ? 20 : 15, weight: state == .now ? .bold : .medium))
                        .foregroundStyle(state == .later || state == .done ? Theme.ink2 : Theme.ink)
                    disc(for: item)
                }
            }
        }
        .opacity(state == .done ? 0.75 : 1)
    }

    @ViewBuilder private func disc(for item: PlayStep.Item) -> some View {
        let color = Theme.hand(item.hand)
        let finger = item.finger.map(String.init) ?? ""
        switch state {
        case .now where played.contains(item.midi):
            verdictDisc(.firstTry)
        case .now:
            Text(finger).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Circle().fill(color))
        case .next:
            Text(finger).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(color)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.handSoft(item.hand)))
                .overlay(Circle().stroke(color, lineWidth: 3))
        case .later:
            Text(finger).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(Theme.ink2).frame(width: 26, height: 26)
        case .done:
            verdictDisc(result ?? .skipped)
        }
    }

    /// Every verdict has its own glyph (DESIGN principle 3).
    @ViewBuilder private func verdictDisc(_ r: PlayModel.StepResult) -> some View {
        switch r {
        case .firstTry:
            Image(systemName: "checkmark").font(.system(size: 12, weight: .black)).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Circle().fill(Theme.perfect))
        case .retried:
            Image(systemName: "checkmark").font(.system(size: 12, weight: .black)).foregroundStyle(Theme.goodInk)
                .frame(width: 26, height: 26).overlay(Circle().stroke(Theme.good, lineWidth: 3))
        case .skipped:
            Image(systemName: "minus").font(.system(size: 12, weight: .black)).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(Circle().fill(Theme.miss))
        }
    }
}

/// Now / next bars right above their keys, with finger numbers. The waiting chip sits at the far
/// left, away from the active columns.
private struct LaneView: View {
    let play: PlayModel
    let range: ClosedRange<Int>

    var body: some View {
        GeometryReader { geo in
            let k = KeyLayout(range: range, size: geo.size)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    if let n = play.next {
                        for i in n.items {
                            guard let c = k.column(i.midi) else { continue }
                            let r = CGRect(x: c.x + 3, y: 6, width: c.width - 6, height: 22)
                            let p = Path(roundedRect: r, cornerRadius: 5)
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
                                ctx.draw(Text("\(f)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white),
                                         at: CGPoint(x: r.midX, y: r.midY))
                            }
                        }
                    }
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
}

/// End of the run. Brass is allowed here (DESIGN principle 2: Home and Results only).
private struct ResultCard: View {
    let summary: WaitModeSession.Summary
    let title: String
    var onAgain: () -> Void
    var onDone: () -> Void

    var body: some View {
        ZStack {
            Theme.ink.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(headline).font(Theme.serif(28)).foregroundStyle(Theme.ink)
                Text(title).font(Theme.serif(17, weight: .regular).italic()).foregroundStyle(Theme.ink2)
                HStack(spacing: 28) {
                    stat("\(summary.firstTry)/\(summary.steps)", "right first time")
                    stat("\(summary.wrongPresses)", "wrong keys")
                    stat("\(summary.skipped)", "skipped")
                }
                HStack(spacing: 12) {
                    Button("Play again", action: onAgain).buttonStyle(CapsuleButtonStyle())
                    Button("Done", action: onDone).buttonStyle(CapsuleButtonStyle(prominent: true))
                }
            }
            .padding(28)
            .background(RoundedRectangle(cornerRadius: 22).fill(Theme.card).shadow(color: .black.opacity(0.15), radius: 20, y: 8))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.brass.opacity(0.5), lineWidth: 1.5))
        }
    }

    private var headline: String {
        switch summary.accuracy {
        case 0.95...: "Beautifully played"
        case 0.8...: "Well played"
        default: "Song complete"
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(Theme.rounded(26, weight: .bold)).foregroundStyle(Theme.brass)
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.ink2)
        }
    }
}
