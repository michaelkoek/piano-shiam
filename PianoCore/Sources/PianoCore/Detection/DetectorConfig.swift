import Foundation

/// All tunable detection parameters in one place. Values are starting points for
/// Phase 0; the exported log records them so results can be compared between runs.
public struct DetectorConfig: Sendable, Codable, Equatable {
    /// Analysis hop in seconds (how often pitch is estimated).
    public var hopDuration: Double = 0.0053
    /// Shortest analysis window after an attack, seconds.
    public var minWindowDuration: Double = 0.021
    /// Longest analysis window, seconds (rounded down to whole samples).
    public var maxWindowDuration: Double = 0.085
    /// Window must cover this many periods of the octave below the candidate
    /// (or of the candidate itself at the bottom of the range) before it is trusted.
    public var periodsRequired: Double = 2.5
    /// Lowest and highest MIDI note searched (SPEC v1: C2...C7).
    public var lowestMidi: Int = 36
    public var highestMidi: Int = 96
    /// NSDF clarity needed for a frame to count towards a note-on.
    public var clarityThreshold: Double = 0.85
    /// Consecutive stable frames with the same pitch before a note-on (SPEC: 2).
    public var stableFrames: Int = 2
    /// Window RMS must exceed noise floor × this factor (≈ +10 dB).
    public var gateFactor: Double = 3
    /// Absolute RMS floor if calibration has not run.
    public var absoluteMinRMS: Double = 0.0005
    /// Frames of silence or low clarity before a note-off.
    public var releaseFrames: Int = 8
    /// Octave guard: energy ratio at the expected fundamental needed to override the detector.
    public var octaveGuardRatio: Double = 0.15
    /// MPM key-maximum cutoff.
    public var mpmCutoff: Double = 0.93
    /// Subharmonic check: if the candidate's odd harmonics (1,3,5) carry less than this fraction
    /// of its even harmonics (2,4,6), the real note is an octave higher. Same test with
    /// harmonics not divisible by 3 vs divisible by 3 for a twelfth (×3) error.
    /// A real piano note always has energy at its odd harmonics; a subharmonic reading does not.
    public var subharmonicRatio: Double = 0.25
    /// A note-on without a detected attack needs either the overall level to rise this much above
    /// the lowest level since the last note-on, or the energy at the new note's own harmonics
    /// (1-3) to rise this much versus the window just before. A fading note can change its
    /// apparent pitch (Phase 0 run 2: a ringing E4 read as G2 or E5) but its partials only decay;
    /// a real new key press, even soft and legato, adds energy at its own harmonics.
    public var unattackedRise: Double = 1.5
    /// A repeated note (attack on the pitch already sounding) needs this rise in level or in its
    /// own harmonics, so a false attack inside a ringing note does not count it twice.
    public var restrikeRise: Double = 1.25

    public var onset = OnsetDetector.Config()
    public var chord = ChordVerifier.Config()

    public init() {}

    public func hopSize(sampleRate: Double) -> Int { max(32, Int(sampleRate * hopDuration)) }
    public func minWindow(sampleRate: Double) -> Int { max(256, Int(sampleRate * minWindowDuration)) }
    public func maxWindow(sampleRate: Double) -> Int { max(512, Int(sampleRate * maxWindowDuration)) }

    /// Samples the window needs before a candidate pitch can be trusted.
    public func requiredWindow(forCandidate midi: Int, sampleRate: Double, tuningCents: Double) -> Int {
        let reference = max(midi - 12, lowestMidi)
        let period = sampleRate / Pitch.frequency(midi: reference, tuningCents: tuningCents)
        return min(maxWindow(sampleRate: sampleRate), max(minWindow(sampleRate: sampleRate), Int((periodsRequired * period).rounded(.up))))
    }
}
