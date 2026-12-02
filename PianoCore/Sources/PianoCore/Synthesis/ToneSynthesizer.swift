import Foundation

/// Piano-like test tones: harmonics with falling strength, slight inharmonicity
/// (string stiffness), a sharp attack with exponential decay, a short noise burst
/// for the hammer, and optional background noise. Deterministic (seeded) so tests are stable.
public struct ToneSynthesizer: Sendable {
    public struct Note: Sendable {
        public var midi: Int
        public var start: Double   // seconds
        public var duration: Double
        public var amplitude: Double

        public init(midi: Int, start: Double, duration: Double, amplitude: Double = 0.3) {
            self.midi = midi
            self.start = start
            self.duration = duration
            self.amplitude = amplitude
        }
    }

    public var sampleRate: Double
    public var harmonics = 8
    /// Inharmonicity coefficient B: f_n = n·f0·sqrt(1 + B·n²).
    public var inharmonicity = 0.0004
    /// Relative fundamental strength for low notes (real low piano strings have weak fundamentals).
    public var weakFundamentalBelowMidi = 48
    public var weakFundamentalLevel = 0.3
    public var decayPerSecond = 3.0
    public var hammerNoiseLevel = 0.15
    public var tuningCents = 0.0

    public init(sampleRate: Double) { self.sampleRate = sampleRate }

    public func render(_ notes: [Note], duration: Double, noiseRMS: Double = 0, seed: UInt64 = 1) -> [Float] {
        let count = Int(duration * sampleRate)
        var out = [Double](repeating: 0, count: count)
        var rng = SplitMix64(seed: seed)
        for note in notes {
            let f0 = Pitch.frequency(midi: note.midi, tuningCents: tuningCents)
            let startIndex = Int(note.start * sampleRate)
            let endIndex = min(count, Int((note.start + note.duration) * sampleRate))
            guard startIndex < endIndex else { continue }
            var partials: [(w: Double, a: Double, phase: Double)] = []
            for n in 1...harmonics {
                let dn = Double(n)
                let f = dn * f0 * (1 + inharmonicity * dn * dn).squareRoot()
                if f >= sampleRate / 2 * 0.95 { break }
                var a = 1 / dn
                if n == 1, note.midi < weakFundamentalBelowMidi { a *= weakFundamentalLevel }
                partials.append((2 * Double.pi * f / sampleRate, a, Double(rng.next() % 1000) / 1000 * 2 * Double.pi))
            }
            let norm = partials.map(\.a).reduce(0, +)
            let release = Int(0.02 * sampleRate)
            for i in startIndex..<endIndex {
                let t = Double(i - startIndex) / sampleRate
                let attack = min(1, t / 0.002)
                let tail = Double(endIndex - i) < Double(release) ? Double(endIndex - i) / Double(release) : 1
                let env = note.amplitude * attack * exp(-decayPerSecond * t) * tail
                var s = 0.0
                for p in partials { s += p.a * sin(p.w * Double(i - startIndex) + p.phase) }
                out[i] += env * s / norm
                if t < 0.01 { out[i] += note.amplitude * hammerNoiseLevel * (1 - t / 0.01) * rng.nextGaussian() }
            }
        }
        if noiseRMS > 0 { for i in 0..<count { out[i] += noiseRMS * rng.nextGaussian() } }
        return out.map { Float($0) }
    }
}

/// Small deterministic RNG for test signals.
public struct SplitMix64: Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    public mutating func nextUniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
    public mutating func nextGaussian() -> Double {
        let u1 = max(nextUniform(), 1e-12), u2 = nextUniform()
        return (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
    }
}
