import Foundation

/// Answers "is each expected note sounding now?" by measuring energy at each
/// expected note's fundamental and first harmonics. It does not try to name
/// unexpected notes (SPEC "Chords and two hands").
public enum ChordVerifier {
    public struct Config: Sendable, Codable, Equatable {
        /// Harmonics measured per note, including the fundamental.
        public var harmonics: Int = 4
        /// Weight per harmonic (index 0 = fundamental).
        public var weights: [Double] = [1, 0.8, 0.6, 0.4]
        /// A note is heard when its score reaches this fraction of the strongest expected note.
        public var relativeThreshold: Double = 0.2
        /// ...and its score exceeds noise floor RMS × this factor.
        public var noiseFactor: Double = 2
        /// How long after the attack the verdict is collected, seconds.
        public var verdictWindow: Double = 0.3
        /// Longest analysis window for chords, seconds.
        public var maxWindowDuration: Double = 0.17

        public init() {}
    }

    public struct NoteResult: Sendable, Equatable, Codable {
        public var midi: Int
        public var score: Double
        public var heard: Bool
    }

    public static func verify(
        _ x: UnsafeBufferPointer<Float>,
        expected: [Int],
        sampleRate: Double,
        tuningCents: Double,
        noiseFloorRMS: Double,
        config: Config = Config()
    ) -> [NoteResult] {
        let scores = expected.map { midi -> Double in
            let f0 = Pitch.frequency(midi: midi, tuningCents: tuningCents)
            var s = 0.0
            for h in 0..<config.harmonics {
                let f = f0 * Double(h + 1)
                if f >= sampleRate / 2 { break }
                let w = h < config.weights.count ? config.weights[h] : 0.3
                s += w * Goertzel.amplitude(x, frequency: f, sampleRate: sampleRate)
            }
            return s
        }
        let strongest = scores.max() ?? 0
        let noiseThreshold = max(noiseFloorRMS, 1e-5) * config.noiseFactor
        return zip(expected, scores).map { midi, score in
            NoteResult(midi: midi, score: score, heard: score >= noiseThreshold && score >= strongest * config.relativeThreshold)
        }
    }
}
