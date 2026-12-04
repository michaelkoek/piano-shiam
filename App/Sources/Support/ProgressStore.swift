import Foundation
import Observation
import PianoCore

/// Best result per song stage (Documents/progress.json), best scored run per song
/// (Documents/scores.json), and a log of every scored run (Documents/Runs), all visible in the Files app.
@MainActor
@Observable
final class ProgressStore {
    private(set) var stages: [String: StageProgress] = [:]
    private(set) var songs: [String: SongScore] = [:]
    @ObservationIgnored private let url: URL
    @ObservationIgnored private let scoresURL: URL
    @ObservationIgnored private let runsDir: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        url = docs.appending(path: "progress.json")
        scoresURL = docs.appending(path: "scores.json")
        runsDir = docs.appending(path: "Runs")
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode([String: StageProgress].self, from: d) { stages = s }
        if let d = try? Data(contentsOf: scoresURL), let s = try? JSONDecoder().decode([String: SongScore].self, from: d) { songs = s }
    }

    func score(song: String) -> SongScore? { songs[song] }

    /// Records a scored Game run that may earn stars; returns the song's best including it.
    @discardableResult
    func record(song: String, score: RunScore) -> SongScore {
        let run = SongScore(bestStars: score.stars, bestAccuracy: score.accuracy, lastPlayed: Date())
        let merged = songs[song].map { $0.merged(with: run) } ?? run
        songs[song] = merged
        try? JSONEncoder().encode(songs).write(to: scoresURL, options: .atomic)
        return merged
    }

    /// Keeps the run's events and verdicts (SPEC "Recording": small, kept for all runs), so the
    /// hit windows can be retuned from real playing.
    func save(_ run: RunRecord) {
        try? FileManager.default.createDirectory(at: runsDir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        try? enc.encode(run).write(to: runsDir.appending(path: "\(f.string(from: run.date))-\(run.song)-\(run.mode.lowercased()).json"), options: .atomic)
    }

    func progress(song: String, stage: Int) -> StageProgress? { stages[StageProgress.key(song: song, stage: stage)] }

    /// Records a finished run (`cleared` 0...1) and returns the stage's progress including it.
    @discardableResult
    func record(song: String, stage: Int, cleared: Double) -> StageProgress {
        let key = StageProgress.key(song: song, stage: stage)
        let run = StageProgress(best: cleared, lastPlayed: Date())
        let merged = stages[key].map { $0.merged(with: run) } ?? run
        stages[key] = merged
        try? JSONEncoder().encode(stages).write(to: url, options: .atomic)
        return merged
    }
}
