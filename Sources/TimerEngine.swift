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

struct ReviewPayload: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let taskID: String
        let title: String
        let start: String
        let end: String
        let minutes: Int
    }

    struct Day: Codable, Equatable {
        var sessions = 0
        var minutes = 0
        var note = ""
        var entries: [Entry] = []

        init() {}

        // Version 1 stored just sessions and minutes. Preserve those totals separately
        // from the detailed entries that become available after upgrading.
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            sessions = try fields.decode(Int.self, forKey: .sessions)
            minutes = try fields.decode(Int.self, forKey: .minutes)
            note = try fields.decodeIfPresent(String.self, forKey: .note) ?? ""
            entries = try fields.decodeIfPresent([Entry].self, forKey: .entries) ?? []
            // Keep enough headroom to safely add future completions to persisted counts.
            let validCount = 0...Int(Int32.max)
            guard validCount.contains(sessions), validCount.contains(minutes),
                  entries.allSatisfy({ (5...90).contains($0.minutes) }) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                        debugDescription: "每日统计数值无效"))
            }
        }
    }

    let today: String
    let days: [String: Day]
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

    private struct ActiveFocus: Codable {
        let start: Date
        let taskID: String
        let title: String

        init(start: Date, taskID: String?, title: String?) {
            self.start = start
            if let id = taskID, !id.isEmpty, let title, !title.isEmpty {
                self.taskID = id
                self.title = title
            } else {
                self.taskID = ""
                self.title = "未指定任务"
            }
        }
    }

    private var mode = Mode.focus
    private var durationSec = Mode.focus.minutes * 60
    private var pausedSeconds = TimeInterval(Mode.focus.minutes * 60)
    private var deadline: Date?
    private var activeFocus: ActiveFocus?
    private var history: [String: ReviewPayload.Day] = [:]
    private var cycleCount = 0

    init() {}

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        mode = try fields.decode(Mode.self, forKey: .mode)
        durationSec = try fields.decode(Int.self, forKey: .durationSec)
        pausedSeconds = try fields.decode(TimeInterval.self, forKey: .pausedSeconds)
        deadline = try fields.decodeIfPresent(Date.self, forKey: .deadline)
        activeFocus = try fields.decodeIfPresent(ActiveFocus.self, forKey: .activeFocus)
        history = try fields.decode([String: ReviewPayload.Day].self, forKey: .history)
        cycleCount = try fields.decode(Int.self, forKey: .cycleCount)

        // Reject corrupted data before a snapshot converts the remaining seconds to Int.
        let validDates = Date.distantPast...Date.distantFuture
        guard (300...5400).contains(durationSec), durationSec.isMultiple(of: 300),
              (0...TimeInterval(durationSec)).contains(pausedSeconds),
              (0..<4).contains(cycleCount), activeFocus == nil || mode == .focus,
              [deadline, activeFocus?.start].compactMap({ $0 }).allSatisfy(validDates.contains) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "计时状态无效"))
        }
    }

    private static var localCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private static func localDay(_ instant: Date, calendar: Calendar = localCalendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: instant)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    private static func timestamp(_ instant: Date, calendar: Calendar) -> String {
        let time = calendar.dateComponents([.hour, .minute], from: instant)
        return localDay(instant, calendar: calendar) + String(format: " %02d:%02d", time.hour!, time.minute!)
    }

    func review(now: Date) -> ReviewPayload {
        ReviewPayload(today: Self.localDay(now), days: history)
    }

    func currentFocusTitle() -> String? { activeFocus?.title }

    @discardableResult
    mutating func setNote(day: String, text: String, now: Date) -> Bool {
        let calendar = Self.localCalendar
        guard day.utf8.count == 10, day <= Self.localDay(now, calendar: calendar),
              text.count <= 500 else { return false }
        let parts = day.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), year > 0,
              let month = Int(parts[1]), let number = Int(parts[2]),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: number)),
              Self.localDay(date, calendar: calendar) == day else { return false }
        if text.isEmpty && (history[day]?.sessions ?? 0) == 0 {
            history.removeValue(forKey: day)
        } else {
            history[day, default: .init()].note = text
        }
        return true
    }

    private func secondsLeft(at now: Date) -> TimeInterval {
        guard let deadline else { return pausedSeconds }
        return min(pausedSeconds, max(0, deadline.timeIntervalSince(now)))
    }

    func snapshot(now: Date) -> TimerSnapshot {
        let today = history[Self.localDay(now)] ?? ReviewPayload.Day()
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
        activeFocus = nil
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
            let calendar = Self.localCalendar
            let day = Self.localDay(end, calendar: calendar)
            history[day, default: .init()].sessions += 1
            history[day, default: .init()].minutes += durationSec / 60
            if let focus = activeFocus {
                let entry = ReviewPayload.Entry(
                    taskID: focus.taskID, title: focus.title,
                    start: Self.timestamp(focus.start, calendar: calendar),
                    end: Self.timestamp(end, calendar: calendar),
                    minutes: durationSec / 60
                )
                history[day, default: .init()].entries.append(entry)
            }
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
    mutating func perform(_ action: String, value: Any?, now: Date,
                          taskID: String? = nil, taskTitle: String? = nil) -> String? {
        if let completion = tick(now: now) { return completion }
        switch action {
        case "toggle":
            if deadline == nil {
                // Resumed 1.0 sessions have no reliable start time or task identity.
                if mode == .focus, activeFocus == nil, pausedSeconds == TimeInterval(durationSec) {
                    activeFocus = ActiveFocus(start: now, taskID: taskID, title: taskTitle)
                }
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
