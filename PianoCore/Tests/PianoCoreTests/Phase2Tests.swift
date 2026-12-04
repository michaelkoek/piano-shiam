import Foundation
import Testing
@testable import PianoCore

@Suite struct SpellingTests {
    @Test func keyNames() {
        #expect(KeySignature(name: "G")?.fifths == 1)
        #expect(KeySignature(name: "Bb")?.fifths == -2)
        #expect(KeySignature(name: "Em")?.fifths == 1)
        #expect(KeySignature(name: "Dm")?.fifths == -1)
        #expect(KeySignature(name: "H") == nil)
        #expect(KeySignature(fifths: 2).letters == [3, 0]) // F#, C#
    }

    @Test func spellingFollowsTheKey() {
        let g = KeySignature(fifths: 1), f = KeySignature(fifths: -1), c = KeySignature(fifths: 0)
        #expect(SpelledPitch.spell(midi: 66, in: g) == .init(letter: 3, octave: 4, alter: 1))   // F#4
        #expect(SpelledPitch.spell(midi: 70, in: f) == .init(letter: 6, octave: 4, alter: -1))  // Bb4
        #expect(SpelledPitch.spell(midi: 61, in: c) == .init(letter: 0, octave: 4, alter: 1))   // C#4
        #expect(SpelledPitch.spell(midi: 63, in: f) == .init(letter: 2, octave: 4, alter: -1))  // Eb4 in a flat key
        #expect(SpelledPitch.spell(midi: 65, in: g) == .init(letter: 3, octave: 4, alter: 0))   // F natural
    }

    @Test func staffSteps() {
        let c = KeySignature(fifths: 0)
        func step(_ m: Int, _ clef: Notation.Clef) -> Int { Notation.staffStep(.spell(midi: m, in: c), clef: clef) }
        #expect(step(64, .treble) == 0)   // E4 bottom line
        #expect(step(77, .treble) == 8)   // F5 top line
        #expect(step(60, .treble) == -2)  // middle C, first ledger line below
        #expect(step(43, .bass) == 0)     // G2 bottom line
        #expect(step(57, .bass) == 8)     // A3 top line
        #expect(step(60, .bass) == 10)    // middle C above the bass staff
    }
}

@Suite struct NotationTests {
    func song(_ notes: [(Int, Double, Double)], key: String = "C", ts: [Int] = [4, 4], hand: Song.Hand = .right) -> Song {
        Song(id: "t", title: "t", composer: "", license: .publicDomain, genre: .exercise, level: 1, skills: [], micFriendly: .high,
             bpm: 60, timeSignature: ts, keySignature: key,
             tracks: [.init(hand: hand, notes: notes.map { .init(midi: $0.0, start: $0.1, dur: $0.2) })])
    }

    @Test func valuesAndLedgers() throws {
        let n = Notation(song: song([(60, 0, 3), (81, 3, 1)]))
        let c = n.chords
        #expect(c[0].value == .init(kind: .half, dots: 1))
        #expect(c[0].ledgers == [-2])
        #expect(c[1].heads[0].step == 10 && c[1].ledgers == [10])   // A5
        #expect(c[0].stem == .up && c[1].stem == .down)
    }

    @Test func accidentalsResetEachBar() {
        // In G: F# needs nothing, F natural needs a natural, C# needs a sharp once per bar.
        let n = Notation(song: song([(66, 0, 1), (65, 1, 1), (73, 2, 1), (73, 3, 1), (73, 4, 1)], key: "G"))
        #expect(n.chords.map { $0.heads[0].accidental } == [nil, .natural, .sharp, nil, .sharp])
        #expect(Notation.signatureSteps(n.key, clef: .treble) == [8])
        #expect(Notation.signatureSteps(n.key, clef: .bass) == [6])
    }

    @Test func eighthsBeamPerBeatAndRestsFillGaps() {
        let n = Notation(song: song([(67, 0, 1), (69, 1, 0.5), (71, 1.5, 0.5), (72, 2, 0.5), (74, 2.5, 0.5)], ts: [3, 4]))
        #expect(n.beams.count == 2)
        #expect(n.chords.filter { $0.beam != nil }.count == 4)
        // Bass staff has no track: one whole-bar rest per bar.
        #expect(n.rests.filter { $0.clef == .bass }.count == 1)
        let gap = Notation(song: song([(60, 0, 1)]))
        #expect(gap.rests.filter { $0.clef == .treble }.map(\.dur) == [1, 2])
    }

    @Test func minuetLaysOut() throws {
        let s = try Songs.load("minuet-in-g")
        #expect(s.validationErrors().isEmpty, "\(s.validationErrors())")
        let n = Notation(song: s)
        #expect(n.barlines.count == 33)                            // 32 bars
        #expect(n.chords.filter { $0.clef == .treble }.count == 126)
        let accidentals = n.chords.flatMap(\.heads).compactMap(\.accidental)
        #expect(accidentals.allSatisfy { $0 == .sharp })           // only C#: bars 20, 21, 23
        #expect(accidentals.count == 3)                             // second C# in bar 20 needs none
        #expect(n.rests.isEmpty)
    }

    @Test func validationRejectsUnwritableNotes() {
        #expect(song([(60, 3, 2)]).validationErrors().contains { $0.contains("crosses a bar line") })
        #expect(song([(60, 0, 1.25)]).validationErrors().contains { $0.contains("no note value") })
        #expect(song([(60, 0, 2), (64, 1, 1)]).validationErrors().contains { $0.contains("overlap") })
        #expect(song([(60, 0, 2), (64, 0, 2)]).validationErrors().isEmpty) // a chord is fine
    }
}

@Suite struct PracticeJudgeTests {
    func judge() throws -> PracticeJudge { PracticeJudge(song: try Songs.load("ode-to-joy"), hands: [.right]) }

    @Test func timingVerdictsAndMisses() throws {
        let j = try judge()
        let spb = 0.6
        // Beat 0 is E4: 30 ms late = Perfect; beat 1 E4: 120 ms early = Good.
        #expect(j.handle(on(64, 0), beat: 0.05, secondsPerBeat: spb) == [.judged(.init(hand: .right, index: 0), .perfect)])
        #expect(j.handle(on(64, 0), beat: 0.8, secondsPerBeat: spb) == [.judged(.init(hand: .right, index: 1), .good)])
        // A key that matches nothing near: red on that key.
        #expect(j.handle(on(70, 0), beat: 2, secondsPerBeat: spb) == [.wrongKey(70)])
        // Beat 2 (F4) passes unplayed while the wrong key sounded in its window: Wrong (SPEC).
        #expect(j.sweep(beat: 2.6, secondsPerBeat: spb) == [.judged(.init(hand: .right, index: 2), .wrong(played: 70))])
        #expect(j.upcoming(beat: 3, horizon: 1) == [67])
        // Beat 3 (G4) passes with nothing played: Not heard.
        #expect(j.sweep(beat: 3.6, secondsPerBeat: spb) == [.judged(.init(hand: .right, index: 3), .notHeard)])
        let s = j.score(beatsPerBar: 4)
        #expect(s.perfect == 1 && s.good == 1 && s.wrong == 1 && s.notHeard == s.total - 3)
        j.reset(0..<2)
        #expect(j.verdicts.count == 2)
    }

    @Test func slowTempoWidensTheWindow() throws {
        let j = try judge()
        j.tempoPercent = 50
        // 140 ms late is Good at full tempo but Perfect at half tempo (window 160 ms).
        #expect(j.handle(on(64, 0), beat: 0.14 / 1.2, secondsPerBeat: 1.2) == [.judged(.init(hand: .right, index: 0), .perfect)])
    }
}

@Suite struct SchedulerTests {
    @Test func playsEveryNoteOnceAndReleasesIt() throws {
        let s = try Songs.load("minuet-in-g")
        var sched = NoteScheduler(song: s, hands: [.left, .right])
        var ons = 0, offs = 0
        var b = -0.01
        while b < 97 {
            for c in sched.advance(to: b) {
                if case .noteOn = c { ons += 1 }
                if case .noteOff = c { offs += 1 }
            }
            b += 0.013
        }
        #expect(ons == 158 && offs == 158)
    }

    @Test func countInClicksAndLoopWrap() throws {
        var sched = NoteScheduler(song: try Songs.load("hot-cross-buns"), hands: [.right])
        sched.countInBeats = 4
        var clicks: [Bool] = []
        var b = -4.0
        while b < 0 { for case .click(let accent) in sched.advance(to: b) { clicks.append(accent) }; b += 0.01 }
        #expect(clicks == [true, false, false, false])
        // Loop bar 1 (beats 0..<4): crossing the end restarts at E4.
        _ = sched.advance(to: 3.9, loop: 0..<4)
        let wrap = sched.advance(to: 0.02, loop: 0..<4)
        #expect(wrap.contains(.noteOn(midi: 64, velocity: 96, key: .init(hand: .right, index: 0))))
        #expect(wrap.contains(.noteOff(midi: 60)))
    }

    /// Phase 2 pass condition, the part that can be checked off the phone: driven by a 5 ms
    /// timer with jitter, every note of a 32-bar piece sounds within one tick of its beat,
    /// at 50% and 100% tempo, with no drift from bar 1 to bar 32.
    @Test(arguments: [50.0, 100.0])
    func thirtyTwoBarsStayInSync(tempo: Double) throws {
        let song = try Songs.load("minuet-in-g")
        var t = Transport(bpm: song.bpm, tempoPercent: tempo)
        t.countInBeats = song.beatsPerBar
        t.start(at: 1000)
        var sched = NoteScheduler(song: song, hands: [.left, .right])
        let outputLatency = 0.012
        var rng = SplitMix64(seed: 7)
        var now = 1000.0
        var errors: [Double] = []
        while t.beat(at: now) < 97 {
            for case .noteOn(_, _, let key) in sched.advance(to: t.beat(at: now + outputLatency)) {
                let note = song.tracks.first { $0.hand == key.hand }!.notes[key.index]
                errors.append(now + outputLatency - t.time(ofBeat: note.start))  // heard − due
            }
            now += 0.005 + Double(rng.next() % 1000) / 1_000_000 // 5–6 ms ticks
        }
        #expect(errors.count == 158)
        #expect(errors.allSatisfy { $0 >= 0 && $0 < 0.0065 }, "max \(errors.max() ?? 0)")
        let firstBar = errors.prefix(10).reduce(0, +) / 10, lastBar = errors.suffix(10).reduce(0, +) / 10
        #expect(abs(lastBar - firstBar) < 0.002) // no drift
    }
}

@Suite struct GymnopedieTests {
    @Test func gymnopedieIsValidAndLaysOut() throws {
        let s = try Songs.load("gymnopedie-1")
        #expect(s.validationErrors().isEmpty, "\(s.validationErrors())")
        let n = Notation(song: s)
        #expect(n.barlines.count == 79) // 78 bars: both passes with their endings written out
        // Melody enters in bar 5 on beat 2: F#5 A5 | G5 F#5 C#5 | B4 C#5 D5 | A4
        let rh = s.tracks.first { $0.hand == .right }!.notes.prefix(9).map(\.midi)
        #expect(rh == [78, 81, 79, 78, 73, 71, 73, 74, 69])
        // Opening left hand: G2, then the B3-D4-F#4 chord on beat 2.
        let lh = s.tracks.first { $0.hand == .left }!.notes.prefix(4).map { [$0.midi, Int($0.start)] }
        #expect(lh == [[43, 0], [59, 1], [62, 1], [66, 1]])
        // C natural and F natural appear as accidentals against the D major signature.
        #expect(n.chords.flatMap(\.heads).contains { $0.accidental == .natural })
    }
}

/// Owner report 2026-12-02: red keys flashing on keys that were not pressed (microphone).
@Suite struct MicWrongFilterTests {
    func steps(_ notes: [[Int]]) -> [PlayStep] {
        notes.enumerated().map { i, n in PlayStep(id: i, beat: Double(i), items: n.map { .init(midi: $0, hand: .right, finger: nil, dur: 1) }) }
    }

    @Test func waitModeIgnoresOvertonesAndRingingNotes() {
        let s = WaitModeSession(steps: steps([[60], [67], [62]]))
        _ = s.handle(on(60, 0, .mic))
        #expect(s.handle(on(72, 0.6, .mic)).isEmpty)   // C5 = octave of the C4 just played
        #expect(s.handle(on(79, 0.7, .mic)).isEmpty)   // G5 = 3rd harmonic of C4
        #expect(s.handle(on(60, 1.2, .mic)).isEmpty)   // C4 still ringing, heard again
        #expect(s.handle(on(55, 1.3, .mic)).isEmpty)   // octave below the G4 that is due
        #expect(s.handle(on(69, 1.4, .mic)) == [.wrong(midi: 69, step: 1)]) // A4 next to G4: a real slip
        #expect(s.handle(on(72, 1.5, .touch)) == [.wrong(midi: 72, step: 1)]) // touch is exact: always shown
    }

    @Test func practiceIgnoresMicMistakesButShowsRealSlips() throws {
        let j = PracticeJudge(song: try Songs.load("hot-cross-buns"), hands: [.right])
        let spb = 0.6
        // Opening E4 D4 C4. E4 played on time, then its octave and twelfth are heard.
        _ = j.handle(on(64, 0, .mic), beat: 0, secondsPerBeat: spb)
        #expect(j.handle(on(76, 0.2, .mic), beat: 0.33, secondsPerBeat: spb).isEmpty)
        #expect(j.handle(on(83, 0.3, .mic), beat: 0.5, secondsPerBeat: spb).isEmpty)
        // E4 reported again after it was judged.
        #expect(j.handle(on(64, 0.35, .mic), beat: 0.58, secondsPerBeat: spb).isEmpty)
        // F#4 is nothing near: a real wrong key.
        #expect(j.handle(on(66, 0.4, .mic), beat: 0.67, secondsPerBeat: spb) == [.wrongKey(66)])
        // Unsure detections never show red.
        #expect(j.handle(on(70, 0.5, .mic, confidence: 0.87), beat: 0.83, secondsPerBeat: spb).isEmpty)
    }
}
