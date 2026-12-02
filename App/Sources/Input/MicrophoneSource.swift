import Foundation
import PianoCore
import Synchronization

/// Forwards play-mode events from the analysis queue to whichever microphone source is active.
final class EventRelay: Sendable {
    private let target = Mutex<AsyncStream<NoteEvent>.Continuation?>(nil)
    func attach(_ c: AsyncStream<NoteEvent>.Continuation) { target.withLock { $0 = c } }
    func detach() { target.withLock { $0 = nil } }
    func send(_ events: [NoteEvent]) { target.withLock { c in events.forEach { c?.yield($0) } } }
}

/// The microphone as a `NoteInputSource`: detection runs in `AnalysisEngine`, mapped to
/// events by PianoCore's `MicEventMapper`. One instance per play session.
final class MicrophoneSource: NoteInputSource, @unchecked Sendable {
    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { "The microphone could not start." }
    }

    let events: AsyncStream<NoteEvent>
    private let continuation: AsyncStream<NoteEvent>.Continuation
    private let engine: AnalysisEngine
    private let relay: EventRelay
    private let startAudio: @MainActor @Sendable () async -> Bool

    init(engine: AnalysisEngine, relay: EventRelay, startAudio: @escaping @MainActor @Sendable () async -> Bool) {
        (events, continuation) = AsyncStream.makeStream(of: NoteEvent.self)
        self.engine = engine
        self.relay = relay
        self.startAudio = startAudio
    }

    func start() async throws {
        guard await startAudio() else { throw Failure.unavailable }
        relay.attach(continuation)
        engine.startPlay(expected: [])
    }

    func stop() {
        engine.stopPlay()
        relay.detach()
        continuation.finish()
    }

    func expect(_ midiNotes: [Int]) { engine.expect(midiNotes) }
}
