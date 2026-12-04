import Foundation

/// A key signature as a count of sharps (positive) or flats (negative).
public struct KeySignature: Sendable, Equatable {
    public var fifths: Int

    public init(fifths: Int) { self.fifths = max(-7, min(7, fifths)) }

    /// Parses the song format's key names: "C", "G", "F#", "Bb", "Am", "F#m", "Ebm" ...
    public init?(name: String) {
        let minor = name.hasSuffix("m")
        let tonic = minor ? String(name.dropLast()) : name
        let majors = ["Cb": -7, "Gb": -6, "Db": -5, "Ab": -4, "Eb": -3, "Bb": -2, "F": -1, "C": 0,
                      "G": 1, "D": 2, "A": 3, "E": 4, "B": 5, "F#": 6, "C#": 7]
        let minors = ["Ab": -7, "Eb": -6, "Bb": -5, "F": -4, "C": -3, "G": -2, "D": -1, "A": 0,
                      "E": 1, "B": 2, "F#": 3, "C#": 4, "G#": 5, "D#": 6, "A#": 7]
        guard let f = (minor ? minors : majors)[tonic] else { return nil }
        self.init(fifths: f)
    }

    /// Letters 0 = C ... 6 = B, in the order sharps / flats are added.
    static let sharpOrder = [3, 0, 4, 1, 5, 2, 6] // F C G D A E B
    static let flatOrder = [6, 2, 5, 1, 4, 0, 3]  // B E A D G C F

    /// Alteration (−1, 0, +1) the key applies to a letter.
    public func alteration(letter: Int) -> Int {
        if fifths > 0 { return Self.sharpOrder.prefix(fifths).contains(letter) ? 1 : 0 }
        if fifths < 0 { return Self.flatOrder.prefix(-fifths).contains(letter) ? -1 : 0 }
        return 0
    }

    /// Letters carrying the signature, in drawing order.
    public var letters: [Int] { fifths >= 0 ? Array(Self.sharpOrder.prefix(fifths)) : Array(Self.flatOrder.prefix(-fifths)) }
}

/// A MIDI note written as letter + octave + alteration.
public struct SpelledPitch: Sendable, Equatable {
    /// 0 = C ... 6 = B
    public var letter: Int
    public var octave: Int
    /// −1 flat, 0 natural, +1 sharp
    public var alter: Int

    /// Diatonic index: C4 = 28, D4 = 29 ...
    public var diatonic: Int { octave * 7 + letter }

    static let naturals = [0, 2, 4, 5, 7, 9, 11]

    /// Spells in the key: notes in the scale use its letters; other black keys are sharps in
    /// sharp keys and C, and flats in flat keys.
    public static func spell(midi: Int, in key: KeySignature) -> SpelledPitch {
        let pc = ((midi % 12) + 12) % 12
        let octave = midi / 12 - 1
        // Prefer a letter whose key alteration gives this pitch class.
        for letter in 0..<7 {
            let alter = key.alteration(letter: letter)
            if alter != 0, (naturals[letter] + alter + 12) % 12 == pc {
                let oct = octave + (naturals[letter] + alter < 0 ? 1 : 0) - (naturals[letter] + alter > 11 ? 1 : 0)
                return SpelledPitch(letter: letter, octave: oct, alter: alter)
            }
        }
        if let letter = naturals.firstIndex(of: pc) { return SpelledPitch(letter: letter, octave: octave, alter: 0) }
        if key.fifths < 0, let letter = naturals.firstIndex(of: (pc + 1) % 12) {
            return SpelledPitch(letter: letter, octave: octave + (pc == 11 ? 1 : 0), alter: -1)
        }
        let letter = naturals.firstIndex(of: pc - 1)!
        return SpelledPitch(letter: letter, octave: octave, alter: 1)
    }
}
