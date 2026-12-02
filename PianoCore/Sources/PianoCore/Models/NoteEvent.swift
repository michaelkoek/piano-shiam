import Foundation

/// One note-on or note-off from any input source. Every source emits this same type,
/// so the judge and the views never know where a note came from (see SPEC "Architecture").
public struct NoteEvent: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Codable { case on, off }
    public enum Source: String, Sendable, Codable { case mic, touch, midi, simulated }

    public let kind: Kind
    /// MIDI note number, 60 = middle C.
    public let midi: Int
    /// Audio-clock seconds, latency-compensated.
    public let time: TimeInterval
    /// 1 for touch and MIDI, 0...1 for microphone.
    public let confidence: Double
    public let source: Source

    public init(kind: Kind, midi: Int, time: TimeInterval, confidence: Double, source: Source) {
        self.kind = kind
        self.midi = midi
        self.time = time
        self.confidence = confidence
        self.source = source
    }
}
