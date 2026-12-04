import Foundation

/// Decides whether a microphone note that matched nothing may be shown as Wrong.
///
/// The detector's typical mistakes all sit at a fixed interval from a note that really sounds:
/// a ringing earlier note heard again, an overtone read as the note itself (octave, octave plus
/// a fifth, two octaves), or the same key reported twice. A real wrong key from a learner is
/// usually a neighbour of the right one, which this filter lets through. Keys and MIDI are
/// exact and are never filtered.
public struct MicWrongFilter: Sendable {
    public struct Config: Sendable, Equatable {
        /// Detections below this clarity never count as wrong.
        public var minConfidence = 0.9
        /// Seconds a played note keeps explaining later detections (it may still ring).
        public var memory: TimeInterval = 2.0
        /// Intervals (semitones, either direction) at which a detection is explained by a nearby note.
        public var explainedIntervals: Set<Int> = [0, 12, 19, 24]
        public init() {}
    }

    public var config = Config()
    private var recent: [(midi: Int, time: TimeInterval)] = []

    public init(config: Config = Config()) { self.config = config }

    /// Records a note that was really played: one judged right. Unconfirmed detections are not
    /// recorded, or a phantom could later explain away a real wrong key.
    public mutating func record(_ e: NoteEvent) {
        guard e.kind == .on else { return }
        recent.removeAll { e.time - $0.time > config.memory }
        recent.append((e.midi, e.time))
    }

    /// True when `e` may be shown as a wrong key. `nearby` are the notes expected around now.
    /// Call before `record(e)`.
    public func allowsWrong(_ e: NoteEvent, nearby: [Int]) -> Bool {
        guard e.source == .mic else { return true }
        guard e.confidence >= config.minConfidence else { return false }
        let sounding = recent.filter { e.time - $0.time <= config.memory && e.time >= $0.time }.map(\.midi)
        return !(nearby + sounding).contains { config.explainedIntervals.contains(abs(e.midi - $0)) }
    }

    public mutating func reset() { recent = [] }
}
