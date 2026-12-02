import Foundation
import PianoCore

/// Built-in songs: every JSON file in the app bundle that decodes as a valid `Song`.
enum SongLibrary {
    static func builtIn(bundle: Bundle = .main) -> [Song] {
        (bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            .compactMap { try? Song.load(from: Data(contentsOf: $0)) }
            .filter { $0.validationErrors().isEmpty }
            .sorted { ($0.level, $0.lengthInBeats, $0.title) < ($1.level, $1.lengthInBeats, $1.title) }
    }
}
