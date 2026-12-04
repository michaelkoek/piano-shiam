import Foundation
import Testing
@testable import PianoCore

enum Songs {
    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../App/Resources/Songs").standardized
    static func load(_ id: String) throws -> Song {
        try Song.load(from: Data(contentsOf: dir.appending(path: "\(id).json")))
    }
    static let all = ["hot-cross-buns", "ode-to-joy", "minuet-in-g", "gymnopedie-1"]
    static let level1 = ["hot-cross-buns", "ode-to-joy"]
}

func on(_ midi: Int, _ t: Double, _ source: NoteEvent.Source = .touch, confidence: Double = 1) -> NoteEvent {
    NoteEvent(kind: .on, midi: midi, time: t, confidence: confidence, source: source)
}

@Suite struct SongTests {
    @Test(arguments: Songs.all)
    func builtInSongIsValid(id: String) throws {
        let s = try Songs.load(id)
        #expect(s.id == id)
        #expect(s.validationErrors().isEmpty, "\(s.validationErrors())")
        #expect(s.license == .publicDomain)
        #expect(s.lengthInBeats.truncatingRemainder(dividingBy: s.beatsPerBar) == 0)
        if Songs.level1.contains(id) {
            // Level 1: right hand in C position, a finger on every note.
            #expect(s.level == 1)
            let notes = try #require(s.tracks.first { $0.hand == .right }).notes
            #expect(notes.allSatisfy { (60...67).contains($0.midi) && $0.finger != nil })
        }
    }

    @Test func stepsGroupNotesByBeatAndHand() {
        let s = Song(id: "t", title: "t", composer: "", license: .publicDomain, genre: .exercise, level: 1, skills: [], micFriendly: .high,
                     bpm: 60, timeSignature: [4, 4], keySignature: "C",
                     tracks: [.init(hand: .right, notes: [.init(midi: 64, start: 0, dur: 1), .init(midi: 67, start: 1, dur: 1)]),
                              .init(hand: .left, notes: [.init(midi: 48, start: 0, dur: 2), .init(midi: 64, start: 0, dur: 1)])])
        let both = s.steps()
        #expect(both.map(\.beat) == [0, 1])
        #expect(both[0].midiNotes == [48, 64]) // E4 in both hands = one key
        #expect(s.steps(hands: [.left]).map(\.midiNotes) == [[48, 64]])
        #expect(s.steps(hands: [.right]).map(\.midiNotes) == [[64], [67]])
        #expect(both[1].bar(beatsPerBar: 4) == 1)
    }

    @Test func validationCatchesBadNotes() {
        var s = try! Songs.load("ode-to-joy")
        s.tracks[0].notes[0].midi = 100
        s.tracks[0].notes[1].finger = 7
        #expect(s.validationErrors().count == 2)
    }
}

@Suite struct TransportTests {
    @Test func beatsFollowTempoAndCountIn() {
        var t = Transport(bpm: 120)
        t.countInBeats = 4
        t.start(at: 10)
        #expect(abs(t.beat(at: 10) + 4) < 1e-9)       // count-in: 4 beats before beat 0
        #expect(abs(t.beat(at: 12)) < 1e-9)
        #expect(abs(t.beat(at: 13) - 2) < 1e-9)
        t.tempoPercent = 50
        #expect(t.secondsPerBeat == 1)
        #expect(abs(t.time(ofBeat: 0) - 12) < 1e-9)
    }

    @Test func pauseResumeAndWait() {
        var t = Transport(bpm: 60)
        t.start(at: 0)
        t.pause(at: 3)
        #expect(t.beat(at: 100) == 3)
        t.resume(at: 100)
        #expect(abs(t.beat(at: 101) - 4) < 1e-9)
        t.wait(atBeat: 8, time: 200)
        #expect(t.state == .waiting && t.beat(at: 500) == 8)
        t.resume(at: 500)
        #expect(abs(t.beat(at: 501) - 9) < 1e-9)
    }

    @Test func loopWraps() {
        var t = Transport(bpm: 60)
        t.loop = 4..<8
        t.start(at: 0)
        #expect(abs(t.beat(at: 7.5) - 7.5) < 1e-9)
        #expect(abs(t.beat(at: 9) - 5) < 1e-9)
        #expect(abs(t.beat(at: 13) - 5) < 1e-9)
    }
}

@Suite struct JudgeTests {
    @Test func timingVerdicts() {
        let w = HitWindows()
        #expect(Judge.timing(offset: 0.05, windows: w) == .perfect)
        #expect(Judge.timing(offset: -0.12, windows: w) == .good)
        #expect(Judge.timing(offset: -0.2, windows: w) == .early)
        #expect(Judge.timing(offset: 0.25, windows: w) == .late)
        #expect(Judge.timing(offset: 0.4, windows: w) == nil)
        #expect(Judge.timing(offset: 0.02, windows: w, hasAttack: false) == .good)
    }

    @Test func slowTempoWidensWindows() {
        let w = HitWindows().scaled(tempoPercent: 50)
        #expect(w.perfect == 0.16 && w.outer == 0.6)
        #expect(HitWindows().scaled(tempoPercent: 120) == HitWindows())
    }
}

@Suite struct WaitModeTests {
    func steps(_ notes: [[Int]]) -> [PlayStep] {
        notes.enumerated().map { i, n in PlayStep(id: i, beat: Double(i), items: n.map { .init(midi: $0, hand: .right, finger: nil, dur: 1) }) }
    }

    @Test func rightNotesAdvanceAndFinish() {
        let s = WaitModeSession(steps: steps([[60], [62], [64]]))
        #expect(s.handle(on(60, 0)) == [.correct(midi: 60, step: 0), .stepDone(step: 0, firstTry: true, skipped: false)])
        #expect(s.remaining == [62])
        _ = s.handle(on(62, 1))
        let out = s.handle(on(64, 2))
        #expect(out.last == .finished(.init(steps: 3, firstTry: 3, wrongPresses: 0, skipped: 0)))
        #expect(s.isFinished && s.handle(on(60, 3)).isEmpty)
    }

    @Test func wrongKeyIsRedAndCostsFirstTry() {
        let s = WaitModeSession(steps: steps([[60], [62]]))
        #expect(s.handle(on(61, 0)) == [.wrong(midi: 61, step: 0)])
        #expect(s.handle(on(60, 1)).last == .stepDone(step: 0, firstTry: false, skipped: false))
        #expect(s.summary.wrongPresses == 1)
        #expect(s.handle(.init(kind: .off, midi: 62, time: 2, confidence: 1, source: .touch)).isEmpty)
    }

    @Test func chordNeedsAllNotesInAnyOrder() {
        let s = WaitModeSession(steps: steps([[60, 64, 67]]))
        #expect(s.handle(on(67, 0)) == [.correct(midi: 67, step: 0)])
        #expect(s.handle(on(67, 0.1)).isEmpty) // already played
        _ = s.handle(on(60, 0.2))
        #expect(s.handle(on(64, 0.3)).contains(.stepDone(step: 0, firstTry: true, skipped: false)))
    }

    @Test func microphoneNeverShowsFalseRed() {
        let s = WaitModeSession(steps: steps([[60, 64], [62], [64]]))
        #expect(s.handle(on(55, 0, .mic)).isEmpty)                    // chord from the mic: no Wrong
        _ = s.handle(on(60, 0, .mic)); _ = s.handle(on(64, 0, .mic))
        #expect(s.handle(on(66, 1, .mic, confidence: 0.6)).isEmpty)   // not confident
        #expect(s.handle(on(64, 0.2, .mic)).isEmpty)                  // previous step still ringing
        #expect(s.handle(on(30, 1, .mic)).isEmpty)                    // outside scored range
        #expect(s.handle(on(66, 1, .mic)) == [.wrong(midi: 66, step: 1)])
    }

    @Test func skipAlwaysAdvances() {
        let s = WaitModeSession(steps: steps([[60], [62]]))
        #expect(s.skip() == [.stepDone(step: 0, firstTry: false, skipped: true)])
        #expect(s.skip().last == .finished(.init(steps: 2, firstTry: 0, wrongPresses: 0, skipped: 2)))
        s.restart()
        #expect(s.stepIndex == 0 && s.summary == .init())
    }

    @Test func simulatedSourcePlaysASongThroughTheSession() async throws {
        let song = try Songs.load("hot-cross-buns")
        let steps = song.steps()
        let log = steps.flatMap { st in st.items.map { on($0.midi, st.beat * 0.6) } }
        let source = SimulatedSource(log: log)
        let session = WaitModeSession(steps: steps)
        try await source.start()
        var final: WaitModeSession.Summary?
        for await e in source.events {
            source.expect(session.remaining)
            for case .finished(let s) in session.handle(e) { final = s }
        }
        #expect(final?.steps == 17 && final?.accuracy == 1)
    }
}

/// End to end: a synthesised legato performance goes through the detector, the mic event
/// mapper and Wait mode, exactly as on the phone.
@Suite struct MicWaitModeTests {
    func play(_ song: Song, secondsPerBeat: Double, overlap: Double) -> WaitModeSession.Summary? {
        let sr = 48000.0
        let steps = song.steps()
        let tones = steps.flatMap { st in
            st.items.map { ToneSynthesizer.Note(midi: $0.midi, start: 0.5 + st.beat * secondsPerBeat, duration: $0.dur * secondsPerBeat + overlap) }
        }
        let x = ToneSynthesizer(sampleRate: sr).render(tones, duration: 1 + song.lengthInBeats * secondsPerBeat + overlap, noiseRMS: 0.001)
        let pipeline = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)
        let mapper = MicEventMapper(latency: 0)
        let session = WaitModeSession(steps: steps)
        mapper.expect(session.remaining, pipeline: pipeline)
        var summary: WaitModeSession.Summary?
        var i = 0
        while i < x.count, summary == nil {
            let step = pipeline.process(Array(x[i..<min(x.count, i + 240)]))
            for e in mapper.map(step, pipeline: pipeline) {
                for out in session.handle(e) {
                    if case .stepDone = out { mapper.expect(session.remaining, pipeline: pipeline) }
                    if case .finished(let s) = out { summary = s }
                }
            }
            i += 240
        }
        return summary
    }

    @Test(arguments: Songs.level1)
    func legatoPerformanceCompletes(id: String) throws {
        let song = try Songs.load(id)
        let s = try #require(play(song, secondsPerBeat: 0.6, overlap: 0.25), "song did not finish: notes were missed")
        #expect(s.wrongPresses == 0)
        #expect(s.accuracy == 1)
    }

    @Test func micChordIsHeard() {
        let sr = 48000.0
        let x = ToneSynthesizer(sampleRate: sr).render([60, 64, 67].map { .init(midi: $0, start: 0.3, duration: 0.8) }, duration: 1.2, noiseRMS: 0.001)
        let p = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)
        let m = MicEventMapper(latency: 0)
        m.expect([60, 64, 67], pipeline: p)
        let session = WaitModeSession(steps: [PlayStep(id: 0, beat: 0, items: [60, 64, 67].map { .init(midi: $0, hand: .right, finger: nil, dur: 1) })])
        var done = false
        var i = 0
        while i < x.count {
            for e in m.map(p.process(Array(x[i..<min(x.count, i + 240)])), pipeline: p) where session.handle(e).contains(where: { if case .finished = $0 { true } else { false } }) { done = true }
            i += 240
        }
        #expect(done)
    }
}
