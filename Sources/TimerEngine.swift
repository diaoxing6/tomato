import Foundation

/// Both the menu and the web view read this state. They never count down independently.
struct TimerSnapshot: Codable, Equatable {
    let mode: String
    let durationSec: Int
    let remainingSec: Int
    let isRunning: Bool
    let completedSessions: Int
    let totalFocusMinutes: Int
}

struct TimerEngine: Codable {
    private enum Mode: String, Codable {
        case focus, short, long

        var minutes: Int {
            switch self {
            case .focus: return 25
            case .short: return 5
            case .long: return 15
            }
        }

        var title: String {
            switch self {
            case .focus: return "深度专注"
            case .short: return "短休息"
            case .long: return "长休息"
            }
        }
    }

    private struct DailyTotals: Codable {
        var sessions = 0
        var minutes = 0
    }

    private var mode = Mode.focus
    private var durationSec = Mode.focus.minutes * 60
    private var pausedSeconds = TimeInterval(Mode.focus.minutes * 60)
    private var deadline: Date?
    private var history: [String: DailyTotals] = [:]
    private var cycleCount = 0

    init() {}

    private static func localDay(_ instant: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let parts = calendar.dateComponents([.year, .month, .day], from: instant)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    private func secondsLeft(at now: Date) -> TimeInterval {
        guard let deadline else { return pausedSeconds }
        return min(pausedSeconds, max(0, deadline.timeIntervalSince(now)))
    }

    func snapshot(now: Date) -> TimerSnapshot {
        let today = history[Self.localDay(now)] ?? DailyTotals()
        return TimerSnapshot(
            mode: mode.rawValue,
            durationSec: durationSec,
            remainingSec: Int(ceil(secondsLeft(at: now))),
            isRunning: deadline != nil,
            completedSessions: today.sessions,
            totalFocusMinutes: today.minutes
        )
    }

    /// Schedule the next displayed second from the real deadline, even after a late callback.
    func nextTickInterval(now: Date) -> TimeInterval? {
        guard deadline != nil else { return nil }
        let remaining = secondsLeft(at: now)
        return remaining > 0 ? remaining - ceil(remaining) + 1 : 0
    }

    private mutating func reset() {
        deadline = nil
        pausedSeconds = TimeInterval(durationSec)
    }

    private mutating func select(_ newMode: Mode) {
        mode = newMode
        durationSec = mode.minutes * 60
        reset()
    }

    /// Consume at most one elapsed stage. The next stage always awaits an explicit start.
    mutating func tick(now: Date) -> String? {
        guard let end = deadline, now >= end else { return nil }
        if mode == .focus {
            // A sleeping Mac may wake up on a later day than the session's actual end.
            let day = Self.localDay(end)
            history[day, default: DailyTotals()].sessions += 1
            history[day, default: DailyTotals()].minutes += durationSec / 60
            cycleCount = (cycleCount + 1) % 4
            select(cycleCount == 0 ? .long : .short)
            return "专注完成，休息 \(mode.minutes) 分钟吧"
        }
        select(.focus)
        return "休息结束，准备开始下一轮专注"
    }

    private mutating func pause(now: Date) {
        pausedSeconds = secondsLeft(at: now)
        deadline = nil
    }

    mutating func pauseForQuit(now: Date) {
        _ = tick(now: now)
        pause(now: now)
    }

    @discardableResult
    mutating func perform(_ action: String, value: Any?, now: Date) -> String? {
        if let completion = tick(now: now) { return completion }
        switch action {
        case "toggle":
            if deadline == nil {
                deadline = now.addingTimeInterval(pausedSeconds)
            } else {
                pause(now: now)
            }
        case "reset":
            reset()
            return "计时器已重置"
        case "skip":
            select(mode == .focus ? .short : .focus)
            return "已切换至「\(mode.title)」"
        case "select":
            guard let name = value as? String, let target = Mode(rawValue: name) else { return nil }
            select(target)
            return "已切换至「\(mode.title)」"
        case "adjust":
            guard deadline == nil else { return "请先暂停计时再调整时长" }
            guard let delta = (value as? NSNumber)?.doubleValue, delta == -5 || delta == 5 else { return nil }
            let minutes = durationSec / 60 + Int(delta)
            guard (5...90).contains(minutes) else { return "时长范围为 5 到 90 分钟" }
            durationSec = minutes * 60
            reset()
        default:
            break
        }
        return nil
    }
}
