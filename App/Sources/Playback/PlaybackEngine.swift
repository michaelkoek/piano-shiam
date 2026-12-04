import AVFoundation
import Foundation
import os

private let log = Logger(subsystem: "piano.shiam", category: "playback")

/// Piano sound for Listen mode, the other hand in Practice, and the count-in click:
/// an `AVAudioUnitSampler` loaded with the bundled Upright Piano KW SoundFont (CC0, FreePats).
/// Its own `AVAudioEngine`, next to the microphone engine, in the same play-and-record session.
final class PlaybackEngine: @unchecked Sendable {
    enum Failure: LocalizedError {
        case missingSoundFont
        var errorDescription: String? { "The piano sound file is missing from the app." }
    }

    private let engine = AVAudioEngine()
    private let sampler = AVAudioUnitSampler()
    /// Catches peaks from the extra gain so chords do not distort.
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
    /// Measurement mode (needed for accurate pitch from the microphone) turns off the iPhone
    /// speaker's loudness processing; the piano was measured at about -46 dBFS at full volume.
    static let boostDB: Float = 10
    private(set) var isRunning = false
    private var observer: NSObjectProtocol?
    private var notesPlayed = 0

    func start() throws {
        guard !isRunning else { return }
        guard let url = Bundle.main.url(forResource: "UprightPianoKW", withExtension: "sf2") else { throw Failure.missingSoundFont }
        // Without the microphone (permission denied) nobody has set up the session yet.
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
            try session.setActive(true)
        }
        if engine.attachedNodes.contains(sampler) == false {
            engine.attach(sampler)
            engine.attach(limiter)
            engine.connect(sampler, to: limiter, format: nil)
            engine.connect(limiter, to: engine.mainMixerNode, format: nil)
        }
        // Melodic bank MSB 0x79, LSB 0, program 0 (the bank's only preset).
        try sampler.loadSoundBankInstrument(at: url, program: 0, bankMSB: 0x79, bankLSB: 0)
        sampler.overallGain = Self.boostDB
        engine.prepare()
        try engine.start()
        isRunning = true
        // iOS stops an engine when the audio setup changes (route, sample rate, the microphone
        // engine starting). Start it again, or the piano goes silent.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            log.notice("configuration change; restarting")
            self?.restartIfNeeded()
        }
        log.notice("started: category \(session.category.rawValue, privacy: .public) mode \(session.mode.rawValue, privacy: .public) route \(session.currentRoute.outputs.map(\.portName).joined(separator: ","), privacy: .public) volume \(session.outputVolume)")
    }

    private func restartIfNeeded() {
        guard isRunning, !engine.isRunning else { return }
        do { try engine.start(); log.notice("engine restarted") } catch { log.error("restart failed: \(error.localizedDescription, privacy: .public)") }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        allNotesOff()
        engine.stop()
        isRunning = false
    }

    func noteOn(_ midi: Int, velocity: Int) {
        guard isRunning, (0...127).contains(midi) else { return }
        restartIfNeeded()
        notesPlayed += 1
        if notesPlayed == 1 || notesPlayed % 50 == 0 { log.notice("noteOn #\(self.notesPlayed) midi \(midi) vel \(velocity) running \(self.engine.isRunning) gain \(self.sampler.overallGain)") }
        sampler.startNote(UInt8(midi), withVelocity: UInt8(max(1, min(127, velocity))), onChannel: 0)
    }

    func noteOff(_ midi: Int) {
        guard isRunning, (0...127).contains(midi) else { return }
        sampler.stopNote(UInt8(midi), onChannel: 0)
    }

    /// Count-in click: a short high note, accented on the downbeat.
    func click(accent: Bool) {
        let note = accent ? 96 : 91
        noteOn(note, velocity: accent ? 100 : 70)
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.06) { [weak self] in self?.noteOff(note) }
    }

    func allNotesOff() {
        guard isRunning else { return }
        for m in 0...127 { sampler.stopNote(UInt8(m), onChannel: 0) }
    }

    /// Time from starting a note to hearing it.
    static var outputLatency: Double {
        let s = AVAudioSession.sharedInstance()
        return s.outputLatency + s.ioBufferDuration
    }
}
