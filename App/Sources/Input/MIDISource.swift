import CoreMIDI
import Foundation
import PianoCore

/// A USB (class-compliant) MIDI keyboard as a `NoteInputSource`. Listens to every MIDI source,
/// and reconnects when devices are plugged in. Uses the MIDI 1.0 Universal MIDI Packet API
/// (`MIDIInputPortCreateWithProtocol`, iOS 14+), checked against the iOS 27.2 SDK headers.
final class MIDISource: NoteInputSource, @unchecked Sendable {
    let events: AsyncStream<NoteEvent>
    private let continuation: AsyncStream<NoteEvent>.Continuation
    private let clock: @Sendable () -> TimeInterval
    private var client = MIDIClientRef()
    private var port = MIDIPortRef()

    init(clock: @escaping @Sendable () -> TimeInterval) {
        (events, continuation) = AsyncStream.makeStream(of: NoteEvent.self)
        self.clock = clock
    }

    /// Number of MIDI sources currently connected (0 when no keyboard is plugged in).
    static var sourceCount: Int { MIDIGetNumberOfSources() }

    func start() async throws {
        guard client == 0 else { return }
        var status = MIDIClientCreateWithBlock("Piano Shiam" as CFString, &client) { [weak self] note in
            if note.pointee.messageID == .msgSetupChanged { self?.connectAll() }
        }
        guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        let continuation = continuation, clock = clock
        status = MIDIInputPortCreateWithProtocol(client, "Keys" as CFString, ._1_0, &port) { list, _ in
            for packet in list.unsafeSequence() {
                Self.parse(packet) { kind, midi in
                    continuation.yield(NoteEvent(kind: kind, midi: midi, time: clock(), confidence: 1, source: .midi))
                }
            }
        }
        guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        connectAll()
    }

    func stop() {
        if port != 0 { MIDIPortDispose(port); port = 0 }
        if client != 0 { MIDIClientDispose(client); client = 0 }
        continuation.finish()
    }

    func expect(_ midiNotes: [Int]) {}

    private func connectAll() {
        guard port != 0 else { return }
        for i in 0..<MIDIGetNumberOfSources() {
            MIDIPortConnectSource(port, MIDIGetSource(i), nil) // already connected sources are left as they are
        }
    }

    /// MIDI 1.0 channel voice messages inside UMP words (message type 0x2).
    static func parse(_ packet: UnsafePointer<MIDIEventPacket>, _ emit: (NoteEvent.Kind, Int) -> Void) {
        let count = Int(packet.pointee.wordCount)
        withUnsafeBytes(of: packet.pointee.words) { raw in
            let words = raw.bindMemory(to: UInt32.self)
            var i = 0
            while i < min(count, words.count) {
                let w = words[i]
                let type = w >> 28
                if type == 0x2 {
                    let status = (w >> 20) & 0xF, note = Int((w >> 8) & 0x7F), velocity = w & 0x7F
                    if status == 0x9, velocity > 0 { emit(.on, note) }
                    else if status == 0x8 || status == 0x9 { emit(.off, note) }
                }
                switch type {
                case 0x3, 0x4, 0x8, 0x9, 0xA: i += 2
                case 0xB, 0xC: i += 3
                case 0x5, 0xD, 0xE, 0xF: i += 4
                default: i += 1
                }
            }
        }
    }
}
