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
        try testUpgrade()
        try testLockedTaskAndCrossDayPause()
        testReviewEntries()
        try testNotes()
        try testCorruptState()
        print("TimerEngine: 11 test groups passed")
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

    static func testUpgrade() throws {
        let oldPaused = """
        {"mode":"focus","durationSec":1500,"pausedSeconds":490.625,"cycleCount":3,
         "history":{"2026-12-09":{"minutes":25,"sessions":1},"2026-12-10":{"minutes":65,"sessions":3}}}
        """
        var engine = try JSONDecoder().decode(TimerEngine.self, from: Data(oldPaused.utf8))
        precondition(engine.snapshot(now: noon).remainingSec == 491)
        precondition(engine.review(now: noon).days["2026-12-09"]?.entries.isEmpty == true)
        engine.perform("toggle", value: nil, now: noon, taskID: "t1", taskTitle: "新任务")
        precondition(engine.nextTickInterval(now: noon) == 0.625)
        precondition(engine.currentFocusTitle() == nil)
        let end = noon.addingTimeInterval(490.625)
        precondition(engine.tick(now: end) != nil)
        precondition(engine.snapshot(now: end).mode == "long")
        let oldDay = engine.review(now: end).days["2026-12-10"]!
        precondition(oldDay.sessions == 4 && oldDay.minutes == 90 && oldDay.entries.isEmpty)

        let start = noon.addingTimeInterval(600)
        engine.perform("select", value: "focus", now: start)
        engine.perform("adjust", value: 5, now: start)
        engine.perform("toggle", value: nil, now: start, taskID: "t1", taskTitle: "新任务")
        precondition(engine.tick(now: start.addingTimeInterval(1800)) != nil)
        let restored = try JSONDecoder().decode(TimerEngine.self, from: JSONEncoder().encode(engine))
        let summary = restored.review(now: start)
        let day = summary.days["2026-12-10"]!
        precondition(day.sessions == 5 && day.minutes == 120 && day.note == "")
        precondition(day.entries == [.init(taskID: "t1", title: "新任务", start: "2026-12-10 12:10",
                                           end: "2026-12-10 12:40", minutes: 30)])
        precondition(summary.days["2026-12-09"]?.minutes == 25)

        let oldRunning = """
        {"mode":"focus","durationSec":1500,"pausedSeconds":1500,"cycleCount":0,
         "history":{},"deadline":\(end.timeIntervalSinceReferenceDate)}
        """
        var running = try JSONDecoder().decode(TimerEngine.self, from: Data(oldRunning.utf8))
        precondition(running.snapshot(now: noon).isRunning)
        precondition(running.snapshot(now: noon).remainingSec == 491)
        precondition(running.tick(now: end) != nil)
        let finished = running.review(now: end).days["2026-12-10"]!
        precondition(finished.entries.isEmpty && finished.minutes == 25 && finished.sessions == 1)
    }

    static func testLockedTaskAndCrossDayPause() throws {
        let start = noon.addingTimeInterval(11 * 3600 + 40 * 60)
        var engine = TimerEngine()
        engine.perform("toggle", value: nil, now: start, taskID: "alpha", taskTitle: "读书")
        precondition(engine.currentFocusTitle() == "读书")
        engine.perform("toggle", value: nil, now: start.addingTimeInterval(200.125))
        engine.perform("toggle", value: nil, now: start.addingTimeInterval(300.125),
                       taskID: "beta", taskTitle: "写作")
        engine.pauseForQuit(now: start.addingTimeInterval(700.25))
        let data = try JSONEncoder().encode(engine)
        var restored = try JSONDecoder().decode(TimerEngine.self, from: data)
        precondition(restored.currentFocusTitle() == "读书")
        let resume = start.addingTimeInterval(3000.25)
        restored.perform("toggle", value: nil, now: resume, taskID: "alpha", taskTitle: "已改名")
        precondition(restored.nextTickInterval(now: resume) == 0.75)
        precondition(restored.review(now: resume).days.isEmpty)
        let wake = start.addingTimeInterval(2 * 86400)
        precondition(restored.tick(now: wake) != nil)
        precondition(restored.currentFocusTitle() == nil)
        let payload = restored.review(now: wake)
        precondition(payload.today == "2026-12-12" && payload.days.count == 1)
        let day = payload.days["2026-12-11"]!
        precondition(day.minutes == 25 && day.sessions == 1)
        precondition(day.entries == [.init(taskID: "alpha", title: "读书", start: "2026-12-10 23:40",
                                           end: "2026-12-11 00:45", minutes: 25)])
        precondition(restored.tick(now: wake) == nil && restored.review(now: wake) == payload)
    }

    static func testReviewEntries() {
        var engine = TimerEngine()
        for action in ["reset", "skip", "select", "adjust"] {
            engine.perform("select", value: "focus", now: noon)
            engine.perform("toggle", value: nil, now: noon, taskID: "id", taskTitle: "临时任务")
            if action == "adjust" { engine.perform("toggle", value: nil, now: noon) }
            engine.perform(action, value: action == "select" ? "long" : 5, now: noon)
            precondition(engine.currentFocusTitle() == nil)
        }
        engine.perform("select", value: "short", now: noon)
        engine.perform("toggle", value: nil, now: noon, taskID: "id", taskTitle: "休息时选择的任务")
        precondition(engine.currentFocusTitle() == nil)
        let start = noon.addingTimeInterval(300)
        precondition(engine.tick(now: start) != nil && engine.review(now: start).days.isEmpty)
        engine.perform("toggle", value: nil, now: start)
        precondition(engine.currentFocusTitle() == "未指定任务")
        let next = start.addingTimeInterval(1500)
        precondition(engine.tick(now: next) != nil)
        engine.perform("skip", value: nil, now: next)
        engine.perform("toggle", value: nil, now: next, taskID: "t1", taskTitle: "阅读")
        let end = next.addingTimeInterval(1500)
        precondition(engine.tick(now: end) != nil)
        let day = engine.review(now: end).days["2026-12-10"]!
        precondition(day.sessions == 2 && day.minutes == 50)
        precondition(day.entries == [
            .init(taskID: "", title: "未指定任务", start: "2026-12-10 12:05", end: "2026-12-10 12:30", minutes: 25),
            .init(taskID: "t1", title: "阅读", start: "2026-12-10 12:30", end: "2026-12-10 12:55", minutes: 25)
        ])
    }

    static func testNotes() throws {
        var engine = TimerEngine()
        let today = "2026-12-10"
        for invalid in ["", "2026-12-11", "2025-02-29", "2026-00-01", "2026-9-1", "0000-01-01", "2026-09-31"] {
            precondition(!engine.setNote(day: invalid, text: "日期有误", now: noon))
        }
        precondition(engine.review(now: noon).days.isEmpty)
        let long = String(repeating: "🍅", count: 500)
        precondition(engine.setNote(day: "2024-02-29", text: long, now: noon))
        precondition(!engine.setNote(day: "2024-02-29", text: long + "1", now: noon))
        precondition(engine.review(now: noon).days["2024-02-29"]?.note == long)
        precondition(engine.setNote(day: "2024-02-29", text: "", now: noon))
        precondition(engine.review(now: noon).days.isEmpty)
        engine.perform("toggle", value: nil, now: noon)
        let text = "整理笔记。\n明天继续。"
        precondition(engine.setNote(day: today, text: text, now: noon))
        let end = noon.addingTimeInterval(1500)
        precondition(engine.tick(now: end) != nil)
        var restored = try JSONDecoder().decode(TimerEngine.self, from: JSONEncoder().encode(engine))
        let summary = restored.review(now: end)
        precondition(summary.days[today]?.note == text)
        let decoded = try JSONDecoder().decode(ReviewPayload.self, from: JSONEncoder().encode(summary))
        precondition(decoded == summary)
        precondition(restored.setNote(day: today, text: "", now: end))
        let cleared = restored.review(now: end).days[today]!
        precondition(cleared.note.isEmpty && cleared.entries.count == 1 && cleared.minutes == 25)
    }

    static func testCorruptState() throws {
        let original = try JSONSerialization.jsonObject(with: JSONEncoder().encode(TimerEngine())) as! [String: Any]
        let invalid: [(String, Any)] = [
            ("durationSec", -1), ("pausedSeconds", 1e40), ("pausedSeconds", -2),
            ("cycleCount", Int.max), ("deadline", -1e80),
            ("history", ["2026-12-10": ["sessions": Int.max, "minutes": 25]])
        ]
        for (key, value) in invalid {
            var state = original
            state[key] = value
            let data = try JSONSerialization.data(withJSONObject: state)
            precondition((try? JSONDecoder().decode(TimerEngine.self, from: data)) == nil)
        }
    }
}
