import Foundation

/// Maps between beats and audio-clock seconds (SPEC "Transport": clock from audio time, tempo,
/// count-in, loop region, wait mode). A value type: the owner passes the current clock time in,
/// so it is deterministic and testable.
public struct Transport: Sendable, Equatable {
    public enum State: Sendable, Equatable { case stopped, running, paused, waiting }

    public var bpm: Double
    /// 100 = written tempo.
    public var tempoPercent: Double = 100
    public var countInBeats: Double = 0
    /// Beats [lower, upper): reaching `upper` jumps back to `lower`.
    public var loop: Range<Double>?
    public private(set) var state: State = .stopped
    /// Clock time at which `anchorBeat` is (or was) under the playhead.
    private var anchorTime: TimeInterval = 0
    private var anchorBeat: Double = 0

    public init(bpm: Double, tempoPercent: Double = 100) {
        self.bpm = bpm
        self.tempoPercent = tempoPercent
    }

    public var secondsPerBeat: Double { 60 / (bpm * tempoPercent / 100) }

    /// Starts at `beat` after the count-in; during the count-in `beat(at:)` is negative relative to it.
    public mutating func start(at time: TimeInterval, fromBeat beat: Double = 0) {
        anchorBeat = beat
        anchorTime = time + countInBeats * secondsPerBeat
        state = .running
    }

    public mutating func pause(at time: TimeInterval) {
        guard state == .running else { return }
        anchorBeat = beat(at: time)
        anchorTime = time
        state = .paused
    }

    public mutating func resume(at time: TimeInterval) {
        guard state == .paused || state == .waiting else { return }
        anchorTime = time
        state = .running
    }

    /// Wait mode: hold the playhead on `beat` until `resume`.
    public mutating func wait(atBeat beat: Double, time: TimeInterval) {
        anchorBeat = beat
        anchorTime = time
        state = .waiting
    }

    public mutating func stop() { state = .stopped; anchorBeat = 0 }

    /// Playhead position in beats. Negative during the count-in.
    public func beat(at time: TimeInterval) -> Double {
        guard state == .running else { return anchorBeat }
        let raw = anchorBeat + (time - anchorTime) / secondsPerBeat
        guard let loop, raw >= loop.upperBound, anchorBeat < loop.upperBound, loop.upperBound > loop.lowerBound else { return raw }
        // Wrap only for the part after the anchor reached the loop end.
        return loop.lowerBound + (raw - loop.upperBound).truncatingRemainder(dividingBy: loop.upperBound - loop.lowerBound)
    }

    /// Clock time at which `beat` is reached, assuming no pause and no loop wrap.
    public func time(ofBeat beat: Double) -> TimeInterval { anchorTime + (beat - anchorBeat) * secondsPerBeat }
}
