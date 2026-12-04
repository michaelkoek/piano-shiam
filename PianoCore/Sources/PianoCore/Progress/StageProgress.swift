import Foundation

/// Best result per song stage. The app stores it; merging is pure so it can be tested.
public struct StageProgress: Sendable, Codable, Equatable {
    /// Best share of steps played right first time, 0...1.
    public var best: Double
    public var runs: Int
    public var lastPlayed: Date

    public init(best: Double, runs: Int = 1, lastPlayed: Date) {
        self.best = best; self.runs = runs; self.lastPlayed = lastPlayed
    }

    /// Adds a finished run, keeping the best percentage.
    public func merged(with run: StageProgress) -> StageProgress {
        StageProgress(best: max(best, run.best), runs: runs + run.runs, lastPlayed: max(lastPlayed, run.lastPlayed))
    }

    public static func key(song: String, stage: Int) -> String { "\(song)#\(stage)" }
}
