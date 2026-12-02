import Foundation

/// Energy-rise onset detector on short blocks, in two bands at once:
/// - full band: catches low and middle notes, whose energy pre-emphasis would remove
///   (Phase 0 recordings: more than half the attacks were missed with pre-emphasis only);
/// - pre-emphasised: brings out the broadband hammer transient of a re-struck ringing note.
/// An attack fires when either band rises above its own recent peak.
public struct OnsetDetector: Sendable {
    public struct Config: Sendable, Codable, Equatable {
        /// Block length in seconds (energy resolution).
        public var blockDuration: Double = 0.0027
        /// An attack fires when block energy exceeds the reference by this ratio (power, 2.5 ≈ +4 dB).
        public var riseRatio: Double = 2.5
        /// The reference is the loudest block in this look-back span, seconds. A real attack
        /// beats even the recent peak; a decaying or beating note never does.
        public var referenceSpan: Double = 0.03
        /// Minimum time between two attacks, seconds.
        public var refractory: Double = 0.06
        /// Block RMS must also exceed noise floor × this factor.
        public var noiseFactor: Double = 3
        public var preEmphasis: Float = 0.97

        public init() {}
    }

    public let config: Config
    public let sampleRate: Double
    public var noiseFloorRMS: Double
    public let blockSize: Int

    private var blockFill = 0
    private var blockEnergy = 0.0
    private var blockEnergyFull = 0.0
    private var recent: [Double]
    private var recentFull: [Double]
    private var recentIndex = 0
    private var previousSample: Float = 0
    private var samplesSeen: Int64 = 0
    private var lastAttack: Int64 = .min / 2

    public init(sampleRate: Double, noiseFloorRMS: Double, config: Config = Config()) {
        self.sampleRate = sampleRate
        self.noiseFloorRMS = noiseFloorRMS
        self.config = config
        blockSize = max(16, Int(sampleRate * config.blockDuration))
        recent = [Double](repeating: 0, count: max(2, Int((config.referenceSpan / config.blockDuration).rounded(.up))))
        recentFull = recent
    }

    /// Processes samples; returns the absolute sample index of every attack found
    /// (index of the first sample of the block that crossed the threshold).
    public mutating func process(_ x: UnsafeBufferPointer<Float>) -> [Int64] {
        var attacks: [Int64] = []
        let refractorySamples = Int64(config.refractory * sampleRate)
        // Pre-emphasis gain on white noise is about 1 + 0.97² ≈ 1.94 in power.
        let floorPower = pow(max(noiseFloorRMS, 1e-5) * config.noiseFactor, 2) * 1.94
        for s in x {
            let e = s - config.preEmphasis * previousSample
            previousSample = s
            blockEnergy += Double(e * e)
            blockEnergyFull += Double(s * s)
            blockFill += 1
            samplesSeen += 1
            if blockFill == blockSize {
                let power = blockEnergy / Double(blockSize)
                let powerFull = blockEnergyFull / Double(blockSize)
                let blockStart = samplesSeen - Int64(blockSize)
                let rises = (power > (recent.max() ?? 0) * config.riseRatio && power > floorPower)
                    || (powerFull > (recentFull.max() ?? 0) * config.riseRatio && powerFull > floorPower / 1.94)
                // Ignore the very first reference span: there is nothing to compare against yet.
                if rises, samplesSeen > Int64(recent.count * blockSize),
                   blockStart - lastAttack >= refractorySamples {
                    attacks.append(blockStart)
                    lastAttack = blockStart
                }
                recent[recentIndex] = power
                recentFull[recentIndex] = powerFull
                recentIndex = (recentIndex + 1) % recent.count
                blockEnergy = 0
                blockEnergyFull = 0
                blockFill = 0
            }
        }
        return attacks
    }
}
