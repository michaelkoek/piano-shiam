import Foundation

/// The result of a scored run (SPEC "Run result"): accuracy, timing, longest streak, a per-bar
/// heat strip and stars. Pure, so careful and sloppy runs can be compared in tests.
public struct RunScore: Sendable, Equatable, Codable {
    /// One expected note and what became of it.
    public struct Note: Sendable, Equatable, Codable {
        public var key: NoteKey
        public var beat: Double
        /// Nil when the run ended before the note was judged; it counts as Not heard.
        public var verdict: Verdict?
        /// Seconds late (negative = early), for notes judged on timing.
        public var offset: Double?
        public init(key: NoteKey, beat: Double, verdict: Verdict?, offset: Double?) {
            self.key = key; self.beat = beat; self.verdict = verdict; self.offset = offset
        }
        var isHit: Bool { verdict == .perfect || verdict == .good }
    }

    /// One bar of the heat strip.
    public struct Bar: Sendable, Equatable, Codable {
        public enum Heat: String, Sendable, Codable { case clean, mostly, shaky, poor }
        /// 1-based.
        public var number: Int
        public var notes: Int
        public var hits: Int
        public var accuracy: Double { notes == 0 ? 1 : Double(hits) / Double(notes) }
        /// Nil for a bar without notes to play.
        public var heat: Heat? {
            guard notes > 0 else { return nil }
            let a = accuracy
            return a >= 1 ? .clean : a >= 0.75 ? .mostly : a >= 0.5 ? .shaky : .poor
        }
    }

    public var total = 0, perfect = 0, good = 0, early = 0, late = 0, wrong = 0, notHeard = 0
    public var longestStreak = 0
    /// Median offset of the notes judged on timing, in ms: negative means rushing.
    public var medianOffsetMs: Double?
    public var bars: [Bar] = []

    /// SPEC: share of expected notes that were Perfect or Good.
    public var accuracy: Double { total == 0 ? 0 : Double(perfect + good) / Double(total) }
    /// Stars this accuracy is worth (whether the run may earn them is `earnsStars`).
    public var stars: Int { RunScore.stars(accuracy: accuracy) }

    public init(notes: [Note], beatsPerBar: Double, barCount: Int? = nil) {
        let ordered = notes.sorted { ($0.beat, $0.key.hand.rawValue, $0.key.index) < ($1.beat, $1.key.hand.rawValue, $1.key.index) }
        total = ordered.count
        var streak = 0
        for n in ordered {
            switch n.verdict {
            case .perfect: perfect += 1
            case .good: good += 1
            case .early: early += 1
            case .late: late += 1
            case .wrong: wrong += 1
            case .notHeard, nil: notHeard += 1
            }
            streak = n.isHit ? streak + 1 : 0
            longestStreak = max(longestStreak, streak)
        }
        let offs = ordered.compactMap(\.offset).sorted()
        if !offs.isEmpty {
            let mid = offs.count / 2
            medianOffsetMs = (offs.count % 2 == 1 ? offs[mid] : (offs[mid - 1] + offs[mid]) / 2) * 1000
        }
        let lastNoteBar = ordered.map { Int(($0.beat / beatsPerBar + 1e-9).rounded(.down)) + 1 }.max() ?? 0
        let count = max(barCount ?? 0, lastNoteBar)
        bars = (1...max(1, count)).map { Bar(number: $0, notes: 0, hits: 0) }
        if count == 0 { bars = [] }
        for n in ordered {
            let i = Int((n.beat / beatsPerBar + 1e-9).rounded(.down))
            guard bars.indices.contains(i) else { continue }
            bars[i].notes += 1
            if n.isHit { bars[i].hits += 1 }
        }
    }

    /// SPEC: 1 star at 70% accuracy, 2 at 85%, 3 at 95%.
    public static func stars(accuracy: Double) -> Int {
        accuracy >= 0.95 ? 3 : accuracy >= 0.85 ? 2 : accuracy >= 0.70 ? 1 : 0
    }

    /// SPEC: stars are earned in Game (or Sheet-only) mode at 100% tempo. Also required here:
    /// the whole song (no loop) with all of its hands, so a slice of the song cannot earn them.
    public static func earnsStars(tempoPercent: Double, wholeSong: Bool, allHands: Bool) -> Bool {
        tempoPercent >= 100 && wholeSong && allHands
    }
}

/// Best scored run per song. The app stores it; merging is pure so it can be tested.
public struct SongScore: Sendable, Codable, Equatable {
    public var bestStars: Int
    public var bestAccuracy: Double
    public var runs: Int
    public var lastPlayed: Date

    public init(bestStars: Int, bestAccuracy: Double, runs: Int = 1, lastPlayed: Date) {
        self.bestStars = bestStars; self.bestAccuracy = bestAccuracy; self.runs = runs; self.lastPlayed = lastPlayed
    }

    public func merged(with run: SongScore) -> SongScore {
        SongScore(bestStars: max(bestStars, run.bestStars), bestAccuracy: max(bestAccuracy, run.bestAccuracy),
                  runs: runs + run.runs, lastPlayed: max(lastPlayed, run.lastPlayed))
    }
}

/// Everything about one scored run, stored as JSON so the hit windows can be retuned against
/// real playing (SPEC: tune the windows in Phase 3) and runs can be replayed through
/// `SimulatedSource` in tests.
public struct RunRecord: Sendable, Codable, Equatable {
    public struct Event: Sendable, Codable, Equatable {
        public var event: NoteEvent
        /// Where the event fell on the transport.
        public var beat: Double
        public init(event: NoteEvent, beat: Double) { self.event = event; self.beat = beat }
    }
    public var song: String
    public var date: Date
    public var mode: String
    public var tempoPercent: Double
    public var hands: [Song.Hand]
    public var loop: [Double]?
    public var windows: HitWindows
    public var events: [Event]
    public var notes: [RunScore.Note]
    public var score: RunScore

    public init(song: String, date: Date, mode: String, tempoPercent: Double, hands: [Song.Hand], loop: Range<Double>?,
                windows: HitWindows, events: [Event], notes: [RunScore.Note], score: RunScore) {
        self.song = song; self.date = date; self.mode = mode; self.tempoPercent = tempoPercent; self.hands = hands
        self.loop = loop.map { [$0.lowerBound, $0.upperBound] }
        self.windows = windows; self.events = events; self.notes = notes; self.score = score
    }
}
