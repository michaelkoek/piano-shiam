import PianoCore
import QuartzCore
import SwiftUI

/// One stage of a song (D34): the sheet alone by default, or the sheet with the keyboard
/// below it (toggle, remembered; D35). The step to play is highlighted, the song waits for it,
/// played notes turn green, and the run ends with the % of steps cleared first time.
struct StagePlayView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var play: PlayModel
    @AppStorage("stageShowsKeyboard") private var showsKeyboard = false

    init(song: Song, stage: Stage) { _play = State(initialValue: PlayModel(song: song, stage: stage)) }

    var body: some View {
        VStack(spacing: 0) {
            controls.frame(height: 44)
            SheetView(play: play, maxScale: 1.7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.sheet)
                .overlay(alignment: .top) { wrongChip }
            if showsKeyboard {
                Theme.felt.frame(height: 5)
                KeyboardView(layout: { KeyLayout(range: keyRange, size: $0) }, styles: play.waitKeyStyles,
                             onPress: { play.pressKey($0) }, onRelease: { play.releaseKey($0) })
                    .frame(height: 95)
                Theme.walnut.frame(height: 18)
            }
        }
        .ignoresSafeArea(.container, edges: showsKeyboard ? .bottom : [])
        .background(alignment: .bottom) {
            VStack(spacing: 0) { Theme.sheet; if showsKeyboard { Theme.walnut.frame(height: 118) } }.ignoresSafeArea()
        }
        .overlay {
            if let r = play.result {
                ResultCard(summary: r, title: "\(play.song.title) · \(play.stage?.name ?? "")", onAgain: { play.restart() }, onDone: { dismiss() })
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
        .persistentSystemOverlays(.hidden)
        .task {
            await play.start(app: app)
            #if DEBUG
            // Screenshot hook: `-autoSkipStage YES` skips through the stage to show the result card.
            if UserDefaults.standard.bool(forKey: "autoSkipStage") { while play.result == nil, play.current != nil { play.skip() } }
            #endif
        }
        .onDisappear { play.stop() }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: { Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)) }
                .buttonStyle(CapsuleButtonStyle())
                .accessibilityLabel("Back")
            VStack(alignment: .leading, spacing: 0) {
                Text(play.song.title).font(Theme.serif(16)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.ink2).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(progressText).font(Theme.rounded(15, weight: .semibold)).foregroundStyle(Theme.ink2).monospacedDigit()
            Button("I played it") { play.skip() }
                .buttonStyle(CapsuleButtonStyle())
                .fixedSize()
                .disabled(play.result != nil)
            Button { showsKeyboard.toggle() } label: { Image(systemName: showsKeyboard ? "pianokeys.inverse" : "pianokeys") }
                .buttonStyle(CapsuleButtonStyle(prominent: showsKeyboard))
                .accessibilityLabel(showsKeyboard ? "Hide keyboard" : "Show keyboard")
            Button { play.restart() } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(CapsuleButtonStyle())
                .accessibilityLabel("Start again")
            MicMeter(snapshot: app.snapshot, running: app.isRunning).fixedSize()
        }
        .padding(.horizontal, 10)
        .background(Theme.paper)
    }

    private var keyRange: ClosedRange<Int> { KeyLayout.range(for: play.song.midiRange ?? 60...72) }

    private var subtitle: String {
        if let m = play.micState { return m }
        let bar = play.current?.bar(beatsPerBar: play.song.beatsPerBar) ?? play.barCount
        return "\(play.stage?.name ?? "") · bar \(bar)"
    }

    /// Steps done of the stage.
    private var progressText: String { "\(min(play.stepIndex, play.steps.count)) / \(play.steps.count)" }

    @ViewBuilder private var wrongChip: some View {
        if let w = play.wrongNote {
            Text("✕ \(Pitch.name(midi: w))")
                .font(Theme.rounded(15, weight: .bold)).foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(Theme.wrong))
                .padding(.top, 6)
                .transition(.opacity)
                .accessibilityLabel("Wrong key, \(Pitch.name(midi: w))")
        }
    }
}
