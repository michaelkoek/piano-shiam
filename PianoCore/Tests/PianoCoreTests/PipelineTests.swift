import Foundation
import Testing
@testable import PianoCore

/// Feeds a signal through the pipeline in small chunks, like the audio thread does.
func run(_ x: [Float], _ pipeline: DetectionPipeline, chunk: Int = 256) -> (notes: [DetectedNote], attacks: [Int64]) {
    var notes: [DetectedNote] = []
    var attacks: [Int64] = []
    var i = 0
    while i < x.count {
        let step = pipeline.process(Array(x[i..<min(x.count, i + chunk)]))
        notes += step.notes
        attacks += step.attacks
        i += chunk
    }
    return (notes, attacks)
}

@Suite struct PipelineTests {
    let sr = 48000.0

    /// Phase 0's main target on synthetic tones: every white key C2...C7 is named correctly
    /// and quickly. (Real pianos are harder; the phone test decides.)
    @Test(arguments: (36...96).filter(Pitch.isWhiteKey))
    func whiteKeyDetectedWithinTarget(midi: Int) throws {
        let synth = ToneSynthesizer(sampleRate: sr)
        let x = synth.render([.init(midi: midi, start: 0.3, duration: 0.8)], duration: 1.3, noiseRMS: 0.001)
        let p = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)
        let ons = run(x, p).notes.filter { $0.kind == .on }
        let first = try #require(ons.first, "no note for \(Pitch.name(midi: midi))")
        #expect(first.midi == midi, "\(Pitch.name(midi: midi)) read as \(Pitch.name(midi: first.midi))")
        #expect(ons.count == 1, "extra notes: \(ons.map { Pitch.name(midi: $0.midi) })")
        let attack = try #require(first.attackSample)
        #expect(abs(Double(attack) / sr - 0.3) < 0.01)
        let delayMs = Double(first.decisionSample - attack) / sr * 1000
        #expect(delayMs < 100, "delay \(delayMs) ms")
    }

    @Test func repeatedNoteCountsTwice() {
        let synth = ToneSynthesizer(sampleRate: sr)
        let x = synth.render([.init(midi: 64, start: 0.2, duration: 0.5), .init(midi: 64, start: 0.7, duration: 0.5)],
                             duration: 1.4, noiseRMS: 0.001)
        let p = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)
        let ons = run(x, p).notes.filter { $0.kind == .on }
        #expect(ons.map(\.midi) == [64, 64])
    }

    @Test func melodyInOrder() {
        let synth = ToneSynthesizer(sampleRate: sr)
        let melody = [64, 62, 60, 62, 64, 64, 64] // Hot Cross Buns-ish, with repeats
        let notes = melody.enumerated().map { ToneSynthesizer.Note(midi: $0.element, start: 0.2 + Double($0.offset) * 0.35, duration: 0.33) }
        let x = synth.render(notes, duration: 3, noiseRMS: 0.001)
        let p = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)
        let ons = run(x, p).notes.filter { $0.kind == .on }
        #expect(ons.map(\.midi) == melody)
    }

    @Test func tuningOffsetIsApplied() {
        var synth = ToneSynthesizer(sampleRate: sr)
        synth.tuningCents = -75 // very flat piano: without calibration G4 reads as F#4
        let x = synth.render([.init(midi: 67, start: 0.2, duration: 0.6)], duration: 1, noiseRMS: 0.001)
        let uncalibrated = run(x, DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)).notes.first { $0.kind == .on }
        #expect(uncalibrated?.midi == 66)
        let p = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001, tuningCents: -75)
        let on = run(x, p).notes.first { $0.kind == .on }
        #expect(on?.midi == 67)
        // Inharmonic partials read a little sharp, as on a real piano.
        #expect(abs(on?.cents ?? 99) < 15)
    }

    @Test func silenceProducesNothing() {
        var rng = SplitMix64(seed: 5)
        let x = (0..<48000).map { _ in Float(0.002 * rng.nextGaussian()) }
        let p = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.002)
        #expect(run(x, p).notes.isEmpty)
    }

    @Test func noteOffAfterRelease() {
        let synth = ToneSynthesizer(sampleRate: sr)
        let x = synth.render([.init(midi: 72, start: 0.1, duration: 0.4)], duration: 1.2, noiseRMS: 0.001)
        let p = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)
        let notes = run(x, p).notes
        #expect(notes.map(\.kind) == [.on, .off])
    }

    /// A low note with a very weak fundamental tends to read an octave high;
    /// the guard fixes it when the expected note's fundamental is present at all.
    @Test func octaveGuardCorrectsWeakFundamental() {
        var synth = ToneSynthesizer(sampleRate: sr)
        synth.weakFundamentalLevel = 0.12
        let x = synth.render([.init(midi: 40, start: 0.2, duration: 0.8)], duration: 1.2, noiseRMS: 0.0005)
        let p = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.0005)
        p.expect([40])
        let on = run(x, p).notes.first { $0.kind == .on }
        #expect(on?.midi == 40)
    }

    @Test func octaveGuardDoesNotHideARealWrongOctave() {
        let synth = ToneSynthesizer(sampleRate: sr)
        let x = synth.render([.init(midi: 72, start: 0.2, duration: 0.6)], duration: 1, noiseRMS: 0.001)
        let p = DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)
        p.expect([60]) // expected C4, player hit C5
        let on = run(x, p).notes.first { $0.kind == .on }
        #expect(on?.midi == 72)
        #expect(on?.octaveGuardApplied == false)
    }
}

@Suite struct ChordVerifierTests {
    let sr = 48000.0

    func window(_ notes: [Int]) -> [Float] {
        let synth = ToneSynthesizer(sampleRate: sr)
        let x = synth.render(notes.map { .init(midi: $0, start: 0, duration: 0.5, amplitude: 0.2) }, duration: 0.5, noiseRMS: 0.001)
        return Array(x[480..<(480 + 8192)])
    }

    @Test func triadAllHeard() {
        let w = window([60, 64, 67])
        let r = w.withUnsafeBufferPointer { ChordVerifier.verify($0, expected: [60, 64, 67], sampleRate: sr, tuningCents: 0, noiseFloorRMS: 0.001) }
        let allHeard = r.allSatisfy { $0.heard }
        #expect(allHeard, "\(r)")
    }

    @Test func missingNoteNotHeard() {
        let w = window([60, 67]) // E4 left out
        let r = w.withUnsafeBufferPointer { ChordVerifier.verify($0, expected: [60, 64, 67], sampleRate: sr, tuningCents: 0, noiseFloorRMS: 0.001) }
        #expect(r.first { $0.midi == 64 }?.heard == false, "\(r)")
        #expect(r.first { $0.midi == 60 }?.heard == true)
    }
}

@Suite struct CalibrationTests {
    @Test func latencyMedian() {
        let beats = (0..<8).map { Double($0) }
        let attacks = beats.map { $0 + 0.05 } + [3.4] // a stray note does not count
        let l = CalibrationMath.latency(beatTimes: beats, attackTimes: attacks)
        #expect(abs((l?.median ?? 0) - 0.05) < 1e-9)
        #expect(l?.matched == 8)
    }

    @Test func tuningFromReadings() {
        let flat = pow(2, -15.0 / 1200)
        let t = CalibrationMath.tuningCents(readings: [(69, [440 * flat, 440 * flat, 300]), (60, [261.6256 * flat])])
        // The 300 Hz outlier is outvoted by the median of A4's readings.
        #expect(abs((t ?? 0) + 15) < 0.5)
    }

    @Test func noiseFloorIgnoresClick() {
        var x = [Float](repeating: 0.001, count: 48000)
        for i in 100..<200 { x[i] = 0.9 }
        #expect(abs(CalibrationMath.noiseFloorRMS(x) - 0.001) < 1e-4)
    }
}

@Suite struct ChunkingTests {
    /// The audio thread delivers buffers of any size; results must not depend on it.
    @Test(arguments: [64, 100, 256, 1000, 4800])
    func sameNotesForAnyChunkSize(chunk: Int) {
        let sr = 48000.0
        let synth = ToneSynthesizer(sampleRate: sr)
        let melody = [64, 62, 60, 62, 64, 64, 64]
        let notes = melody.enumerated().map { ToneSynthesizer.Note(midi: $0.element, start: 0.2 + Double($0.offset) * 0.35, duration: 0.33) }
        let x = synth.render(notes, duration: 3, noiseRMS: 0.001)
        let ons = run(x, DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001), chunk: chunk).notes.filter { $0.kind == .on }
        #expect(ons.map(\.midi) == melody)
        #expect(ons.allSatisfy { $0.attackSample != nil })
    }

    @Test func worksAt44100() {
        let sr = 44100.0
        let synth = ToneSynthesizer(sampleRate: sr)
        let x = synth.render([.init(midi: 43, start: 0.2, duration: 0.8), .init(midi: 79, start: 1.1, duration: 0.5)], duration: 2)
        let ons = run(x, DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.0005)).notes.filter { $0.kind == .on }
        #expect(ons.map(\.midi) == [43, 79])
    }
}

@Suite struct RangeTests {
    /// Notes above C7 must not show up as a wrong note inside the range (owner saw flashing on the top keys).
    @Test(arguments: [98, 100, 103])
    func aboveRangeIsIgnored(midi: Int) {
        let sr = 48000.0
        let x = ToneSynthesizer(sampleRate: sr).render([.init(midi: midi, start: 0.2, duration: 0.6)], duration: 1, noiseRMS: 0.001)
        let ons = run(x, DetectionPipeline(sampleRate: sr, noiseFloorRMS: 0.001)).notes.filter { $0.kind == .on }
        #expect(ons.isEmpty, "\(Pitch.name(midi: midi)) produced \(ons.map { Pitch.name(midi: $0.midi) })")
    }
}
