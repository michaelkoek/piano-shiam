import Foundation

/// Equal-temperament helpers. `tuningCents` shifts the whole instrument
/// (an acoustic piano is often flat as a whole; the calibration measures it).
public enum Pitch {
    public static let a4Midi = 69
    public static let a4Frequency = 440.0

    public static func frequency(midi: Int, tuningCents: Double = 0) -> Double {
        frequency(midi: Double(midi), tuningCents: tuningCents)
    }

    public static func frequency(midi: Double, tuningCents: Double = 0) -> Double {
        a4Frequency * pow(2, (midi - Double(a4Midi)) / 12 + tuningCents / 1200)
    }

    /// Fractional MIDI number for a frequency, with the tuning offset removed.
    public static func midi(frequency: Double, tuningCents: Double = 0) -> Double {
        Double(a4Midi) + 12 * log2(frequency / a4Frequency) - tuningCents / 100
    }

    /// Nearest MIDI note and the deviation from it in cents (-50...50).
    public static func nearest(frequency: Double, tuningCents: Double = 0) -> (midi: Int, cents: Double) {
        let m = midi(frequency: frequency, tuningCents: tuningCents)
        let rounded = Int(m.rounded())
        return (rounded, (m - Double(rounded)) * 100)
    }

    public static func cents(from reference: Double, to frequency: Double) -> Double {
        1200 * log2(frequency / reference)
    }

    private static let sharpNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// "C4" for 60, "F#3" for 54.
    public static func name(midi: Int) -> String {
        let pc = ((midi % 12) + 12) % 12
        let octave = Int((Double(midi) / 12).rounded(.down)) - 1
        return sharpNames[pc] + String(octave)
    }

    /// Parses "C4", "F#3", "Bb2". Returns nil for anything else.
    public static func midi(name: String) -> Int? {
        let base: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        var chars = Substring(name)
        guard let letter = chars.first, let pc = base[Character(letter.uppercased())] else { return nil }
        chars = chars.dropFirst()
        var accidental = 0
        if chars.first == "#" { accidental = 1; chars = chars.dropFirst() }
        else if chars.first == "b" { accidental = -1; chars = chars.dropFirst() }
        guard let octave = Int(chars) else { return nil }
        return (octave + 1) * 12 + pc + accidental
    }

    public static func isWhiteKey(_ midi: Int) -> Bool {
        [0, 2, 4, 5, 7, 9, 11].contains(((midi % 12) + 12) % 12)
    }

    /// Supported range for version 1 (SPEC: C2 to C7).
    public static let supportedRange = 36...96
}
