import Foundation

/// Decides which notes to start and stop as the playhead moves (Listen mode, the other hand in
/// Practice, the count-in click). Pure beat logic: call `advance(to:)` often with the beat that
/// will be *heard* now (transport beat at now + output latency). Handles loop wrap-around.
public struct NoteScheduler: Sendable {
    public enum Command: Sendable, Equatable {
        case noteOn(midi: Int, velocity: Int, key: NoteKey)
        case noteOff(midi: Int)
        case click(accent: Bool)
    }

    struct Item: Sendable { var key: NoteKey; var midi: Int; var start: Double; var end: Double }

    private let items: [Item]
    private var last: Double?
    private var sounding: [(midi: Int, end: Double)] = []
    /// Beats in [-countIn, 0) get a click.
    public var countInBeats: Double = 0
    public var beatsPerBar: Double = 4

    public init(song: Song, hands: Set<Song.Hand>) {
        items = song.tracks.filter { hands.contains($0.hand) }.flatMap { t in
            t.notes.enumerated().map { Item(key: NoteKey(hand: t.hand, index: $0), midi: $1.midi, start: $1.start, end: $1.start + $1.dur) }
        }.sorted { $0.start < $1.start }
    }

    /// Commands for everything crossed since the last call. `loop` is the active loop region.
    public mutating func advance(to beat: Double, loop: Range<Double>? = nil) -> [Command] {
        guard let from = last else { last = beat; return startsAt(beat) }
        last = beat
        if beat >= from { return crossed(from, beat) }
        // Wrapped: play to the loop end, release everything, continue from the loop start.
        let end = loop?.upperBound ?? from
        var out = crossed(from, end)
        out += sounding.map { .noteOff(midi: $0.midi) }
        sounding = []
        out += startsAt(loop?.lowerBound ?? beat)
        out += crossed(loop?.lowerBound ?? beat, beat)
        return out
    }

    /// Everything off (pause, stop, mode change). The next advance starts fresh.
    public mutating func reset() -> [Command] {
        let out = sounding.map { Command.noteOff(midi: $0.midi) }
        sounding = []
        last = nil
        return out
    }

    /// Notes that start exactly at `beat` (the first call, or a loop restart).
    private mutating func startsAt(_ beat: Double) -> [Command] {
        var out: [Command] = []
        if beat < 0, beat >= -countInBeats, abs(beat - beat.rounded()) < 1e-9 { out.append(.click(accent: Self.isDownbeat(beat, beatsPerBar))) }
        for i in items where abs(i.start - beat) < 1e-9 { out.append(on(i)) }
        return out
    }

    /// Commands for beats in (a, b].
    private mutating func crossed(_ a: Double, _ b: Double) -> [Command] {
        var out: [Command] = []
        // Note-offs first, so a repeated key is released before it is struck again.
        let ending = sounding.filter { $0.end > a + 1e-9 && $0.end <= b + 1e-9 }
        out += ending.map { .noteOff(midi: $0.midi) }
        sounding.removeAll { $0.end > a + 1e-9 && $0.end <= b + 1e-9 }
        // Count-in clicks on whole beats.
        var c = (a + 1e-9).rounded(.down) + 1
        while c <= b + 1e-9 {
            if c < 0, c >= -countInBeats { out.append(.click(accent: Self.isDownbeat(c, beatsPerBar))) }
            c += 1
        }
        for i in items where i.start > a + 1e-9 && i.start <= b + 1e-9 { out.append(on(i)) }
        return out
    }

    private mutating func on(_ i: Item) -> Command {
        sounding.append((i.midi, i.end))
        return .noteOn(midi: i.midi, velocity: 96, key: i.key)
    }

    static func isDownbeat(_ beat: Double, _ perBar: Double) -> Bool {
        abs((beat.truncatingRemainder(dividingBy: perBar) + perBar).truncatingRemainder(dividingBy: perBar)) < 1e-9
    }
}
