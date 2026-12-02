import Foundation

/// A verdict on one expected note (SPEC "Scoring, feedback and recording").
public enum Verdict: Sendable, Equatable, Codable {
    case perfect, good, early, late
    case wrong(played: Int)
    case notHeard
}

/// Timing windows, half-widths in seconds. SPEC starting values; scaled for slow tempo.
public struct HitWindows: Sendable, Equatable, Codable {
    public var perfect: Double = 0.08
    public var good: Double = 0.16
    public var outer: Double = 0.30
    public init() {}

    /// Slower tempo widens the windows in proportion (never narrows them).
    public func scaled(tempoPercent: Double) -> HitWindows {
        let k = max(1, 100 / max(tempoPercent, 1))
        var w = self
        w.perfect *= k; w.good *= k; w.outer *= k
        return w
    }
}

public enum Judge {
    /// Notes that can be scored (SPEC "Phase 0 results"): C2...C6. Input outside it is ignored.
    public static let scoredRange = 36...84

    /// Verdict for the right pitch played `offset` seconds after its due time (latency already
    /// compensated). Nil when outside the outer window. A note without a detected attack is
    /// timed up to ~85 ms late (D23), so it earns at most Good.
    public static func timing(offset: Double, windows: HitWindows, hasAttack: Bool = true) -> Verdict? {
        let a = abs(offset)
        if a <= windows.perfect { return hasAttack ? .perfect : .good }
        if a <= windows.good { return .good }
        if a <= windows.outer { return offset < 0 ? .early : .late }
        return nil
    }
}
