import Foundation

/// Wait mode (SPEC): the song stops on each step until its notes are played.
/// - Right notes light up as they come; the step advances when all are played.
/// - A wrong key turns red only on a confident single-note detection. Chords from the
///   microphone never show Wrong, because the verifier cannot see extra notes (D23).
/// - "Skip, I played it" always advances.
/// - Input outside the scored range is ignored.
public final class WaitModeSession {
    public enum Output: Sendable, Equatable {
        case correct(midi: Int, step: Int)
        case wrong(midi: Int, step: Int)
        case stepDone(step: Int, firstTry: Bool, skipped: Bool)
        case finished(Summary)
    }

    public struct Summary: Sendable, Equatable, Codable {
        public var steps = 0
        public var firstTry = 0
        public var wrongPresses = 0
        public var skipped = 0
        /// Share of steps played without a wrong key and without skipping.
        public var accuracy: Double { steps == 0 ? 0 : Double(firstTry) / Double(steps) }
    }

    public struct Config: Sendable, Equatable {
        /// Microphone detections below this confidence never count as wrong.
        public var wrongConfidence = 0.85
        /// After a step is done, the microphone may re-report one of its notes for a moment.
        public var previousStepGrace: TimeInterval = 0.4
        public var scoredRange = Judge.scoredRange
        public init() {}
    }

    public let steps: [PlayStep]
    public let config: Config
    public private(set) var stepIndex = 0
    public private(set) var played: Set<Int> = []
    public private(set) var summary = Summary()
    private var wrongThisStep = 0
    private var lastAdvance: (time: TimeInterval, notes: Set<Int>, source: NoteEvent.Source?)?
    /// Keeps microphone mistakes (ringing notes, overtones) from showing as wrong keys.
    public var wrongFilter = MicWrongFilter()

    public init(steps: [PlayStep], config: Config = Config()) {
        self.steps = steps
        self.config = config
    }

    public var current: PlayStep? { steps.indices.contains(stepIndex) ? steps[stepIndex] : nil }
    public var isFinished: Bool { current == nil }
    /// Notes of the current step still to be played.
    public var remaining: [Int] { current.map { $0.midiNotes.filter { !played.contains($0) } } ?? [] }

    public func handle(_ e: NoteEvent) -> [Output] {
        guard e.kind == .on, let step = current, config.scoredRange.contains(e.midi) else { return [] }
        let notes = step.midiNotes
        if notes.contains(e.midi) {
            wrongFilter.record(e)
            guard played.insert(e.midi).inserted else { return [] }
            var out: [Output] = [.correct(midi: e.midi, step: step.id)]
            if played.count == Set(notes).count { out += advance(at: e.time, source: e.source, skipped: false) }
            return out
        }
        if let last = lastAdvance, e.source == .mic, last.source == .mic, last.notes.contains(e.midi), e.time - last.time < config.previousStepGrace { return [] }
        if e.source == .mic, notes.count > 1 || e.confidence < config.wrongConfidence { return [] }
        let around = steps[max(0, stepIndex - 2)...min(steps.count - 1, stepIndex + 1)].flatMap(\.midiNotes)
        guard wrongFilter.allowsWrong(e, nearby: around) else { return [] }
        wrongThisStep += 1
        summary.wrongPresses += 1
        return [.wrong(midi: e.midi, step: step.id)]
    }

    /// "Skip, I played it."
    public func skip(at time: TimeInterval = 0) -> [Output] {
        guard current != nil else { return [] }
        return advance(at: time, source: nil, skipped: true)
    }

    public func restart() {
        stepIndex = 0; played = []; summary = Summary(); wrongThisStep = 0; lastAdvance = nil; wrongFilter.reset()
    }

    private func advance(at time: TimeInterval, source: NoteEvent.Source?, skipped: Bool) -> [Output] {
        guard let step = current else { return [] }
        let firstTry = !skipped && wrongThisStep == 0
        summary.steps += 1
        if firstTry { summary.firstTry += 1 }
        if skipped { summary.skipped += 1 }
        lastAdvance = (time, Set(step.midiNotes), source)
        stepIndex += 1
        played = []
        wrongThisStep = 0
        var out: [Output] = [.stepDone(step: step.id, firstTry: firstTry, skipped: skipped)]
        if isFinished { out.append(.finished(summary)) }
        return out
    }
}
