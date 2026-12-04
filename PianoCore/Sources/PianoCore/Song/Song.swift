import Foundation

/// A song as note data (SPEC "Songs and sheet music"). Field names match the spec's
/// TypeScript type, so the JSON files are the schema. `start` and `dur` are in beats.
public struct Song: Sendable, Codable, Equatable, Identifiable {
    public enum License: String, Sendable, Codable { case publicDomain = "public-domain", ownImport = "own-import" }
    public enum Genre: String, Sendable, Codable { case classical, traditional, kids, exercise, pop, film }
    public enum MicFriendly: String, Sendable, Codable { case high, medium, low }
    public enum Hand: String, Sendable, Codable, CaseIterable { case right = "R", left = "L" }

    public struct Note: Sendable, Codable, Equatable {
        public var midi: Int
        public var start: Double
        public var dur: Double
        public var finger: Int?
        public init(midi: Int, start: Double, dur: Double, finger: Int? = nil) {
            self.midi = midi; self.start = start; self.dur = dur; self.finger = finger
        }
    }

    public struct Track: Sendable, Codable, Equatable {
        public var hand: Hand
        public var notes: [Note]
        public init(hand: Hand, notes: [Note]) { self.hand = hand; self.notes = notes }
    }

    public struct ChordSymbol: Sendable, Codable, Equatable { public var beat: Double; public var symbol: String }
    public struct PedalSpan: Sendable, Codable, Equatable { public var down: Double; public var up: Double }
    public struct Section: Sendable, Codable, Equatable { public var name: String; public var fromBeat: Double; public var toBeat: Double }

    public var id: String
    public var title: String
    public var composer: String
    public var license: License
    public var genre: Genre
    public var level: Int
    public var skills: [String]
    public var micFriendly: MicFriendly
    public var bpm: Double
    public var timeSignature: [Int]
    public var keySignature: String
    public var tracks: [Track]
    public var chords: [ChordSymbol]?
    public var pedal: [PedalSpan]?
    public var sections: [Section]?

    public var beatsPerBar: Double { Double(timeSignature.first ?? 4) }
    public var lengthInBeats: Double { tracks.flatMap(\.notes).map { $0.start + $0.dur }.max() ?? 0 }
    public var midiRange: ClosedRange<Int>? {
        let all = tracks.flatMap(\.notes).map(\.midi)
        guard let lo = all.min(), let hi = all.max() else { return nil }
        return lo...hi
    }

    /// Problems that make a song unusable; empty when valid.
    public func validationErrors(scoredRange: ClosedRange<Int> = Judge.scoredRange) -> [String] {
        var e: [String] = []
        if id.isEmpty || title.isEmpty { e.append("missing id or title") }
        if !(1...6).contains(level) { e.append("level \(level) outside 1...6") }
        if bpm <= 0 { e.append("bpm must be positive") }
        if timeSignature.count != 2 || timeSignature.contains(where: { $0 <= 0 }) { e.append("bad time signature") }
        if tracks.isEmpty { e.append("no tracks") }
        for t in tracks {
            for n in t.notes {
                if !scoredRange.contains(n.midi) { e.append("\(t.hand.rawValue) \(Pitch.name(midi: n.midi)) at beat \(n.start) outside the scored range") }
                if n.dur <= 0 || n.start < 0 { e.append("\(t.hand.rawValue) note at beat \(n.start) has bad timing") }
                if let f = n.finger, !(1...5).contains(f) { e.append("finger \(f) at beat \(n.start)") }
            }
            if zip(t.notes, t.notes.dropFirst()).contains(where: { $0.start > $1.start }) { e.append("\(t.hand.rawValue) notes not sorted") }
            // One voice per staff, no ties yet (Phase 2 notation): notes must not cross a bar line,
            // must use a supported value, and may only overlap as a chord (same start and length).
            for n in t.notes {
                let barEnd = ((n.start / beatsPerBar + 1e-9).rounded(.down) + 1) * beatsPerBar
                if n.start + n.dur > barEnd + 1e-9 { e.append("\(t.hand.rawValue) note at beat \(n.start) crosses a bar line") }
                if Notation.Value.of(beats: n.dur) == nil { e.append("\(t.hand.rawValue) note at beat \(n.start): length \(n.dur) has no note value") }
            }
            for (a, b) in zip(t.notes, t.notes.dropFirst()) where b.start < a.start + a.dur - 1e-9 {
                if abs(a.start - b.start) > 1e-9 || abs(a.dur - b.dur) > 1e-9 { e.append("\(t.hand.rawValue) notes at beats \(a.start) and \(b.start) overlap") }
            }
        }
        if KeySignature(name: keySignature) == nil { e.append("unknown key \(keySignature)") }
        return e
    }

    public static func load(from data: Data) throws -> Song { try JSONDecoder().decode(Song.self, from: data) }
}

/// One thing to play in Wait mode: all notes (both hands, if selected) that start on the same beat.
public struct PlayStep: Sendable, Equatable, Identifiable {
    public struct Item: Sendable, Equatable {
        public var midi: Int
        public var hand: Song.Hand
        public var finger: Int?
        public var dur: Double
        public var key: NoteKey?
        public init(midi: Int, hand: Song.Hand, finger: Int?, dur: Double, key: NoteKey? = nil) {
            self.midi = midi; self.hand = hand; self.finger = finger; self.dur = dur; self.key = key
        }
    }
    public var id: Int
    public var beat: Double
    public var items: [Item]
    public var midiNotes: [Int] { items.map(\.midi) }
    /// 1-based bar number.
    public func bar(beatsPerBar: Double) -> Int { Int((beat / beatsPerBar).rounded(.down)) + 1 }
}

extension Song {
    /// Groups the selected hands' notes into steps by start beat.
    public func steps(hands: Set<Hand> = Set(Hand.allCases)) -> [PlayStep] {
        var byBeat: [Double: [PlayStep.Item]] = [:]
        for t in tracks where hands.contains(t.hand) {
            for (i, n) in t.notes.enumerated() {
                byBeat[n.start, default: []].append(.init(midi: n.midi, hand: t.hand, finger: n.finger, dur: n.dur, key: NoteKey(hand: t.hand, index: i)))
            }
        }
        return byBeat.keys.sorted().enumerated().map { i, beat in
            // A note listed twice on one beat (same key, both hands) is one key press.
            var seen = Set<Int>()
            let items = byBeat[beat]!.filter { seen.insert($0.midi).inserted }.sorted { $0.midi < $1.midi }
            return PlayStep(id: i, beat: beat, items: items)
        }
    }
}
