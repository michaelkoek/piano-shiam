import Foundation
import PianoCore

/// Files in the app's Documents folder, which is visible in the Files app and in
/// Finder (UIFileSharingEnabled), so the clips can be copied to the Mac as test fixtures.
///
/// Documents/
///   calibration.json
///   Phase0/current/records.json, phase0-log.csv, clips/step-012.wav
///   Phase0/run-2026-12-02T18-00-00/...   (archived runs)
///   live-notes.csv
@MainActor
final class Storage {
    private let fm = FileManager.default
    let documents: URL
    private var runFolder: URL { documents.appending(path: "Phase0/current", directoryHint: .isDirectory) }
    private var clipsFolder: URL { runFolder.appending(path: "clips", directoryHint: .isDirectory) }

    init() {
        documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? fm.createDirectory(at: clipsFolder, withIntermediateDirectories: true)
    }

    func loadCalibration() -> CalibrationData? {
        guard let d = try? Data(contentsOf: documents.appending(path: "calibration.json")) else { return nil }
        return try? JSONDecoder().decode(CalibrationData.self, from: d)
    }

    func save(calibration: CalibrationData) {
        try? JSONEncoder().encode(calibration).write(to: documents.appending(path: "calibration.json"), options: .atomic)
    }

    func loadRecords() -> [AttemptRecord] {
        guard let d = try? Data(contentsOf: runFolder.appending(path: "records.json")) else { return [] }
        return (try? JSONDecoder().decode([AttemptRecord].self, from: d)) ?? []
    }

    func save(records: [AttemptRecord]) {
        try? JSONEncoder().encode(records).write(to: runFolder.appending(path: "records.json"), options: .atomic)
    }

    /// Returns the clip's path relative to the run folder.
    func saveClip(_ samples: [Float], sampleRate: Int, step: Int) -> String? {
        let name = String(format: "step-%03d.wav", step)
        let url = clipsFolder.appending(path: name)
        do {
            try WAVWriter.data(samples: samples, sampleRate: sampleRate).write(to: url, options: .atomic)
            return "clips/" + name
        } catch {
            return nil
        }
    }

    func writeCSV(records: [AttemptRecord], meta: [(String, String)]) -> URL? {
        let url = runFolder.appending(path: "phase0-log.csv")
        let text = CSV.document(meta: meta, records: records.sorted { ($0.stepID, $0.method.rawValue, $0.postRollMs ?? 0) < ($1.stepID, $1.method.rawValue, $1.postRollMs ?? 0) })
        return (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil ? url : nil
    }

    func writeLiveLog(_ notes: [LiveNote], meta: [(String, String)]) -> URL? {
        var lines = meta.map { "meta," + CSV.escape($0.0) + "," + CSV.escape($0.1) }
        lines.append("")
        lines.append("time_s,kind,note,midi,cents,clarity,delay_ms,octave_guard")
        for n in notes {
            lines.append([String(format: "%.4f", n.time), n.kind.rawValue, Pitch.name(midi: n.midi), String(n.midi),
                          String(format: "%.1f", n.cents), String(format: "%.3f", n.clarity),
                          n.delayMs.map { String(format: "%.1f", $0) } ?? "", n.octaveGuard ? "1" : "0"].joined(separator: ","))
        }
        let url = documents.appending(path: "live-notes.csv")
        return (try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)) != nil ? url : nil
    }

    func archiveCurrentRun() {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let target = documents.appending(path: "Phase0/run-\(stamp)", directoryHint: .isDirectory)
        if fm.fileExists(atPath: runFolder.path) { try? fm.moveItem(at: runFolder, to: target) }
        try? fm.createDirectory(at: clipsFolder, withIntermediateDirectories: true)
    }
}
