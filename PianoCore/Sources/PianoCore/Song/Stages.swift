import Foundation

/// A song learned in three stages (owner request, D34): the first part, the second part,
/// then the full song. Each stage is played in Wait mode on the sheet alone.
public struct Stage: Sendable, Hashable, Identifiable {
    public var index: Int
    public var name: String
    /// Beats covered by the stage.
    public var range: Range<Double>
    public var id: Int { index }
    public var isFullSong: Bool { index == 2 }

    /// First and last bar (1-based) of the stage.
    public func bars(beatsPerBar: Double) -> ClosedRange<Int> {
        let first = Int((range.lowerBound / beatsPerBar).rounded(.down)) + 1
        let last = max(first, Int((range.upperBound / beatsPerBar).rounded(.up)))
        return first...last
    }
}

extension Song {
    /// Part 1, Part 2, Full song. With two or more sections they are split in two halves by
    /// count; otherwise the song splits at the bar line nearest its middle.
    public func stages() -> [Stage] {
        let length = lengthInBeats
        let split: Double
        if let s = sections?.sorted(by: { $0.fromBeat < $1.fromBeat }), s.count >= 2 {
            split = s[(s.count + 1) / 2].fromBeat
        } else {
            let bars = (length / beatsPerBar).rounded(.up)
            split = max(1, (bars / 2).rounded()) * beatsPerBar
        }
        return [
            Stage(index: 0, name: "Part 1", range: 0..<split),
            Stage(index: 1, name: "Part 2", range: split..<length),
            Stage(index: 2, name: "Full song", range: 0..<length),
        ]
    }

    /// Wait-mode steps of a stage (all of the song's hands).
    public func steps(in stage: Stage) -> [PlayStep] {
        let hands = Set(tracks.map(\.hand))
        let all = steps(hands: hands).filter { stage.range.contains($0.beat) }
        // Ids stay unique and ordered from 0, as WaitModeSession and the views expect.
        return all.enumerated().map { i, s in PlayStep(id: i, beat: s.beat, items: s.items) }
    }
}
