import Foundation

/// Identifies one note of a song: its track's hand and its index in that track.
public struct NoteKey: Sendable, Hashable, Codable {
    public var hand: Song.Hand
    public var index: Int
    public init(hand: Song.Hand, index: Int) { self.hand = hand; self.index = index }
}

/// Engraving decisions for a song on a grand staff, in beats and staff steps. The app only scales
/// and draws; everything here is unit tested. Horizontal position is proportional to time, so a
/// note's x is a pure function of its beat and the playhead never drifts from the music.
public struct Notation: Sendable {
    public enum Clef: Sendable { case treble, bass }
    public enum Accidental: Sendable, Equatable { case sharp, flat, natural }
    public enum Stem: Sendable, Equatable { case up, down }

    /// Note value of a duration in beats (quarter = 1 beat).
    public struct Value: Sendable, Equatable {
        public enum Kind: Sendable, Equatable { case whole, half, quarter, eighth, sixteenth }
        public var kind: Kind
        public var dots: Int
        public var flags: Int { kind == .eighth ? 1 : kind == .sixteenth ? 2 : 0 }
        public var hasStem: Bool { kind != .whole }
        public var filled: Bool { kind != .whole && kind != .half }

        static let table: [(Double, Value)] = [
            (4, .init(kind: .whole, dots: 0)), (3, .init(kind: .half, dots: 1)), (2, .init(kind: .half, dots: 0)),
            (1.5, .init(kind: .quarter, dots: 1)), (1, .init(kind: .quarter, dots: 0)), (0.75, .init(kind: .eighth, dots: 1)),
            (0.5, .init(kind: .eighth, dots: 0)), (0.25, .init(kind: .sixteenth, dots: 0)),
        ]
        public static func of(beats: Double) -> Value? { table.first { abs($0.0 - beats) < 1e-6 }?.1 }
    }

    public struct Head: Sendable, Equatable {
        public var key: NoteKey
        public var midi: Int
        /// Staff steps above the bottom line (0 = bottom line, 8 = top line).
        public var step: Int
        public var accidental: Accidental?
    }

    /// One stemmed event: a single note or a chord in one track.
    public struct Chord: Sendable, Equatable, Identifiable {
        public var id: Int
        public var hand: Song.Hand
        public var clef: Clef
        public var beat: Double
        public var dur: Double
        public var value: Value
        public var heads: [Head]
        public var stem: Stem
        /// Index into `beams`, nil when the note stands alone (flags if any).
        public var beam: Int?
        public var fingers: [Int]
        /// Ledger line steps needed (even numbers below 0 or above 8).
        public var ledgers: [Int] {
            let steps = heads.map(\.step)
            var out: [Int] = []
            if let lo = steps.min(), lo < -1 { out += stride(from: -2, through: lo, by: -2) }
            if let hi = steps.max(), hi > 9 { out += stride(from: 10, through: hi, by: 2) }
            return out
        }
    }

    public struct Rest: Sendable, Equatable {
        public var clef: Clef
        public var beat: Double
        public var dur: Double
        /// Nil for a whole-bar rest (drawn as a whole rest in the middle of the bar).
        public var value: Value?
    }

    public var key: KeySignature
    public var timeSignature: (Int, Int)
    public var beatsPerBar: Double
    public var lengthInBeats: Double
    public var chords: [Chord]
    public var beams: [[Int]]
    public var rests: [Rest]
    public var barlines: [Double]

    public static func staffStep(_ p: SpelledPitch, clef: Clef) -> Int {
        p.diatonic - (clef == .treble ? 30 : 18) // bottom lines: E4 and G2
    }

    /// Key signature symbols on a staff, as steps above the bottom line.
    public static func signatureSteps(_ key: KeySignature, clef: Clef) -> [Int] {
        // Standard placements on the treble staff; bass is two steps lower.
        let sharps = [8, 5, 9, 6, 3, 7, 4], flats = [4, 7, 3, 6, 2, 5, 1]
        let base = key.fifths >= 0 ? Array(sharps.prefix(key.fifths)) : Array(flats.prefix(-key.fifths))
        return base.map { clef == .treble ? $0 : $0 - 2 }
    }

    public init(song: Song) {
        key = KeySignature(name: song.keySignature) ?? KeySignature(fifths: 0)
        let ts = song.timeSignature
        timeSignature = (ts.first ?? 4, ts.count > 1 ? ts[1] : 4)
        let beatsPerBar = song.beatsPerBar
        self.beatsPerBar = beatsPerBar
        let bars = max(1, Int((song.lengthInBeats / beatsPerBar).rounded(.up)))
        lengthInBeats = Double(bars) * beatsPerBar
        barlines = (0...bars).map { Double($0) * beatsPerBar }
        let key = self.key
        var chords: [Chord] = [], beams: [[Int]] = [], rests: [Rest] = []

        var nextID = 0
        for track in song.tracks {
            let clef: Clef = track.hand == .right ? .treble : .bass
            // Group notes that start together into chords.
            var groups: [(beat: Double, items: [(Int, Song.Note)])] = []
            for (i, n) in track.notes.enumerated() {
                if let last = groups.last, abs(last.beat - n.start) < 1e-9 { groups[groups.count - 1].items.append((i, n)) }
                else { groups.append((n.start, [(i, n)])) }
            }
            // Accidentals: reset each bar, per staff position.
            var barAlter: [Int: Int] = [:]
            var currentBar = -1
            var trackChords: [Chord] = []
            for g in groups {
                let bar = Int(g.beat / beatsPerBar + 1e-9)
                if bar != currentBar { barAlter = [:]; currentBar = bar }
                let dur = g.items.map(\.1.dur).max() ?? 1
                let heads = g.items.map { i, n -> Head in
                    let sp = SpelledPitch.spell(midi: n.midi, in: key)
                    let current = barAlter[sp.diatonic] ?? key.alteration(letter: sp.letter)
                    var acc: Accidental?
                    if sp.alter != current { acc = sp.alter == 1 ? .sharp : sp.alter == -1 ? .flat : .natural }
                    barAlter[sp.diatonic] = sp.alter
                    return Head(key: NoteKey(hand: track.hand, index: i), midi: n.midi, step: Self.staffStep(sp, clef: clef), accidental: acc)
                }.sorted { $0.step < $1.step }
                let mid = Double(heads.first!.step + heads.last!.step) / 2
                trackChords.append(Chord(id: nextID, hand: track.hand, clef: clef, beat: g.beat, dur: dur,
                                         value: Value.of(beats: dur) ?? .init(kind: .quarter, dots: 0),
                                         heads: heads, stem: mid < 4 ? .up : .down, beam: nil,
                                         fingers: g.items.compactMap(\.1.finger)))
                nextID += 1
            }
            // Beams: consecutive flagged notes inside the same beat (eighths beam in pairs in x/4).
            var i = 0
            while i < trackChords.count {
                guard trackChords[i].value.flags > 0 else { i += 1; continue }
                let beatGroup = Int(trackChords[i].beat + 1e-9)
                var j = i
                while j + 1 < trackChords.count, trackChords[j + 1].value.flags > 0,
                      Int(trackChords[j + 1].beat + 1e-9) == beatGroup,
                      abs(trackChords[j].beat + trackChords[j].dur - trackChords[j + 1].beat) < 1e-9 { j += 1 }
                if j > i {
                    let ids = (i...j).map { trackChords[$0].id }
                    // One stem direction for the group, from its average position.
                    let avg = Double((i...j).flatMap { trackChords[$0].heads.map(\.step) }.reduce(0, +))
                        / Double((i...j).reduce(0) { $0 + trackChords[$1].heads.count })
                    for k in i...j { trackChords[k].beam = beams.count; trackChords[k].stem = avg < 4 ? .up : .down }
                    beams.append(ids)
                }
                i = j + 1
            }
            chords += trackChords
            rests += Self.rests(for: trackChords, clef: clef, bars: bars, beatsPerBar: beatsPerBar)
        }
        // A staff without a track still shows whole-bar rests (grand staff for one-hand songs).
        for (hand, clef) in [(Song.Hand.right, Clef.treble), (.left, .bass)] where !song.tracks.contains(where: { $0.hand == hand }) {
            rests += (0..<bars).map { Rest(clef: clef, beat: Double($0) * beatsPerBar, dur: beatsPerBar, value: nil) }
        }
        self.chords = chords
        self.beams = beams
        self.rests = rests
    }

    static func rests(for chords: [Chord], clef: Clef, bars: Int, beatsPerBar: Double) -> [Rest] {
        var out: [Rest] = []
        for bar in 0..<bars {
            let start = Double(bar) * beatsPerBar, end = start + beatsPerBar
            let inBar = chords.filter { $0.beat >= start - 1e-9 && $0.beat < end - 1e-9 }
            if inBar.isEmpty { out.append(Rest(clef: clef, beat: start, dur: beatsPerBar, value: nil)); continue }
            var t = start
            for c in inBar + [Chord(id: -1, hand: .right, clef: clef, beat: end, dur: 0, value: .init(kind: .quarter, dots: 0), heads: [], stem: .up, beam: nil, fingers: [])] {
                // Fill [t, c.beat) with rests that start on the beat grid.
                while c.beat - t > 1e-9 {
                    let toNextBeat = (t.rounded(.down) + 1) - t
                    var d = min(c.beat - t, toNextBeat < 1 - 1e-9 ? toNextBeat : c.beat - t)
                    if d >= 1, abs(t - t.rounded(.down)) < 1e-9 {
                        d = (t - start).truncatingRemainder(dividingBy: 2) < 1e-9 && d >= 2 ? 2 : 1
                    } else if d > 0.5 { d = 0.5 }
                    out.append(Rest(clef: clef, beat: t, dur: d, value: Value.of(beats: d)))
                    t += d
                }
                t = max(t, c.beat + c.dur)
            }
        }
        return out
    }
}
