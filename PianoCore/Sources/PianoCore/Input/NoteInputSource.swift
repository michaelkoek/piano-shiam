import Foundation

/// SPEC "Architecture": every input source emits the same `NoteEvent`, so the judge and the
/// views never know where a note came from.
public protocol NoteInputSource: AnyObject {
    var events: AsyncStream<NoteEvent> { get }
    func start() async throws
    func stop()
    /// The notes due next. Used by the microphone source only.
    func expect(_ midiNotes: [Int])
}

/// On-screen keyboard. The view calls `press` and `release`; times come from `clock`.
public final class TouchSource: NoteInputSource, @unchecked Sendable {
    public let events: AsyncStream<NoteEvent>
    private let continuation: AsyncStream<NoteEvent>.Continuation
    private let clock: @Sendable () -> TimeInterval

    public init(clock: @escaping @Sendable () -> TimeInterval) {
        (events, continuation) = AsyncStream.makeStream(of: NoteEvent.self)
        self.clock = clock
    }

    public func start() async throws {}
    public func stop() { continuation.finish() }
    public func expect(_ midiNotes: [Int]) {}

    public func press(_ midi: Int) { continuation.yield(NoteEvent(kind: .on, midi: midi, time: clock(), confidence: 1, source: .touch)) }
    public func release(_ midi: Int) { continuation.yield(NoteEvent(kind: .off, midi: midi, time: clock(), confidence: 1, source: .touch)) }
}

/// Replays a recorded event log (SPEC: used for automated tests and for debugging detection).
/// With `realTime` false every event is delivered at once, in order.
public final class SimulatedSource: NoteInputSource, @unchecked Sendable {
    public let events: AsyncStream<NoteEvent>
    private let continuation: AsyncStream<NoteEvent>.Continuation
    private let log: [NoteEvent]
    private let realTime: Bool
    private var task: Task<Void, Never>?
    public private(set) var expectations: [[Int]] = []

    public init(log: [NoteEvent], realTime: Bool = false) {
        (events, continuation) = AsyncStream.makeStream(of: NoteEvent.self)
        self.log = log.sorted { $0.time < $1.time }
        self.realTime = realTime
    }

    public func start() async throws {
        let log = log, realTime = realTime, continuation = continuation
        task = Task {
            let t0 = log.first?.time ?? 0
            let started = ContinuousClock.now
            for e in log {
                if realTime {
                    try? await Task.sleep(until: started + .milliseconds(Int((e.time - t0) * 1000)), clock: .continuous)
                }
                if Task.isCancelled { break }
                continuation.yield(NoteEvent(kind: e.kind, midi: e.midi, time: e.time, confidence: e.confidence, source: .simulated))
            }
            continuation.finish()
        }
    }

    public func stop() { task?.cancel(); continuation.finish() }
    public func expect(_ midiNotes: [Int]) { expectations.append(midiNotes) }
}
