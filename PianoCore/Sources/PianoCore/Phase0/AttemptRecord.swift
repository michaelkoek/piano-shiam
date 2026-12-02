import Foundation

/// One row of the Phase 0 log.
public struct AttemptRecord: Sendable, Codable, Equatable {
    public enum Method: String, Sendable, Codable { case pitch, verifier, basicPitch = "basic-pitch" }
    public enum Verdict: String, Sendable, Codable { case correct, wrong, notHeard = "not-heard", allHeard = "all-heard", partial, skipped }

    public var stepID: Int
    public var section: TestStep.Section
    public var pass: Int
    public var expected: [Int]
    public var method: Method
    public var verdict: Verdict
    public var detected: [Int] = []
    public var rawDetected: Int?
    public var cents: Double?
    public var clarity: Double?
    public var octaveGuard = false
    /// Audio-clock seconds since the engine started.
    public var attackTime: Double?
    public var decisionTime: Double?
    /// Processing delay: decision − attack (does not include hardware input latency, logged in the header).
    public var delayMs: Double?
    /// True when no attack was detected and the delay is measured from the first stable frame.
    public var delayFromFrame = false
    public var noteScores: [String] = []
    public var extraNotes: [Int] = []
    public var postRollMs: Double?
    public var inferenceMs: Double?
    public var clipFile: String?
    public var note: String?

    public init(step: TestStep, method: Method, verdict: Verdict) {
        stepID = step.id
        section = step.section
        pass = step.pass
        expected = step.expected
        self.method = method
        self.verdict = verdict
    }

    public var isHit: Bool { verdict == .correct || verdict == .allHeard }
}

public enum CSV {
    public static let header = [
        "step", "section", "pass", "expected", "expected_midi", "method", "verdict", "detected", "detected_midi",
        "raw_detected", "cents", "clarity", "octave_guard", "attack_s", "decision_s", "delay_ms", "delay_from_frame",
        "note_scores", "extra_notes", "postroll_ms", "inference_ms", "clip_file", "note",
    ]

    public static func escape(_ s: String) -> String {
        if s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    static func num(_ v: Double?, _ digits: Int = 1) -> String {
        guard let v, v.isFinite else { return "" }
        return String(format: "%.\(digits)f", v)
    }

    public static func row(_ r: AttemptRecord) -> String {
        let names = { (m: [Int]) in m.map(Pitch.name(midi:)).joined(separator: " ") }
        let fields: [String] = [
            String(r.stepID), r.section.rawValue, String(r.pass), names(r.expected),
            r.expected.map(String.init).joined(separator: " "), r.method.rawValue, r.verdict.rawValue,
            names(r.detected), r.detected.map(String.init).joined(separator: " "),
            r.rawDetected.map(String.init) ?? "", num(r.cents), num(r.clarity, 3), r.octaveGuard ? "1" : "0",
            num(r.attackTime, 4), num(r.decisionTime, 4), num(r.delayMs), r.delayFromFrame ? "1" : "0",
            r.noteScores.joined(separator: " "), names(r.extraNotes), num(r.postRollMs, 0), num(r.inferenceMs),
            r.clipFile ?? "", r.note ?? "",
        ]
        return fields.map(escape).joined(separator: ",")
    }

    /// Metadata rows first (`meta,key,value`), a blank line, then the table.
    public static func document(meta: [(String, String)], records: [AttemptRecord]) -> String {
        var lines = meta.map { "meta," + escape($0.0) + "," + escape($0.1) }
        lines.append("")
        lines.append(header.joined(separator: ","))
        lines += records.map(row)
        return lines.joined(separator: "\n") + "\n"
    }
}

/// The numbers Phase 0 has to report (SPEC "Passes when").
public struct Phase0Summary: Sendable, Equatable {
    public struct Group: Sendable, Equatable {
        public var attempts: Int
        public var hits: Int
        public var medianDelayMs: Double?
        public var hitRate: Double { attempts == 0 ? 0 : Double(hits) / Double(attempts) }
    }

    public var singles: Group
    public var pedal: Group
    /// Keyed by "chords2/verifier", "chords3/basic-pitch@300ms", ...
    public var chords: [String: Group]
    /// Single-note accuracy per MIDI note, for spotting weak registers.
    public var singlesPerNote: [Int: Group]

    public var singlesPass: Bool { singles.attempts > 0 && singles.hitRate >= 0.95 && (singles.medianDelayMs ?? .infinity) < 120 }

    public static func compute(_ records: [AttemptRecord]) -> Phase0Summary {
        func group(_ rs: [AttemptRecord]) -> Group {
            let delays = rs.filter(\.isHit).compactMap(\.delayMs)
            return Group(attempts: rs.count, hits: rs.filter(\.isHit).count, medianDelayMs: CalibrationMath.median(delays))
        }
        let live = records.filter { $0.verdict != .skipped }
        let singles = live.filter { $0.section == .singles && $0.method == .pitch }
        var perNote: [Int: Group] = [:]
        for (midi, rs) in Dictionary(grouping: singles, by: { $0.expected.first ?? 0 }) { perNote[midi] = group(rs) }
        let chordRecords = live.filter { $0.section.isChord }
        let chords = Dictionary(grouping: chordRecords) { r in
            "\(r.section.rawValue)/\(r.method.rawValue)" + (r.postRollMs.map { "@\(Int($0))ms" } ?? "")
        }.mapValues(group)
        return Phase0Summary(
            singles: group(singles),
            pedal: group(live.filter { $0.section == .pedal && $0.method == .pitch }),
            chords: chords,
            singlesPerNote: perNote
        )
    }
}
