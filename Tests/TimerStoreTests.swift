import Foundation

@main
enum TimerStoreTests {
    private static let now = Calendar(identifier: .gregorian).date(
        from: DateComponents(year: 2026, month: 12, day: 10, hour: 12)
    )!
    private static let key = "timer-engine-v1"

    static func main() throws {
        let files = FileManager.default
        let suite = "TimerStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let root = files.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? files.removeItem(at: root)
        }
        let directory = root.appendingPathComponent("History", isDirectory: true)
        let file = directory.appendingPathComponent("FocusHistory.json")
        let store = TimerStore(directory: directory, defaults: defaults)

        // Fresh installs start empty. A read must not even create the directory.
        let fresh = try store.load()
        precondition(fresh.snapshot(now: now) == TimerEngine().snapshot(now: now))
        precondition(!files.fileExists(atPath: root.path))
        precondition(defaults.object(forKey: key) == nil)

        // Invalid preferences must not be mistaken for a first launch.
        defaults.set("unexpected type", forKey: key)
        expectFailure { _ = try store.load() }
        precondition(defaults.string(forKey: key) == "unexpected type")
        defaults.set(Data("{}".utf8), forKey: key)
        expectFailure { _ = try store.load() }
        precondition(defaults.data(forKey: key) == Data("{}".utf8))
        precondition(!files.fileExists(atPath: root.path))

        // This is the original 1.0 shape, with totals but no notes or task entries.
        let legacy = Data("""
            {"mode":"focus","durationSec":1500,"pausedSeconds":900.25,"cycleCount":2,
             "history":{"2026-12-10":{"sessions":2,"minutes":50}}}
            """.utf8)
        defaults.set(legacy, forKey: key)
        var migrated = try store.load()
        precondition(migrated.snapshot(now: now) == TimerSnapshot(
            mode: "focus", durationSec: 1500, remainingSec: 901, isRunning: false,
            completedSessions: 2, totalFocusMinutes: 50
        ))
        precondition(!files.fileExists(atPath: root.path))
        precondition(defaults.data(forKey: key) == legacy)

        // Only an explicit save migrates to the new file. New notes and entries survive a restart.
        try store.save(migrated)
        precondition(files.fileExists(atPath: file.path))
        migrated.perform("reset", value: nil, now: now)
        migrated.perform("toggle", value: nil, now: now, taskID: "t1", taskTitle: "阅读")
        let end = now.addingTimeInterval(1500)
        precondition(migrated.tick(now: end) != nil)
        precondition(migrated.setNote(day: "2026-12-10", text: "读完第一章", now: end))
        try store.save(migrated)
        precondition(defaults.data(forKey: key) == legacy)
        let reopened = try TimerStore(directory: directory, defaults: defaults).load()
        precondition(reopened.review(now: end) == migrated.review(now: end))
        precondition(reopened.snapshot(now: end) == migrated.snapshot(now: end))
        precondition(reopened.snapshot(now: end).completedSessions == 3)

        // No fallback to older valid totals if the current file is damaged or inaccessible.
        for bad in [Data(), Data("{".utf8), Data("{}".utf8)] {
            try bad.write(to: file)
            expectFailure { _ = try store.load() }
            let after = try Data(contentsOf: file)
            precondition(after == bad)
        }
        try files.removeItem(at: file)
        try files.createDirectory(at: file, withIntermediateDirectories: false)
        expectFailure { _ = try store.load() }
        expectFailure { try store.save(migrated) }
        precondition(defaults.data(forKey: key) == legacy)
        print("TimerStore: fresh install, migration, restart and recovery checks passed")
    }

    private static func expectFailure(_ operation: () throws -> Void) {
        do { try operation() } catch { return }
        preconditionFailure("Expected a storage error")
    }
}
