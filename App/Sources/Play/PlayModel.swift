import Foundation
import Observation
import PianoCore
import QuartzCore

/// One Wait-mode run of a song. Merges touch, MIDI and microphone input into the PianoCore
/// `WaitModeSession` and turns its output into what the play screen draws.
@MainActor
@Observable
final class PlayModel {
    enum Flash: Equatable { case correct, wrong }
    enum StepResult: Equatable { case firstTry, retried, skipped }

    let song: Song
    let hands: Set<Song.Hand>
    let steps: [PlayStep]
    private(set) var stepIndex = 0
    /// Notes of the current step already played.
    private(set) var played: Set<Int> = []
    /// Short-lived key colours: green on a right note, red on the key actually played.
    private(set) var flashes: [Int: Flash] = [:]
    /// Per finished step.
    private(set) var results: [Int: StepResult] = [:]
    private(set) var summary: WaitModeSession.Summary?
    private(set) var micState: String?
    private(set) var midiConnected = false
    private(set) var transport: Transport

    @ObservationIgnored private let session: WaitModeSession
    @ObservationIgnored private let touch = TouchSource(clock: { CACurrentMediaTime() })
    @ObservationIgnored private let midi = MIDISource(clock: { CACurrentMediaTime() })
    @ObservationIgnored private var mic: MicrophoneSource?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var flashTokens: [Int: Int] = [:]
    @ObservationIgnored private var startedAudio = false
    @ObservationIgnored private weak var app: AppModel?

    init(song: Song, hands: Set<Song.Hand> = Set(Song.Hand.allCases)) {
        self.song = song
        self.hands = hands
        steps = song.steps(hands: hands)
        session = WaitModeSession(steps: steps)
        transport = Transport(bpm: song.bpm)
        transport.wait(atBeat: steps.first?.beat ?? 0, time: CACurrentMediaTime())
    }

    var current: PlayStep? { steps.indices.contains(stepIndex) ? steps[stepIndex] : nil }
    var next: PlayStep? { steps.indices.contains(stepIndex + 1) ? steps[stepIndex + 1] : nil }
    var bar: Int { current?.bar(beatsPerBar: song.beatsPerBar) ?? Int(song.lengthInBeats / song.beatsPerBar) }
    var barCount: Int { Int((song.lengthInBeats / song.beatsPerBar).rounded(.up)) }

    // MARK: Lifecycle

    func start(app: AppModel) async {
        guard tasks.isEmpty else { return }
        self.app = app
        listen(to: touch.events)
        do { try await midi.start(); listen(to: midi.events) } catch { /* no MIDI: touch and mic still work */ }
        midiConnected = MIDISource.sourceCount > 0

        let wasRunning = app.isRunning
        let m = app.makeMicrophoneSource()
        do {
            try await m.start()
            mic = m
            startedAudio = !wasRunning
            listen(to: m.events)
            micState = nil
        } catch {
            micState = app.permission == .denied ? "Microphone off: use the keys on screen" : "Microphone unavailable"
        }
        pushExpectation()
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        mic?.stop(); mic = nil
        midi.stop()
        touch.stop()
        if startedAudio { app?.stopAudio() }
    }

    private func listen(to stream: AsyncStream<NoteEvent>) {
        tasks.append(Task { [weak self] in
            for await e in stream { self?.handle(e) }
        })
    }

    // MARK: Input

    func pressKey(_ midi: Int) { touch.press(midi) }
    func releaseKey(_ midi: Int) { touch.release(midi) }

    /// "Skip, I played it."
    func skip() { apply(session.skip(at: CACurrentMediaTime())) }

    func restart() {
        session.restart()
        stepIndex = 0; played = []; results = [:]; summary = nil; flashes = [:]
        transport.wait(atBeat: steps.first?.beat ?? 0, time: CACurrentMediaTime())
        pushExpectation()
    }

    private func handle(_ e: NoteEvent) { apply(session.handle(e)) }

    private func apply(_ outputs: [WaitModeSession.Output]) {
        for out in outputs {
            switch out {
            case .correct(let midi, _):
                played.insert(midi)
                flash(midi, .correct)
            case .wrong(let midi, _):
                flash(midi, .wrong)
            case .stepDone(let step, let firstTry, let skipped):
                results[step] = skipped ? .skipped : (firstTry ? .firstTry : .retried)
                stepIndex = session.stepIndex
                played = []
                if let c = current { transport.wait(atBeat: c.beat, time: CACurrentMediaTime()) }
                pushExpectation()
            case .finished(let s):
                summary = s
            }
        }
    }

    private func pushExpectation() { mic?.expect(session.remaining) }

    private func flash(_ midi: Int, _ kind: Flash) {
        flashes[midi] = kind
        let token = (flashTokens[midi] ?? 0) + 1
        flashTokens[midi] = token
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(kind == .wrong ? 700 : 450))
            guard let self, self.flashTokens[midi] == token else { return }
            self.flashes[midi] = nil
        }
    }
}
