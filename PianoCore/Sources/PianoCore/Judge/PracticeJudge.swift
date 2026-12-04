import Foundation

/// Play-along judging (Practice mode): each expected note gets a timing verdict from the
/// nearest matching key press inside its window, or Not heard once the window has passed.
/// Works in beats, so it follows tempo changes and loops; offsets are converted to seconds
/// with the current tempo for the windows.
public final class PracticeJudge {
    public struct Expected: Sendable, Equatable {
        public var key: NoteKey
        public var midi: Int
        public var beat: Double
        /// True when other notes start on the same beat in the judged hands (a chord).
        public var inChord: Bool
    }

    public enum Output: Sendable, Equatable {
        case judged(NoteKey, Verdict)
        /// A key that matched nothing: shown red on the key actually played.
        case wrongKey(Int)
    }

    public let expected: [Expected]
    public var windows = HitWindows()
    /// Slower tempo widens the windows (SPEC: scale them with tempo percentage).
    public var tempoPercent = 100.0
    private var w: HitWindows { windows.scaled(tempoPercent: tempoPercent) }
    public var config = WaitModeSession.Config()
    public private(set) var verdicts: [NoteKey: Verdict] = [:]
    /// Seconds from due time to the key press, for notes judged on timing (late is positive).
    /// Microphone chord notes are left out: they are judged on being heard, not on timing.
    public private(set) var offsets: [NoteKey: Double] = [:]
    /// Wrong keys shown, by beat: a note missed while one of these sounded in its window is Wrong.
    private var wrongKeys: [(beat: Double, midi: Int)] = []
    /// Keeps microphone mistakes (ringing notes, overtones) from showing as wrong keys.
    public var wrongFilter = MicWrongFilter()

    public init(song: Song, hands: Set<Song.Hand>) {
        var list: [Expected] = []
        for step in song.steps(hands: hands) {
            for item in step.items {
                guard let key = item.key else { continue }
                list.append(Expected(key: key, midi: item.midi, beat: step.beat, inChord: step.items.count > 1))
            }
        }
        expected = list
    }

    /// `beat` is where the event falls on the transport; `secondsPerBeat` the current tempo.
    public func handle(_ e: NoteEvent, beat: Double, secondsPerBeat: Double) -> [Output] {
        guard e.kind == .on, config.scoredRange.contains(e.midi) else { return [] }
        let open = expected.filter { verdicts[$0.key] == nil && abs($0.beat - beat) * secondsPerBeat <= w.outer }
        if let hit = open.filter({ $0.midi == e.midi }).min(by: { abs($0.beat - beat) < abs($1.beat - beat) }) {
            let offset = (beat - hit.beat) * secondsPerBeat
            let v: Verdict
            if e.source == .mic, hit.inChord {
                // SPEC: in microphone mode chord notes count as Good when heard.
                v = .good
            } else {
                v = Judge.timing(offset: offset, windows: w) ?? (offset < 0 ? .early : .late)
                offsets[hit.key] = offset
            }
            verdicts[hit.key] = v
            wrongFilter.record(e)
            return [.judged(hit.key, v)]
        }
        if e.source == .mic, open.contains(where: \.inChord) { return [] }
        // Notes due within the filter's memory either side explain a detection too.
        let horizon = wrongFilter.config.memory / secondsPerBeat
        let nearby = expected.filter { abs($0.beat - beat) <= horizon }.map(\.midi)
        guard wrongFilter.allowsWrong(e, nearby: nearby) else { return [] }
        wrongKeys.append((beat, e.midi))
        return [.wrongKey(e.midi)]
    }

    /// Notes whose window has passed without a match become Wrong when a wrong key was shown
    /// inside their window (SPEC: a confident different pitch), otherwise Not heard.
    public func sweep(beat: Double, secondsPerBeat: Double) -> [Output] {
        var out: [Output] = []
        for x in expected where verdicts[x.key] == nil && (beat - x.beat) * secondsPerBeat > w.outer {
            let slip = wrongKeys.last { abs($0.beat - x.beat) * secondsPerBeat <= w.outer }
            let v: Verdict = slip.map { .wrong(played: $0.midi) } ?? .notHeard
            verdicts[x.key] = v
            out.append(.judged(x.key, v))
        }
        wrongKeys.removeAll { (beat - $0.beat) * secondsPerBeat > 2 * w.outer }
        return out
    }

    /// Notes due within `horizon` beats of `beat` and not yet judged (for the microphone's expect()).
    public func upcoming(beat: Double, horizon: Double) -> [Int] {
        Array(Set(expected.filter { verdicts[$0.key] == nil && $0.beat >= beat - 0.25 && $0.beat <= beat + horizon }.map(\.midi))).sorted()
    }

    /// Clears verdicts in a beat range (a loop starting again).
    public func reset(_ range: Range<Double>? = nil) {
        wrongFilter.reset()
        wrongKeys = []
        guard let range else { verdicts = [:]; offsets = [:]; return }
        for x in expected where range.contains(x.beat) { verdicts[x.key] = nil; offsets[x.key] = nil }
    }

    /// The run's result (SPEC "Run result"), over all expected notes.
    public func score(beatsPerBar: Double, barCount: Int? = nil, in range: Range<Double>? = nil) -> RunScore {
        RunScore(notes: notes(in: range), beatsPerBar: beatsPerBar, barCount: barCount)
    }

    /// Expected notes with their verdicts, optionally limited to a beat range (a loop).
    public func notes(in range: Range<Double>? = nil) -> [RunScore.Note] {
        expected.filter { range?.contains($0.beat) ?? true }
            .map { .init(key: $0.key, beat: $0.beat, verdict: verdicts[$0.key], offset: offsets[$0.key]) }
    }
}
