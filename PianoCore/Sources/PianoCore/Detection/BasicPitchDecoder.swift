import Foundation

/// Decoding of the Basic Pitch model output (Spotify, Apache-2.0) for the Phase 0
/// chord comparison. The Core ML call itself lives in the app; this part is pure maths.
///
/// Model facts (verified against basic_pitch/constants.py and the .mlpackage metadata):
/// input `input_2` [1, 43844, 1] float32 mono at 22050 Hz;
/// outputs `Identity_1` = note [1, 172, 88], `Identity_2` = onset [1, 172, 88],
/// `Identity` = contour [1, 172, 264]. One frame per 256 input samples; pitch bin k = MIDI 21 + k.
public enum BasicPitch {
    public static let sampleRate = 22050.0
    public static let inputSamples = 43844
    public static let frames = 172
    public static let pitches = 88
    public static let hop = 256
    public static let lowestMidi = 21

    public struct Config: Sendable, Codable, Equatable {
        public var onsetThreshold: Double = 0.5
        public var frameThreshold: Double = 0.3
        /// Frames either side of the expected attack frame searched for onsets.
        public var onsetSearchFrames: Int = 3
        public init() {}
    }

    public struct NoteResult: Sendable, Equatable, Codable {
        public var midi: Int
        public var onset: Double
        public var note: Double
        public var heard: Bool
    }

    public static func frame(forInputSample s: Int) -> Int { s / hop }

    /// - Parameters:
    ///   - note/onset: row-major [frames × 88] probabilities.
    ///   - attackFrame: model frame where the chord attack lies.
    ///   - lastFrame: last frame with real audio (frames after it are padding).
    public static func evaluate(expected: [Int], note: [Float], onset: [Float], attackFrame: Int, lastFrame: Int, config: Config = Config()) -> [NoteResult] {
        expected.map { midi in
            let k = midi - lowestMidi
            guard (0..<pitches).contains(k) else { return NoteResult(midi: midi, onset: 0, note: 0, heard: false) }
            let lo = max(0, attackFrame - config.onsetSearchFrames)
            let hi = min(frames - 1, attackFrame + config.onsetSearchFrames, lastFrame)
            var bestOnset: Float = 0
            if lo <= hi { for f in lo...hi { bestOnset = max(bestOnset, onset[f * pitches + k]) } }
            var bestNote: Float = 0
            let noteHi = min(frames - 1, lastFrame)
            if attackFrame <= noteHi { for f in attackFrame...noteHi { bestNote = max(bestNote, note[f * pitches + k]) } }
            let heard = Double(bestOnset) >= config.onsetThreshold || Double(bestNote) >= config.frameThreshold * 1.5
            return NoteResult(midi: midi, onset: Double(bestOnset), note: Double(bestNote), heard: heard)
        }
    }

    /// Notes the model reports near the attack that were not expected (logged, not scored).
    public static func extraNotes(expected: [Int], onset: [Float], attackFrame: Int, lastFrame: Int, config: Config = Config()) -> [Int] {
        let lo = max(0, attackFrame - config.onsetSearchFrames)
        let hi = min(frames - 1, attackFrame + config.onsetSearchFrames, lastFrame)
        guard lo <= hi else { return [] }
        var result: [Int] = []
        for k in 0..<pitches where !expected.contains(k + lowestMidi) {
            var best: Float = 0
            for f in lo...hi { best = max(best, onset[f * pitches + k]) }
            if Double(best) >= config.onsetThreshold { result.append(k + lowestMidi) }
        }
        return result
    }

    /// Builds the model input: `audio` (already at 22050 Hz) placed so its end is at the
    /// end of the window, zero-padded at the front. Returns the input and the offset of audio[0].
    public static func makeInput(_ audio: [Float]) -> (input: [Float], offset: Int) {
        var input = [Float](repeating: 0, count: inputSamples)
        let n = min(audio.count, inputSamples)
        let offset = inputSamples - n
        for i in 0..<n { input[offset + i] = audio[audio.count - n + i] }
        return (input, offset)
    }
}
