import Foundation

/// The JSON file is authoritative once saved. Reading never changes either data source.
final class TimerStore {
    private let file: URL
    private let defaults: UserDefaults

    init(directory: URL, defaults: UserDefaults) {
        file = directory.appendingPathComponent("FocusHistory.json", isDirectory: false)
        self.defaults = defaults
    }

    func load() throws -> TimerEngine {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // Version 1 may still be running. Leave its preference untouched, even after migration.
            guard let legacy = defaults.object(forKey: "timer-engine-v1") else { return TimerEngine() }
            guard let bytes = legacy as? Data else { throw CocoaError(.fileReadCorruptFile) }
            data = bytes
        }
        return try JSONDecoder().decode(TimerEngine.self, from: data)
    }

    func save(_ engine: TimerEngine) throws {
        let data = try JSONEncoder().encode(engine)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}
