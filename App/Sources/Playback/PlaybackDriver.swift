import Foundation
import PianoCore
import QuartzCore
import Synchronization

/// Runs the transport for Listen and Practice: every 5 ms on its own queue it asks the
/// PianoCore `NoteScheduler` what the playhead has crossed and plays it, timed so the sound is
/// heard when the sheet shows the beat (beat at now + output latency). The transport lives here,
/// behind a lock, and the sheet reads it at draw time, so picture and sound share one clock.
final class PlaybackDriver: @unchecked Sendable {
    struct Events: Sendable {
        /// A note started or stopped by the app (keys light up).
        var sounding: @Sendable (Int, Bool) -> Void
        /// The playhead passed the end of the song (no loop).
        var finished: @Sendable () -> Void
        /// The playhead jumped back to the loop start.
        var looped: @Sendable () -> Void
    }

    struct SyncStats: Sendable { var notes = 0; var maxErrorMs = 0.0; var meanErrorMs = 0.0 }

    private let queue = DispatchQueue(label: "piano.playback", qos: .userInteractive)
    private let state: Mutex<Transport>
    private let stats = Mutex(SyncStats())
    private let sound: PlaybackEngine
    private let song: Song
    private let events: Events
    private var timer: DispatchSourceTimer?
    private var scheduler: NoteScheduler
    private var lastBeat = -Double.infinity
    private var clickAudible = true
    private var endBeat: Double

    init(song: Song, sound: PlaybackEngine, events: Events) {
        self.song = song
        self.sound = sound
        self.events = events
        state = Mutex(Transport(bpm: song.bpm))
        scheduler = NoteScheduler(song: song, hands: [])
        endBeat = song.lengthInBeats
    }

    var transport: Transport { state.withLock { $0 } }
    var syncStats: SyncStats { stats.withLock { $0 } }

    /// Beat shown on screen at host time `now`.
    func beat(at now: Double) -> Double { state.withLock { $0.beat(at: now) } }

    /// Starts from `beat` after a one-bar count-in. `hands` are played by the app.
    func start(fromBeat beat: Double, tempoPercent: Double, loop: Range<Double>?, hands: Set<Song.Hand>, clickAudible: Bool) {
        queue.async { [self] in
            stopTimer()
            for c in scheduler.reset() { perform(c) }
            scheduler = NoteScheduler(song: song, hands: hands)
            scheduler.countInBeats = song.beatsPerBar
            scheduler.beatsPerBar = song.beatsPerBar
            self.clickAudible = clickAudible
            stats.withLock { $0 = SyncStats() }
            state.withLock {
                $0.tempoPercent = tempoPercent
                $0.countInBeats = song.beatsPerBar
                $0.loop = loop
                $0.start(at: CACurrentMediaTime(), fromBeat: beat)
            }
            lastBeat = -.infinity
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .microseconds(500))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    func pause() {
        queue.async { [self] in
            stopTimer()
            state.withLock { $0.pause(at: CACurrentMediaTime()) }
            for c in scheduler.reset() { perform(c) }
        }
    }

    func stop() {
        queue.sync {
            stopTimer()
            for c in scheduler.reset() { perform(c) }
            state.withLock { $0.stop() }
        }
    }

    /// Holds the playhead (Wait mode uses the transport only for display).
    func hold(atBeat beat: Double) {
        state.withLock { $0.wait(atBeat: beat, time: CACurrentMediaTime()) }
    }

    func setLoop(_ loop: Range<Double>?) { queue.async { [self] in state.withLock { $0.loop = loop } } }

    private func stopTimer() { timer?.cancel(); timer = nil }

    private func tick() {
        let now = CACurrentMediaTime()
        let latency = PlaybackEngine.outputLatency
        let (heard, loop) = state.withLock { ($0.beat(at: now + latency), $0.loop) }
        if heard < lastBeat { events.looped() }
        let t = transport
        for c in scheduler.advance(to: heard, loop: loop) {
            perform(c)
            if case .noteOn(_, _, let key) = c, let note = song.tracks.first(where: { $0.hand == key.hand })?.notes[key.index] {
                // Sound starts at now + latency; the sheet shows the note's beat at time(ofBeat:).
                // Only meaningful between loop wraps, where time(ofBeat:) is valid.
                let error = abs(now + latency - t.time(ofBeat: note.start)) * 1000
                if error < 1000 {
                    stats.withLock { s in
                        s.meanErrorMs = (s.meanErrorMs * Double(s.notes) + error) / Double(s.notes + 1)
                        s.notes += 1
                        s.maxErrorMs = max(s.maxErrorMs, error)
                    }
                }
            }
        }
        lastBeat = heard
        if loop == nil, heard > endBeat + 0.5 {
            stopTimer()
            for c in scheduler.reset() { perform(c) }
            events.finished()
        }
    }

    private func perform(_ c: NoteScheduler.Command) {
        switch c {
        case .noteOn(let m, let v, _): sound.noteOn(m, velocity: v); events.sounding(m, true)
        case .noteOff(let m): sound.noteOff(m); events.sounding(m, false)
        case .click(let accent): if clickAudible { sound.click(accent: accent) }
        }
    }
}
