import Foundation

@main
enum TimerEngineTests {
    static let noon = Calendar(identifier: .gregorian).date(
        from: DateComponents(year: 2026, month: 12, day: 10, hour: 12)
    )!

    static func main() throws {
        testDelayedTicksAndPausing()
        testAdjustmentAndReset()
        testModeSelectionAndSkipping()
        try testQuitAndRecovery()
        try testOvernightWake()
        try testCycle()
        print("TimerEngine: 6 test groups passed")
    }

    static func testDelayedTicksAndPausing() {
        var engine = TimerEngine()
        precondition(engine.snapshot(now: noon) == TimerSnapshot(
            mode: "focus", durationSec: 1500, remainingSec: 1500,
            isRunning: false, completedSessions: 0, totalFocusMinutes: 0
        ))
        precondition(engine.nextTickInterval(now: noon) == nil)
        engine.perform("toggle", value: nil, now: noon)
        precondition(engine.nextTickInterval(now: noon) == 1)
        let late = noon.addingTimeInterval(16.25)
        precondition(engine.tick(now: late) == nil)
        precondition(engine.snapshot(now: late).remainingSec == 1484)
        precondition(engine.nextTickInterval(now: late) == 0.75)
        engine.perform("toggle", value: nil, now: late)
        let resume = noon.addingTimeInterval(601)
        precondition(engine.nextTickInterval(now: resume) == nil)
        precondition(engine.snapshot(now: resume).remainingSec == 1484)
        engine.perform("toggle", value: nil, now: resume)
        precondition(engine.nextTickInterval(now: resume) == 0.75)
        let end = resume.addingTimeInterval(1483.75)
        precondition(engine.snapshot(now: end.addingTimeInterval(-0.125)).remainingSec == 1)
        precondition(engine.nextTickInterval(now: end) == 0)
        precondition(engine.tick(now: end) != nil)
        precondition(engine.nextTickInterval(now: end) == nil)
        precondition(engine.tick(now: end) == nil)
        precondition(engine.snapshot(now: end) == TimerSnapshot(
            mode: "short", durationSec: 300, remainingSec: 300,
            isRunning: false, completedSessions: 1, totalFocusMinutes: 25
        ))
    }

    static func testAdjustmentAndReset() {
        var engine = TimerEngine()
        for _ in 1...6 { engine.perform("adjust", value: NSNumber(value: -5), now: noon) }
        precondition(engine.snapshot(now: noon).durationSec == 300)
        engine.perform("toggle", value: nil, now: noon)
        let later = noon.addingTimeInterval(2.5)
        precondition(engine.perform("adjust", value: 5, now: later) != nil)
        precondition(engine.snapshot(now: later).remainingSec == 298)
        precondition(engine.snapshot(now: later).isRunning)
        engine.perform("reset", value: nil, now: later)
        precondition(!engine.snapshot(now: later).isRunning)
        precondition(engine.snapshot(now: later).remainingSec == 300)
        for _ in 1...18 { engine.perform("adjust", value: 5, now: later) }
        precondition(engine.snapshot(now: later).durationSec == 5400)
        engine.perform("adjust", value: -5.4, now: later)
        engine.perform("adjust", value: "-5", now: later)
        precondition(engine.snapshot(now: later).durationSec == 5400)
        engine.perform("toggle", value: nil, now: later)
        let finish = later.addingTimeInterval(5400)
        precondition(engine.tick(now: finish) != nil)
        precondition(engine.snapshot(now: finish).totalFocusMinutes == 90)
    }

    static func testModeSelectionAndSkipping() {
        var engine = TimerEngine()
        engine.perform("toggle", value: nil, now: noon)
        engine.perform("select", value: "invalid", now: noon)
        precondition(engine.snapshot(now: noon).isRunning)
        engine.perform("skip", value: nil, now: noon)
        precondition(engine.snapshot(now: noon).mode == "short")
        precondition(!engine.snapshot(now: noon).isRunning)
        engine.perform("select", value: "long", now: noon)
        precondition(engine.snapshot(now: noon).durationSec == 900)
        engine.perform("toggle", value: nil, now: noon)
        engine.perform("skip", value: nil, now: noon)
        precondition(engine.snapshot(now: noon).mode == "focus")
        precondition(engine.snapshot(now: noon).completedSessions == 0)
        precondition(engine.snapshot(now: noon).totalFocusMinutes == 0)
    }

    static func testQuitAndRecovery() throws {
        var engine = TimerEngine()
        engine.perform("toggle", value: nil, now: noon)
        let saved = try JSONEncoder().encode(engine)
        var recovered = try JSONDecoder().decode(TimerEngine.self, from: saved)
        let quit = noon.addingTimeInterval(60.375)
        precondition(recovered.snapshot(now: quit).remainingSec == 1440)
        recovered.pauseForQuit(now: quit)
        let paused = try PropertyListEncoder().encode(recovered)
        var reopened = try PropertyListDecoder().decode(TimerEngine.self, from: paused)
        let later = noon.addingTimeInterval(3600)
        precondition(!reopened.snapshot(now: later).isRunning)
        precondition(reopened.snapshot(now: later).remainingSec == 1440)
        reopened.perform("toggle", value: nil, now: later)
        precondition(reopened.nextTickInterval(now: later) == 0.625)
        precondition(reopened.tick(now: later.addingTimeInterval(1439.625)) != nil)
    }

    static func testOvernightWake() throws {
        let calendar = Calendar(identifier: .gregorian)
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: noon))!
        let wake = midnight.addingTimeInterval(3600)
        for offset in [-1.0, 0.0, 1.0] {
            var engine = TimerEngine()
            engine.perform("toggle", value: nil, now: midnight.addingTimeInterval(offset - 1500))
            let data = try JSONEncoder().encode(engine)
            var restored = try JSONDecoder().decode(TimerEngine.self, from: data)
            precondition(restored.tick(now: wake) != nil)
            precondition(restored.tick(now: wake.addingTimeInterval(3600)) == nil)
            precondition(restored.snapshot(now: wake).completedSessions == (offset < 0 ? 0 : 1))
            precondition(restored.snapshot(now: noon).totalFocusMinutes == (offset < 0 ? 25 : 0))
            precondition(restored.snapshot(now: wake).mode == "short")
            precondition(!restored.snapshot(now: wake).isRunning)
        }
    }

    static func testCycle() throws {
        var engine = TimerEngine()
        var now = noon
        for round in 1...5 {
            if round == 4 { now = now.addingTimeInterval(86400) }
            engine.perform("toggle", value: nil, now: now)
            now = now.addingTimeInterval(1500)
            precondition(engine.tick(now: now) != nil)
            let state = engine.snapshot(now: now)
            precondition(state.mode == (round == 4 ? "long" : "short"))
            precondition(state.completedSessions == (round <= 3 ? round : round - 3))
            precondition(!state.isRunning)
            engine.perform("toggle", value: nil, now: now)
            now = now.addingTimeInterval(round == 4 ? 900 : 300)
            precondition(engine.tick(now: now) != nil)
            precondition(engine.snapshot(now: now).mode == "focus")
            precondition(engine.snapshot(now: now).totalFocusMinutes == state.completedSessions * 25)
            let data = try JSONEncoder().encode(engine)
            engine = try JSONDecoder().decode(TimerEngine.self, from: data)
        }
    }
}
