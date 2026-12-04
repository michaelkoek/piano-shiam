import Foundation
import Testing
@testable import PianoCore

/// Phase 3 pass check, in code: a careful and a sloppy run of the same piece give clearly
/// different scores, and no correctly played note shows red.
@Suite struct Phase3ScoringTests {
    /// Deterministic jitter in -1...1 per note.
    static func jitter(_ i: Int) -> Double { sin(Double(i) * 12.9898) }

    /// Plays `events` through a judge as the play screen does: sweep up to each event, then judge it.
    static func run(_ j: PracticeJudge, _ events: [NoteEvent], spb: Double) -> [PracticeJudge.Output] {
        var out: [PracticeJudge.Output] = []
        for e in events.sorted(by: { $0.time < $1.time }) {
            out += j.sweep(beat: e.time / spb, secondsPerBeat: spb)
            out += j.handle(e, beat: e.time / spb, secondsPerBeat: spb)
        }
        out += j.sweep(beat: .infinity, secondsPerBeat: spb)
        return out
    }

    static func notes(_ song: Song, hand: Song.Hand = .right) -> [Song.Note] { song.tracks.first { $0.hand == hand }!.notes }

    /// Every note within ±40 ms.
    static func careful(_ song: Song, spb: Double, source: NoteEvent.Source = .touch) -> [NoteEvent] {
        notes(song).enumerated().map { i, n in on(n.midi, n.start * spb + 0.04 * jitter(i), source, confidence: 0.97) }
    }

    /// Timing all over the place (±220 ms), every 5th note missed, every 7th a neighbouring key instead.
    static func sloppy(_ song: Song, spb: Double) -> [NoteEvent] {
        notes(song).enumerated().compactMap { i, n in
            if i % 5 == 4 { return nil }
            let midi = i % 7 == 6 ? n.midi + 1 : n.midi
            return on(midi, n.start * spb + 0.22 * jitter(i), .touch)
        }
    }

    @Test(arguments: ["ode-to-joy", "minuet-in-g"])
    func carefulAndSloppyRunsScoreClearlyDifferently(id: String) throws {
        let song = try Songs.load(id)
        let spb = 60 / song.bpm
        let good = PracticeJudge(song: song, hands: [.right]), bad = PracticeJudge(song: song, hands: [.right])
        let goodOut = Self.run(good, Self.careful(song, spb: spb), spb: spb)
        _ = Self.run(bad, Self.sloppy(song, spb: spb), spb: spb)
        let a = good.score(beatsPerBar: song.beatsPerBar), b = bad.score(beatsPerBar: song.beatsPerBar)
        #expect(a.accuracy == 1 && a.stars == 3)
        #expect(a.longestStreak == a.total)
        #expect(abs(a.medianOffsetMs ?? 99) < 40)
        #expect(b.accuracy < 0.6 && b.stars == 0)
        #expect(a.accuracy - b.accuracy > 0.4)
        #expect(b.wrong > 0 && b.notHeard > 0 && b.early + b.late > 0)
        #expect(b.bars.contains { $0.heat == .poor || $0.heat == .shaky })
        // The careful run shows no red anywhere.
        #expect(!goodOut.contains { if case .wrongKey = $0 { true } else { false } })
        #expect(a.wrong == 0)
    }

    @Test func carefulMicRunWithDetectorArtifactsShowsNoRed() throws {
        let song = try Songs.load("ode-to-joy")
        let spb = 60 / song.bpm
        var events = Self.careful(song, spb: spb, source: .mic)
        // What the microphone adds around real notes: the octave and the twelfth read as the note,
        // the same key reported twice, and unsure readings.
        for (i, n) in Self.notes(song).enumerated() {
            let t = n.start * spb + 0.04 * Self.jitter(i)
            events.append(on(n.midi + 12, t + 0.12, .mic, confidence: 0.95))
            events.append(on(n.midi + 19, t + 0.18, .mic, confidence: 0.93))
            events.append(on(n.midi, t + 0.25, .mic, confidence: 0.96))
            events.append(on(n.midi + 2, t + 0.3, .mic, confidence: 0.8))
        }
        let j = PracticeJudge(song: song, hands: [.right])
        let out = Self.run(j, events, spb: spb)
        #expect(!out.contains { if case .wrongKey = $0 { true } else { false } })
        #expect(!j.verdicts.values.contains { if case .wrong = $0 { true } else { false } })
        #expect(j.score(beatsPerBar: song.beatsPerBar).accuracy > 0.9)
    }

    @Test func replayThroughSimulatedSource() async throws {
        let song = try Songs.load("hot-cross-buns")
        let spb = 60 / song.bpm
        let source = SimulatedSource(log: Self.sloppy(song, spb: spb))
        try await source.start()
        var events: [NoteEvent] = []
        for await e in source.events { events.append(e) }
        let j = PracticeJudge(song: song, hands: [.right])
        _ = Self.run(j, events, spb: spb)
        let s = j.score(beatsPerBar: song.beatsPerBar)
        #expect(s.total == Self.notes(song).count && s.accuracy < 0.7)
    }
}

@Suite struct RunScoreTests {
    func note(_ i: Int, _ beat: Double, _ v: Verdict?, _ off: Double? = nil) -> RunScore.Note {
        .init(key: .init(hand: .right, index: i), beat: beat, verdict: v, offset: off)
    }

    @Test func starsFollowTheSpecThresholds() {
        #expect(RunScore.stars(accuracy: 0.69) == 0)
        #expect(RunScore.stars(accuracy: 0.70) == 1)
        #expect(RunScore.stars(accuracy: 0.85) == 2)
        #expect(RunScore.stars(accuracy: 0.949) == 2)
        #expect(RunScore.stars(accuracy: 0.95) == 3)
        #expect(RunScore.earnsStars(tempoPercent: 100, wholeSong: true, allHands: true))
        #expect(!RunScore.earnsStars(tempoPercent: 90, wholeSong: true, allHands: true))
        #expect(!RunScore.earnsStars(tempoPercent: 100, wholeSong: false, allHands: true))
        #expect(!RunScore.earnsStars(tempoPercent: 100, wholeSong: true, allHands: false))
    }

    @Test func countsStreakTimingAndBars() {
        let s = RunScore(notes: [
            note(0, 0, .perfect, 0.01), note(1, 1, .good, -0.12), note(2, 2, .late, 0.25), note(3, 3, .perfect, 0.03),
            note(4, 4, .perfect, 0.02), note(5, 5, .good, 0.1), note(6, 6, .wrong(played: 70)), note(7, 7, nil),
        ], beatsPerBar: 4, barCount: 3)
        #expect(s.total == 8 && s.perfect == 3 && s.good == 2 && s.late == 1 && s.wrong == 1 && s.notHeard == 1)
        #expect(s.accuracy == 5.0 / 8)
        #expect(s.longestStreak == 3)
        #expect(s.medianOffsetMs.map { abs($0 - 25) < 1e-9 } == true) // offsets sorted: -120 10 20 30 100 250
        #expect(s.bars.map(\.hits) == [3, 2, 0] && s.bars.map(\.notes) == [4, 4, 0])
        #expect(s.bars.map(\.heat) == [.mostly, .shaky, nil])
    }

    @Test func micChordNotesCountGoodWhenHeard() {
        let song = Song(id: "c", title: "c", composer: "", license: .publicDomain, genre: .exercise, level: 1, skills: [], micFriendly: .high,
                        bpm: 60, timeSignature: [4, 4], keySignature: "C",
                        tracks: [.init(hand: .right, notes: [.init(midi: 60, start: 0, dur: 1), .init(midi: 64, start: 0, dur: 1), .init(midi: 67, start: 1, dur: 1)])])
        let j = PracticeJudge(song: song, hands: [.right])
        #expect(j.handle(on(60, 0.25, .mic), beat: 0.25, secondsPerBeat: 1) == [.judged(.init(hand: .right, index: 0), .good)])
        #expect(j.handle(on(64, 0.01, .touch), beat: 0.01, secondsPerBeat: 1) == [.judged(.init(hand: .right, index: 1), .perfect)])
        #expect(j.offsets[.init(hand: .right, index: 0)] == nil) // not judged on timing
        // A note missed while a real wrong key sounded in its window is Wrong.
        #expect(j.handle(on(69, 1.05, .touch), beat: 1.05, secondsPerBeat: 1) == [.wrongKey(69)])
        #expect(j.sweep(beat: 1.5, secondsPerBeat: 1) == [.judged(.init(hand: .right, index: 2), .wrong(played: 69))])
    }

    @Test func songScoreKeepsTheBest() {
        let d0 = Date(timeIntervalSince1970: 0), d1 = Date(timeIntervalSince1970: 100)
        let m = SongScore(bestStars: 2, bestAccuracy: 0.9, lastPlayed: d0).merged(with: SongScore(bestStars: 1, bestAccuracy: 0.75, lastPlayed: d1))
        #expect(m == SongScore(bestStars: 2, bestAccuracy: 0.9, runs: 2, lastPlayed: d1))
    }

    @Test func runRecordRoundTrips() throws {
        let notes = [note(0, 0, .perfect, 0.01), note(1, 1, .wrong(played: 61))]
        let r = RunRecord(song: "x", date: Date(timeIntervalSince1970: 5), mode: "Game", tempoPercent: 100, hands: [.right], loop: nil,
                          windows: HitWindows(), events: [.init(event: on(60, 0.01), beat: 0.01)], notes: notes,
                          score: RunScore(notes: notes, beatsPerBar: 4))
        let back = try JSONDecoder().decode(RunRecord.self, from: JSONEncoder().encode(r))
        #expect(back == r)
    }
}
