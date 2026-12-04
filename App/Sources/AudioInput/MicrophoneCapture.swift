import AVFoundation
import PianoCore
import Synchronization

/// Captures the microphone with AVAudioEngine and an AVAudioSinkNode.
///
/// Why a sink node and not `installTap`: the tap's buffer size is limited to 100–400 ms
/// (AVAudioNode.h, iOS 27.2 SDK), which alone would break the 120 ms delay target.
/// The sink block runs on the realtime I/O thread at the I/O buffer size (~5 ms) and only
/// copies samples into a lock-free ring; all analysis happens on another queue.
final class MicrophoneCapture: @unchecked Sendable {
    let ring: SPSCRingBuffer
    let clock = AudioClock()
    private let engine = AVAudioEngine()
    private var sink: AVAudioSinkNode?
    private(set) var sampleRate: Double = 48000
    private(set) var isRunning = false

    init(ringSeconds: Double = 2) {
        ring = SPSCRingBuffer(capacity: Int(ringSeconds * 96000))
    }

    /// The audio session must be active before this is called.
    func start() throws {
        guard !isRunning else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CaptureError.noInput }
        sampleRate = format.sampleRate

        if sink == nil {
            let node = Self.makeSink(ring: ring, clock: clock)
            engine.attach(node)
            sink = node
        }
        engine.disconnectNodeInput(sink!)
        engine.connect(input, to: sink!, format: format)
        clock.reset()
        engine.prepare()
        try engine.start()
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        engine.stop()
        isRunning = false
    }

    /// Built in a nonisolated static context so the block carries no actor isolation:
    /// it is called on the realtime audio thread. No allocation, no locks.
    private static func makeSink(ring: SPSCRingBuffer, clock: AudioClock) -> AVAudioSinkNode {
        AVAudioSinkNode { timestamp, frameCount, inputData in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
            guard let first = buffers.first, let data = first.mData else { return noErr }
            let channels = Int(max(1, first.mNumberChannels))
            let samples = data.assumingMemoryBound(to: Float.self)
            if timestamp.pointee.mFlags.contains(.hostTimeValid) {
                clock.update(hostTime: timestamp.pointee.mHostTime, sampleIndex: ring.totalWritten)
            }
            if channels == 1 {
                ring.write(samples, count: Int(frameCount))
            } else {
                // Interleaved multichannel input is unusual on iPhone; take channel 0 one sample at a time.
                for i in 0..<Int(frameCount) { ring.write(samples + i * channels, count: 1) }
            }
            return noErr
        }
    }

    enum CaptureError: LocalizedError {
        case noInput
        var errorDescription: String? { "No microphone input is available." }
    }
}

/// Maps host time (the display clock) to audio sample indices, so visual beats and
/// detected attacks can be compared on one clock. Written by the audio thread (seqlock).
final class AudioClock: @unchecked Sendable {
    private let sequence = Atomic<Int>(0)
    private let hostTime = Atomic<UInt64>(0)
    private let sample = Atomic<Int>(0)

    func reset() {
        sequence.store(0, ordering: .releasing)
    }

    func update(hostTime h: UInt64, sampleIndex s: Int) {
        let seq = sequence.load(ordering: .relaxed)
        sequence.store(seq + 1, ordering: .releasing)
        hostTime.store(h, ordering: .relaxed)
        sample.store(s, ordering: .relaxed)
        sequence.store(seq + 2, ordering: .releasing)
    }

    /// Host seconds (CACurrentMediaTime clock) of a ring sample index. Inverse of `sampleIndex`.
    func hostSeconds(forSampleIndex index: Int64, sampleRate: Double) -> Double? {
        for _ in 0..<8 {
            let s1 = sequence.load(ordering: .acquiring)
            if s1 == 0 { return nil }
            if s1 & 1 == 1 { continue }
            let h = hostTime.load(ordering: .relaxed)
            let s = sample.load(ordering: .relaxed)
            if sequence.load(ordering: .acquiring) == s1 {
                return AVAudioTime.seconds(forHostTime: h) + Double(index - Int64(s)) / sampleRate
            }
        }
        return nil
    }

    /// Sample index corresponding to `hostSeconds` (same clock as CACurrentMediaTime).
    func sampleIndex(forHostSeconds seconds: Double, sampleRate: Double) -> Int64? {
        for _ in 0..<8 {
            let s1 = sequence.load(ordering: .acquiring)
            if s1 == 0 { return nil }
            if s1 & 1 == 1 { continue }
            let h = hostTime.load(ordering: .relaxed)
            let s = sample.load(ordering: .relaxed)
            if sequence.load(ordering: .acquiring) == s1 {
                let refSeconds = AVAudioTime.seconds(forHostTime: h)
                return Int64(s) + Int64(((seconds - refSeconds) * sampleRate).rounded())
            }
        }
        return nil
    }
}
