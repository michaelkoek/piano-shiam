import CoreML
import PianoCore

/// Spotify's Basic Pitch (Apache-2.0) in its published Core ML form
/// (basic_pitch/saved_models/icassp_2022/nmp.mlpackage). Phase 0 runs it next to
/// the expected-chord verifier and records hit rate and delay; it is not live-scored.
final class BasicPitchModel: @unchecked Sendable {
    private let model: MLModel

    init() throws {
        guard let url = Bundle.main.url(forResource: "nmp", withExtension: "mlmodelc") else {
            throw ModelError.missing
        }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        model = try MLModel(contentsOf: url, configuration: config)
        // Warm-up: the first prediction includes one-time setup we do not want in the delay numbers.
        _ = try? predict([Float](repeating: 0, count: BasicPitch.inputSamples))
    }

    /// `input` has BasicPitch.inputSamples samples at 22050 Hz.
    /// Returns row-major [172 × 88] note and onset probabilities.
    func predict(_ input: [Float]) throws -> (note: [Float], onset: [Float]) {
        let array = try MLMultiArray(shape: [1, NSNumber(value: BasicPitch.inputSamples), 1], dataType: .float32)
        let pointer = array.dataPointer.assumingMemoryBound(to: Float.self)
        input.withUnsafeBufferPointer { pointer.update(from: $0.baseAddress!, count: min(input.count, BasicPitch.inputSamples)) }
        let features = try MLDictionaryFeatureProvider(dictionary: ["input_2": MLFeatureValue(multiArray: array)])
        let output = try model.prediction(from: features)
        guard let note = output.featureValue(for: "Identity_1")?.multiArrayValue,
              let onset = output.featureValue(for: "Identity_2")?.multiArrayValue else { throw ModelError.badOutput }
        return (Self.flatten(note), Self.flatten(onset))
    }

    /// Reads a [1, frames, 88] array honouring its strides and element type.
    private static func flatten(_ a: MLMultiArray) -> [Float] {
        let frames = a.shape[1].intValue, pitches = a.shape[2].intValue
        let s1 = a.strides[1].intValue, s2 = a.strides[2].intValue
        var out = [Float](repeating: 0, count: BasicPitch.frames * BasicPitch.pitches)
        for f in 0..<min(frames, BasicPitch.frames) {
            for k in 0..<min(pitches, BasicPitch.pitches) {
                let i = f * s1 + k * s2
                let v: Float
                switch a.dataType {
                case .float32: v = a.dataPointer.assumingMemoryBound(to: Float.self)[i]
                case .float16: v = Float(a.dataPointer.assumingMemoryBound(to: Float16.self)[i])
                case .double: v = Float(a.dataPointer.assumingMemoryBound(to: Double.self)[i])
                default: v = a[i].floatValue
                }
                out[f * BasicPitch.pitches + k] = v
            }
        }
        return out
    }

    enum ModelError: LocalizedError {
        case missing, badOutput
        var errorDescription: String? {
            switch self {
            case .missing: "Basic Pitch model is not in the app bundle."
            case .badOutput: "Basic Pitch returned unexpected outputs."
            }
        }
    }
}
