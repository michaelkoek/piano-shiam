import AVFoundation
import UIKit

/// Audio session setup and the iOS audio rules from SPEC "Constraints":
/// play-and-record with measurement mode (no voice processing: echo cancellation and
/// gain control distort pitch), microphone permission, interruptions and route changes.
@MainActor
final class AudioSessionController {
    enum Permission { case undetermined, denied, granted }

    struct RouteInfo: Sendable {
        var inputs: [String]
        var outputs: [String]
        var headphones: Bool
        var sampleRate: Double
        var ioBufferDuration: Double
        var inputLatency: Double
        var outputLatency: Double
    }

    /// Called when audio must pause: an interruption began, or the route changed.
    var onPause: ((String) -> Void)?
    var onMediaServicesReset: (() -> Void)?

    private var observers: [NSObjectProtocol] = []

    var permission: Permission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .granted
        case .denied: .denied
        default: .undetermined
        }
    }

    func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func configure() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
        try session.setPreferredSampleRate(48000)
        try session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)
        startObserving()
    }

    func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    var route: RouteInfo {
        let s = AVAudioSession.sharedInstance()
        let outputs = s.currentRoute.outputs
        let headphonePorts: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .usbAudio]
        return RouteInfo(
            inputs: s.currentRoute.inputs.map { "\($0.portName) (\($0.portType.rawValue))" },
            outputs: outputs.map { "\($0.portName) (\($0.portType.rawValue))" },
            headphones: outputs.contains { headphonePorts.contains($0.portType) },
            sampleRate: s.sampleRate,
            ioBufferDuration: s.ioBufferDuration,
            inputLatency: s.inputLatency,
            outputLatency: s.outputLatency
        )
    }

    private func startObserving() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                if raw == AVAudioSession.InterruptionType.began.rawValue {
                    self?.onPause?("Interrupted (call, Siri or another app)")
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                guard let raw, let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
                switch reason {
                case .newDeviceAvailable: self?.onPause?("Audio device connected")
                case .oldDeviceUnavailable: self?.onPause?("Audio device removed")
                default: break
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onMediaServicesReset?() }
        })
    }
}
