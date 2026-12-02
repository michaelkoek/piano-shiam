import Foundation
import Testing
@testable import PianoCore

@Suite struct PitchMathTests {
    @Test func namesAndFrequencies() {
        #expect(Pitch.name(midi: 60) == "C4")
        #expect(Pitch.name(midi: 21) == "A0")
        #expect(Pitch.name(midi: 54) == "F#3")
        #expect(Pitch.midi(name: "C4") == 60)
        #expect(Pitch.midi(name: "Bb2") == 46)
        #expect(Pitch.midi(name: "H4") == nil)
        #expect(abs(Pitch.frequency(midi: 69) - 440) < 1e-9)
        #expect(abs(Pitch.frequency(midi: 60) - 261.6256) < 1e-3)
    }

    @Test func nearestUsesTuning() {
        // A piano 20 cents flat: 440 Hz·2^(-20/1200) should read as A4, 0 cents.
        let f = 440 * pow(2, -20.0 / 1200)
        let n = Pitch.nearest(frequency: f, tuningCents: -20)
        #expect(n.midi == 69)
        #expect(abs(n.cents) < 0.01)
    }
}

@Suite struct AutocorrelatorTests {
    @Test func matchesDirectComputation() {
        var rng = SplitMix64(seed: 7)
        let x = (0..<700).map { _ in Float(rng.nextGaussian()) }
        let ac = Autocorrelator(maxInputLength: 1024)
        var out: [Float] = []
        x.withUnsafeBufferPointer { ac.autocorrelate($0, into: &out) }
        for tau in [0, 1, 5, 100, 699] {
            var direct: Double = 0
            for j in 0..<(x.count - tau) { direct += Double(x[j]) * Double(x[j + tau]) }
            #expect(abs(Double(out[tau]) - direct) < 1e-2 * max(1, abs(direct)), "tau \(tau)")
        }
    }
}

@Suite struct GoertzelTests {
    @Test func amplitudeOfSine() {
        let sr = 48000.0
        let x = (0..<4096).map { Float(0.5 * sin(2 * Double.pi * 440 * Double($0) / sr)) }
        #expect(abs(Goertzel.amplitude(x, frequency: 440, sampleRate: sr) - 0.5) < 0.02)
        #expect(Goertzel.amplitude(x, frequency: 600, sampleRate: sr) < 0.01)
    }
}

@Suite struct MPMTests {
    @Test(arguments: [36, 41, 48, 57, 60, 69, 72, 84, 96])
    func pianoToneIsFound(midi: Int) throws {
        let sr = 48000.0
        let synth = ToneSynthesizer(sampleRate: sr)
        let x = synth.render([.init(midi: midi, start: 0, duration: 0.5)], duration: 0.5)
        let det = MPMPitchDetector(sampleRate: sr, maxWindow: 4096)
        let window = Array(x[4800..<(4800 + 4080)])
        let est = try #require(window.withUnsafeBufferPointer {
            det.estimate($0, minFrequency: 60, maxFrequency: 2200)
        })
        let (m, _) = Pitch.nearest(frequency: est.frequency)
        #expect(m == midi, "got \(est.frequency) Hz")
        #expect(est.clarity > 0.85)
    }

    @Test func noiseHasLowClarity() {
        var rng = SplitMix64(seed: 3)
        let x = (0..<4096).map { _ in Float(0.1 * rng.nextGaussian()) }
        let det = MPMPitchDetector(sampleRate: 48000, maxWindow: 4096)
        let est = x.withUnsafeBufferPointer { det.estimate($0, minFrequency: 60, maxFrequency: 2200) }
        #expect((est?.clarity ?? 0) < 0.85)
    }
}

@Suite struct OnsetTests {
    @Test func repeatedNoteGivesTwoAttacks() {
        let sr = 48000.0
        let synth = ToneSynthesizer(sampleRate: sr)
        let x = synth.render([.init(midi: 60, start: 0.2, duration: 0.6), .init(midi: 60, start: 0.8, duration: 0.6)],
                             duration: 1.6, noiseRMS: 0.001)
        var onset = OnsetDetector(sampleRate: sr, noiseFloorRMS: 0.001)
        let attacks = x.withUnsafeBufferPointer { onset.process($0) }.map { Double($0) / sr }
        #expect(attacks.count == 2, "\(attacks)")
        if attacks.count == 2 {
            #expect(abs(attacks[0] - 0.2) < 0.01)
            #expect(abs(attacks[1] - 0.8) < 0.01)
        }
    }

    @Test func silenceGivesNone() {
        var onset = OnsetDetector(sampleRate: 48000, noiseFloorRMS: 0.002)
        var rng = SplitMix64(seed: 11)
        let x = (0..<48000).map { _ in Float(0.002 * rng.nextGaussian()) }
        #expect(x.withUnsafeBufferPointer { onset.process($0) }.isEmpty)
    }
}

@Suite struct ResamplerTests {
    @Test func preservesSineFrequency() {
        let x = (0..<48000).map { Float(sin(2 * Double.pi * 1000 * Double($0) / 48000)) }
        let y = Resampler.resample(x, from: 48000, to: 22050)
        #expect(abs(y.count - 22050) <= 1)
        let mid = Array(y[5000..<9096])
        #expect(abs(Goertzel.amplitude(mid, frequency: 1000, sampleRate: 22050) - 1) < 0.03)
    }
}

@Suite struct RingBufferTests {
    @Test func wrapsAndReportsOverflow() {
        let ring = SPSCRingBuffer(capacity: 8)
        var out: [Float] = []
        let a: [Float] = [1, 2, 3, 4, 5, 6]
        a.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 6) }
        ring.readAll(into: &out)
        let b: [Float] = [7, 8, 9, 10, 11, 12, 13, 14, 15, 16]
        b.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 10) }
        ring.readAll(into: &out)
        #expect(out == [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14])
        #expect(ring.overflowedSamples == 2)
    }
}

@Suite struct WAVTests {
    @Test func roundTrip() throws {
        let x: [Float] = [0, 0.5, -0.5, 1, -1]
        let d = WAVWriter.data(samples: x, sampleRate: 48000)
        let back = try #require(WAVWriter.read(d))
        #expect(back.sampleRate == 48000)
        for (a, b) in zip(x, back.samples) { #expect(abs(a - b) < 1e-3) }
    }
}
