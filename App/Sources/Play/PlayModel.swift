import Foundation
import Observation
import PianoCore
import QuartzCore

/// One song on the play screen, in Listen, Wait, Practice or Game mode (SPEC "Modes").
/// Merges touch, MIDI and microphone input; owns the Wait session, the Practice judge and the
/// playback driver, and turns their output into what the sheet, lane and keys draw.
@MainActor
@Observable
final class PlayModel {
    enum Mode: String, CaseIterable, Identifiable {
        case listen = "Listen", wait = "Wait", practice = "Practice", game = "Game"
        var id: String { rawValue }
        /// Runs on the clock and judges every note on timing.
        var isScored: Bool { self == .practice || self == .game }
    }
    /// A verdict popping up over its key in the Game lane.
    struct Pop: Equatable { var midi: Int; var verdict: Verdict; var at: Double }
    enum Flash: Equatable { case correct, wrong }
    enum StepResult: Equatable { case firstTry, retried, skipped }
    /// How a note is coloured on the sheet and lane (DESIGN: hand colour until judged, then the verdict).
    enum NoteLook: Equatable {
        case hand(Song.Hand), verdict(Verdict), dim
        /// Stage play (sheet only): plain ink until played; the step to play now in hand colour.
        case ink, active(Song.Hand)
    }

    let song: Song
    /// Set when learning one stage on the sheet alone (D34): Wait mode, limited to the stage.
    let stage: Stage?
    let notation: Notation
    let songHands: Set<Song.Hand>
    static let tempos: [Double] = [50, 60, 75, 90, 100]

    private(set) var mode: Mode = .wait
    private(set) var hands: Set<Song.Hand>
    private(set) var tempoPercent: Double = 100
    private(set) var loop: Range<Double>?
    /// Loop editing: the first bar tapped, waiting for the second.
    private(set) var loopStartBar: Int?
    private(set) var isEditingLoop = false
    private(set) var isRunning = false

    // Wait mode
    private(set) var steps: [PlayStep] = []
    private(set) var stepIndex = 0
    private(set) var played: Set<Int> = []
    private(set) var results: [Int: StepResult] = [:]
    // Practice
    private(set) var verdicts: [NoteKey: Verdict] = [:]
    // Shared display state
    private(set) var flashes: [Int: Flash] = [:]
    /// Keys the app is playing right now (Listen, other hand), lit in hand colour.
    private(set) var sounding: Set<Int> = []
    private(set) var result: ResultSummary?
    private(set) var micState: String?
    /// Stage play: the wrong key just heard, shown as a chip at the playhead (no keyboard on screen).
    private(set) var wrongNote: Int?
    private(set) var syncText: String?
    /// Game: notes in a row played Perfect or Good, and the latest verdicts to pop up.
    private(set) var streak = 0
    private(set) var pops: [Pop] = []

    struct ResultSummary: Equatable {
        var headline: String
        var stats: [(String, String)]
        /// Scored runs (Practice, Game): heat strip, timing and stars.
        var score: RunScore?
        /// Stars earned; nil when the run could not earn them (`starsNote` says why).
        var stars: Int?
        var bestStars: Int?
        var starsNote: String?
        static func == (a: Self, b: Self) -> Bool {
            a.headline == b.headline && a.stats.map(\.0) == b.stats.map(\.0) && a.stats.map(\.1) == b.stats.map(\.1)
                && a.score == b.score && a.stars == b.stars && a.bestStars == b.bestStars && a.starsNote == b.starsNote
        }
    }

    @ObservationIgnored private var session: WaitModeSession
    @ObservationIgnored private var judge: PracticeJudge
    @ObservationIgnored private var stepOfKey: [NoteKey: Int] = [:]
    @ObservationIgnored private let sound = PlaybackEngine()
    @ObservationIgnored private var driver: PlaybackDriver!
    @ObservationIgnored private let touch = TouchSource(clock: { CACurrentMediaTime() })
    @ObservationIgnored private let midi = MIDISource(clock: { CACurrentMediaTime() })
    @ObservationIgnored private var mic: MicrophoneSource?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var practiceLoop: Task<Void, Never>?
    @ObservationIgnored private var flashTokens: [Int: Int] = [:]
    @ObservationIgnored private var startedAudio = false
    @ObservationIgnored private weak var app: AppModel?
    // Wait-mode playhead glide between steps
    @ObservationIgnored private var glide = (from: 0.0, to: 0.0, at: 0.0)
    // Scored runs: what was played, and whether the run can still earn stars (whole song at 100%).
    @ObservationIgnored private var runEvents: [RunRecord.Event] = []
    @ObservationIgnored private var runIsWhole = false

    init(song: Song, stage: Stage? = nil) {
        self.song = song
        self.stage = stage
        notation = Notation(song: song)
        songHands = Set(song.tracks.map(\.hand))
        hands = songHands
        session = WaitModeSession(steps: [])
        judge = PracticeJudge(song: song, hands: songHands)
        let events = PlaybackDriver.Events(
            sounding: { [weak self] m, on in Task { @MainActor in if on { self?.sounding.insert(m) } else { self?.sounding.remove(m) } } },
            finished: { [weak self] in Task { @MainActor in self?.runFinished() } },
            looped: { [weak self] in Task { @MainActor in self?.loopRestarted() } })
        driver = PlaybackDriver(song: song, sound: sound, events: events)
        rebuild()
    }

    // MARK: Derived

    var current: PlayStep? { mode == .wait && steps.indices.contains(stepIndex) ? steps[stepIndex] : nil }
    var next: PlayStep? { mode == .wait && steps.indices.contains(stepIndex + 1) ? steps[stepIndex + 1] : nil }
    var barCount: Int { notation.barlines.count - 1 }
    var secondsPerBeat: Double { 60 / (song.bpm * tempoPercent / 100) }

    /// Playhead position in beats at host time `now` (CACurrentMediaTime).
    func displayBeat(at now: Double) -> Double {
        if mode == .wait {
            let k = min(1, max(0, (now - glide.at) / 0.25))
            let ease = 1 - pow(1 - k, 3)
            return glide.from + (glide.to - glide.from) * ease
        }
        return driver.beat(at: now)
    }

    func bar(at beat: Double) -> Int { min(barCount, max(1, Int((beat / song.beatsPerBar).rounded(.down)) + 1)) }

    func look(of key: NoteKey) -> NoteLook {
        switch mode {
        case .wait where stage != nil:
            guard let s = stepOfKey[key] else { return .dim } // outside the stage
            if let r = results[s] { return .verdict(r == .firstTry ? .perfect : r == .retried ? .good : .notHeard) }
            guard s == stepIndex else { return .ink }
            if let m = steps[s].items.first(where: { $0.key == key })?.midi, played.contains(m) { return .verdict(.perfect) }
            if let w = wrongNote { return .verdict(.wrong(played: w)) }
            return .active(key.hand)
        case .wait:
            guard hands.contains(key.hand) else { return .dim }
            guard let s = stepOfKey[key] else { return .hand(key.hand) }
            if let r = results[s] { return .verdict(r == .firstTry ? .perfect : r == .retried ? .good : .notHeard) }
            if s == stepIndex, let m = steps[s].items.first(where: { $0.key == key })?.midi, played.contains(m) { return .verdict(.perfect) }
            return .hand(key.hand)
        case .practice, .game:
            guard hands.contains(key.hand) else { return .dim }
            return verdicts[key].map(NoteLook.verdict) ?? .hand(key.hand)
        case .listen:
            return .hand(key.hand)
        }
    }

    // MARK: Lifecycle

    func start(app: AppModel) async {
        guard tasks.isEmpty else { return }
        self.app = app
        listen(to: touch.events)
        do { try await midi.start(); listen(to: midi.events) } catch { /* no MIDI: touch and mic still work */ }
        let wasRunning = app.isRunning
        let m = app.makeMicrophoneSource()
        do {
            try await m.start()
            mic = m
            startedAudio = !wasRunning
            listen(to: m.events)
            micState = nil
        } catch {
            micState = app.permission == .denied ? "Mic off: use the keys" : "Mic unavailable"
        }
        do { try sound.start() } catch { micState = (micState.map { $0 + " · " } ?? "") + "No piano sound" }
        pushExpectation()
    }

    func stop() {
        stopRun()
        tasks.forEach { $0.cancel() }
        tasks = []
        mic?.stop(); mic = nil
        midi.stop()
        touch.stop()
        sound.stop()
        if startedAudio { app?.stopAudio() }
    }

    private func listen(to stream: AsyncStream<NoteEvent>) {
        tasks.append(Task { [weak self] in
            for await e in stream { self?.handle(e) }
        })
    }

    // MARK: Controls

    func setMode(_ m: Mode) {
        guard m != mode else { return }
        stopRun()
        mode = m
        result = nil
        // SPEC: the Game runs at full tempo (it can be lowered, but then earns no stars).
        if m == .game { tempoPercent = 100; judge.tempoPercent = 100 }
        rebuild()
    }

    /// Result screen: a bar of the heat strip opens as a loop in Practice mode (SPEC "Run result").
    func practiceBar(_ bar: Int) {
        stopRun()
        result = nil
        mode = .practice
        loop = Double(bar - 1) * song.beatsPerBar ..< Double(bar) * song.beatsPerBar
        loopStartBar = nil
        isEditingLoop = false
        driver.setLoop(loop)
        rebuild()
    }

    func setHands(_ h: Set<Song.Hand>) {
        guard !h.isEmpty, h != hands else { return }
        stopRun()
        hands = h
        rebuild()
    }

    func setTempo(_ t: Double) {
        guard t != tempoPercent else { return }
        let resumeAt = isRunning ? max(0, driver.beat(at: CACurrentMediaTime())) : nil
        if isRunning, t < 100 { runIsWhole = false }
        tempoPercent = t
        judge.tempoPercent = t
        if let b = resumeAt { startRun(fromBeat: (b / song.beatsPerBar).rounded(.down) * song.beatsPerBar) }
    }

    /// Play / pause for Listen and Practice.
    func togglePlay() {
        if isRunning { pauseRun(); return }
        let here = max(0, driver.beat(at: CACurrentMediaTime()))
        let atEnd = here >= notation.lengthInBeats - 0.01 || result != nil
        result = nil
        if atEnd { restart(); return }
        // Resume from the start of the current bar (or the loop start).
        var from = (here / song.beatsPerBar).rounded(.down) * song.beatsPerBar
        if let loop, !loop.contains(from) { from = loop.lowerBound }
        startRun(fromBeat: from)
    }

    func restart() {
        stopRun()
        result = nil
        rebuild()
        if mode != .wait { startRun(fromBeat: loop?.lowerBound ?? 0) }
    }

    /// "Skip, I played it" (Wait mode).
    func skip() { apply(session.skip(at: CACurrentMediaTime())) }

    func toggleLoopEditing() {
        if loop != nil || isEditingLoop {
            loop = nil; loopStartBar = nil; isEditingLoop = false
            driver.setLoop(nil)
        } else {
            isEditingLoop = true
        }
    }

    /// Bar tapped on the sheet while editing the loop (SPEC: tap two bar lines).
    func tapBar(_ bar: Int) {
        guard isEditingLoop else { return }
        guard let first = loopStartBar else { loopStartBar = bar; return }
        let lo = min(first, bar), hi = max(first, bar)
        loop = Double(lo - 1) * song.beatsPerBar ..< Double(hi) * song.beatsPerBar
        loopStartBar = nil
        isEditingLoop = false
        driver.setLoop(loop)
        if isRunning { runIsWhole = false }
        if mode == .wait, let l = loop, let i = steps.firstIndex(where: { l.contains($0.beat) }) { jumpWait(to: i) }
        if mode != .wait, isRunning { startRun(fromBeat: loop!.lowerBound) }
    }

    func pressKey(_ m: Int) { touch.press(m) }
    func releaseKey(_ m: Int) { touch.release(m) }

    // MARK: Runs

    private func rebuild() {
        steps = stage.map { song.steps(in: $0) } ?? song.steps(hands: hands)
        session = WaitModeSession(steps: steps)
        stepOfKey = [:]
        for s in steps { for i in s.items { if let k = i.key { stepOfKey[k] = s.id } } }
        stepIndex = 0; played = []; results = [:]
        judge = PracticeJudge(song: song, hands: hands)
        judge.tempoPercent = tempoPercent
        verdicts = [:]
        flashes = [:]
        sounding = []
        let start = mode == .wait ? (steps.first?.beat ?? 0) : (loop?.lowerBound ?? 0)
        glide = (start, start, 0)
        driver.hold(atBeat: start)
        pushExpectation()
        if mode == .wait, let l = loop, let i = steps.firstIndex(where: { l.contains($0.beat) }), i > 0 { jumpWait(to: i) }
    }

    private func startRun(fromBeat beat: Double) {
        let headphones = app?.route?.headphones ?? false
        // Listen: everything. Practice: the other hand only with headphones, so the mic does not hear it.
        let appHands: Set<Song.Hand> = mode == .listen ? songHands : (headphones ? songHands.subtracting(hands) : [])
        // Click: visual always, audible only with headphones when the microphone is listening.
        let click = mode == .listen || headphones || mic == nil
        driver.start(fromBeat: beat, tempoPercent: tempoPercent, loop: loop, hands: appHands, clickAudible: click)
        isRunning = true
        syncText = nil
        if mode.isScored {
            judge.reset(beat..<(loop?.upperBound ?? .infinity))
            verdicts = judge.verdicts
            streak = 0
            pops = []
            if beat <= 0 { runEvents = []; runIsWhole = loop == nil && tempoPercent >= 100 }
            startPracticeLoop()
        } else {
            startSyncReadout()
        }
    }

    private func pauseRun() {
        driver.pause()
        isRunning = false
        practiceLoop?.cancel(); practiceLoop = nil
    }

    private func stopRun() {
        driver.stop()
        isRunning = false
        practiceLoop?.cancel(); practiceLoop = nil
        sounding = []
    }

    /// Every 40 ms: mark passed notes Not heard and tell the microphone what is coming.
    private func startPracticeLoop() {
        practiceLoop?.cancel()
        practiceLoop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let b = self.driver.beat(at: CACurrentMediaTime())
                self.applyPractice(self.judge.sweep(beat: b, secondsPerBeat: self.secondsPerBeat))
                self.mic?.expect(self.judge.upcoming(beat: b, horizon: 0.75))
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
    }

    /// Listen mode: show how closely sound follows the sheet (the Phase 2 pass check).
    private func startSyncReadout() {
        practiceLoop?.cancel()
        practiceLoop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let s = self.driver.syncStats
                if s.notes > 0 { self.syncText = String(format: "sync %.1f ms avg · %.1f max · %d notes", s.meanErrorMs, s.maxErrorMs, s.notes) }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func runFinished() {
        guard isRunning else { return }
        stopRun()
        if mode.isScored {
            applyPractice(judge.sweep(beat: .infinity, secondsPerBeat: secondsPerBeat))
            finishScoredRun()
        } else {
            driver.hold(atBeat: 0)
        }
    }

    /// End of a Practice or Game run: score it, keep its log, and for the Game award stars.
    private func finishScoredRun() {
        let s = judge.score(beatsPerBar: song.beatsPerBar, barCount: barCount)
        app?.progress.save(RunRecord(song: song.id, date: Date(), mode: mode.rawValue, tempoPercent: tempoPercent,
                                     hands: hands.sorted { $0.rawValue < $1.rawValue }, loop: loop,
                                     windows: judge.windows.scaled(tempoPercent: tempoPercent), events: runEvents,
                                     notes: judge.notes(), score: s))
        let pct = "\(Int((s.accuracy * 100).rounded()))%"
        let stats = [(pct, "accuracy"), (timingText(s.medianOffsetMs), "timing"), ("\(s.longestStreak)", "longest streak"),
                     ("\(s.wrong)", "wrong"), ("\(s.notHeard)", "not heard")]
        guard mode == .game else {
            result = ResultSummary(headline: s.accuracy >= 0.95 ? "Beautifully played" : s.accuracy >= 0.8 ? "Well played" : "Run complete",
                                   stats: stats, score: s)
            return
        }
        let eligible = RunScore.earnsStars(tempoPercent: tempoPercent, wholeSong: runIsWhole && loop == nil, allHands: hands == songHands)
        var best: Int?
        if eligible { best = app?.progress.record(song: song.id, score: s).bestStars }
        let note: String? = eligible ? nil
            : tempoPercent < 100 || !runIsWhole ? "Stars need the whole song at 100% tempo"
            : "Stars need both hands"
        let headline = !eligible ? (s.accuracy >= 0.8 ? "Well played" : "Run complete")
            : ["Keep going", "Nice start", "Well played", "Beautifully played"][s.stars]
        result = ResultSummary(headline: headline, stats: stats, score: s, stars: eligible ? s.stars : nil, bestStars: best, starsNote: note)
    }

    /// Median offset as words a player can act on (SPEC: see if you rush or drag).
    private func timingText(_ ms: Double?) -> String {
        guard let ms else { return "–" }
        let r = Int(ms.rounded())
        return abs(r) < 15 ? "on time" : r < 0 ? "\(-r) ms early" : "\(r) ms late"
    }

    private func loopRestarted() {
        guard mode.isScored, let loop else { return }
        judge.reset(loop)
        verdicts = judge.verdicts
    }

    // MARK: Input

    private func handle(_ e: NoteEvent) {
        switch mode {
        case .wait:
            apply(session.handle(e))
        case .practice, .game:
            guard isRunning else { return }
            let b = driver.beat(at: e.time)
            guard b > -0.5 else { return } // count-in
            if e.kind == .on { runEvents.append(.init(event: e, beat: b)) }
            applyPractice(judge.handle(e, beat: b, secondsPerBeat: secondsPerBeat))
        case .listen:
            if e.kind == .on, e.source != .mic { flash(e.midi, .correct) }
        }
    }

    private func applyPractice(_ outputs: [PracticeJudge.Output]) {
        guard !outputs.isEmpty else { return }
        for o in outputs {
            switch o {
            case .judged(let key, let v):
                guard let m = song.tracks.first(where: { $0.hand == key.hand })?.notes[key.index].midi else { continue }
                switch v {
                case .perfect, .good: streak += 1; flash(m, .correct)
                case .early, .late: streak = 0; flash(m, .correct)
                case .wrong, .notHeard: streak = 0
                }
                if mode == .game {
                    if case .wrong(let played) = v { pop(played, v) } else { pop(m, v) }
                }
            case .wrongKey(let m):
                flash(m, .wrong)
            }
        }
        verdicts = judge.verdicts
    }

    private func apply(_ outputs: [WaitModeSession.Output]) {
        for out in outputs {
            switch out {
            case .correct(let m, _):
                played.insert(m)
                flash(m, .correct)
            case .wrong(let m, _):
                flash(m, .wrong)
                if stage != nil { showWrong(m) }
            case .stepDone(let step, let firstTry, let skipped):
                results[step] = skipped ? .skipped : (firstTry ? .firstTry : .retried)
                played = []
                if let l = loop, session.stepIndex < steps.count, !l.contains(steps[session.stepIndex].beat),
                   let i = steps.firstIndex(where: { l.contains($0.beat) }) {
                    jumpWait(to: i) // loop in Wait mode: back to the loop's first step
                } else {
                    moveGlide(to: session.stepIndex)
                }
                pushExpectation()
            case .finished(let s):
                if let l = loop, let i = steps.firstIndex(where: { l.contains($0.beat) }) { jumpWait(to: i); continue }
                if let stage {
                    let p = app?.progress.record(song: song.id, stage: stage.index, cleared: s.accuracy)
                    let pct = Int((s.accuracy * 100).rounded())
                    result = ResultSummary(headline: pct == 100 ? "Stage cleared!" : "\(stage.name) done",
                                           stats: [("\(pct)%", "cleared"), ("\(Int(((p?.best ?? s.accuracy) * 100).rounded()))%", "best"),
                                                   ("\(s.wrongPresses)", "wrong keys"), ("\(s.skipped)", "skipped")])
                    continue
                }
                result = ResultSummary(headline: s.accuracy >= 0.95 ? "Beautifully played" : s.accuracy >= 0.8 ? "Well played" : "Song complete",
                                       stats: [("\(s.firstTry)/\(s.steps)", "right first time"), ("\(s.wrongPresses)", "wrong keys"), ("\(s.skipped)", "skipped")])
            }
        }
    }

    private func jumpWait(to index: Int) {
        session = WaitModeSession(steps: steps)
        for _ in 0..<index { _ = session.skip() }
        for i in index..<steps.count { results[i] = nil }
        played = []
        moveGlide(to: index)
        pushExpectation()
    }

    private func moveGlide(to index: Int) {
        stepIndex = index
        let now = CACurrentMediaTime()
        let target = steps.indices.contains(index) ? steps[index].beat : notation.lengthInBeats
        glide = (displayBeat(at: now), target, now)
    }

    private func pushExpectation() {
        if mode == .wait { mic?.expect(session.remaining) }
    }

    @ObservationIgnored private var wrongToken = 0
    private func showWrong(_ m: Int) {
        wrongNote = m
        wrongToken += 1
        let token = wrongToken
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, self.wrongToken == token else { return }
            self.wrongNote = nil
        }
    }

    /// Game lane: the verdict shows over its key for a moment.
    private func pop(_ m: Int, _ v: Verdict) {
        let now = CACurrentMediaTime()
        pops.removeAll { now - $0.at > 0.8 || $0.midi == m }
        pops.append(Pop(midi: m, verdict: v, at: now))
    }

    private func flash(_ m: Int, _ kind: Flash) {
        flashes[m] = kind
        let token = (flashTokens[m] ?? 0) + 1
        flashTokens[m] = token
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(kind == .wrong ? 700 : 350))
            guard let self, self.flashTokens[m] == token else { return }
            self.flashes[m] = nil
        }
    }
}
