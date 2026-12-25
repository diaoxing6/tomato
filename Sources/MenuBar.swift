import AppKit

extension TimerSnapshot {
    var displayTime: String {
        String(format: "%02d:%02d", remainingSec / 60, remainingSec % 60)
    }
    var phase: String {
        switch mode {
        case "short": return "短休息"
        case "long": return "长休息"
        default: return "深度专注"
        }
    }
    var paused: Bool { !isRunning && remainingSec < durationSec }
    var status: String { isRunning ? "进行中" : (paused ? "已暂停" : "待开始") }
    var buttonTitle: String {
        if isRunning { return "暂停计时" }
        let title = paused ? "继续" : "开始"
        return title + (mode == "focus" ? "专注" : "休息")
    }
}

@MainActor
private final class TimerHeader: NSView {
    private let phase = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let digits = NSTextField(labelWithString: "")
    private let summary = NSTextField(labelWithString: "")
    private var fraction: CGFloat = 1
    private var tint: NSColor = .systemBlue

    override var isFlipped: Bool { true }
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 250, height: 128))
        phase.font = .systemFont(ofSize: 13, weight: .semibold)
        status.font = .systemFont(ofSize: 12, weight: .medium)
        digits.font = .monospacedDigitSystemFont(ofSize: 36, weight: .medium)
        summary.font = .systemFont(ofSize: 12)
        summary.textColor = .secondaryLabelColor
        status.alignment = .right
        for label in [phase, status, digits, summary] {
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let span = bounds.width - 36
        phase.frame = NSRect(x: 16, y: 11, width: span * 0.6, height: 19)
        status.frame = NSRect(x: 16 + span * 0.6, y: 12, width: span * 0.4 + 4, height: 18)
        digits.frame = NSRect(x: 15, y: 31, width: span, height: 47)
        summary.frame = NSRect(x: 16, y: 98, width: span + 5, height: 20)
    }
    func update(_ s: TimerSnapshot) {
        phase.stringValue = s.phase
        status.stringValue = s.status
        tint = s.paused ? .systemOrange : (s.mode == "focus" ? .systemBlue : .systemGreen)
        status.textColor = tint
        digits.stringValue = s.displayTime
        summary.stringValue = "今天已专注  \(s.totalFocusMinutes) 分钟  ·  \(s.completedSessions) 个番茄"
        fraction = CGFloat(s.remainingSec) / CGFloat(max(1, s.durationSec))
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let track = NSRect(x: 18, y: 83, width: bounds.width - 36, height: 5)
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: track, xRadius: 2.5, yRadius: 2.5).fill()
        var fill = track
        fill.size.width = max(3, track.width * fraction)
        tint.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 2.5, yRadius: 2.5).fill()
    }
}

@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu(title: "专注拾光")
    let toggle = NSMenuItem()
    let orbItem = NSMenuItem()
    private let header = TimerHeader()
    private var last: TimerSnapshot?
    var onOpen: (() -> Void)?
    static func icon(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
    }

    init(target: AppDelegate) {
        super.init()
        let head = NSMenuItem()
        head.view = header
        menu.addItem(head)
        menu.addItem(.separator())
        toggle.target = target
        toggle.action = #selector(AppDelegate.toggleTimer)
        menu.addItem(toggle)
        func add(_ title: String, _ symbol: String, _ action: Selector, _ key: String = "") {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            entry.target = target
            entry.image = Self.icon(symbol)
        }
        add("下一阶段", "forward.end", #selector(AppDelegate.skipTimer))
        add("重置计时", "arrow.counterclockwise", #selector(AppDelegate.resetTimer))
        menu.addItem(.separator())
        add("打开主窗口", "macwindow", #selector(AppDelegate.showTimer))
        add("每日回顾", "chart.bar", #selector(AppDelegate.openReview), "2")
        orbItem.target = target
        orbItem.action = #selector(AppDelegate.toggleOrb)
        orbItem.image = Self.icon("circle.circle")
        menu.addItem(orbItem)
        add("设置…", "gearshape", #selector(AppDelegate.showPreferences), ",")
        menu.addItem(.separator())
        add("退出专注拾光", "power", #selector(AppDelegate.quitApp), "q")
        menu.delegate = self
        item.menu = menu
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    }
    func menuWillOpen(_ menu: NSMenu) {
        onOpen?()
        if let last { header.update(last) }
    }
    func update(_ s: TimerSnapshot) {
        guard s != last else { return }
        let button = item.button
        if s.mode != last?.mode || s.paused != last?.paused {
            let symbol = s.paused ? "pause.circle" : (s.mode == "focus" ? "timer" : "cup.and.saucer")
            button?.image = Self.icon(symbol)
        }
        if last?.buttonTitle != s.buttonTitle {
            toggle.title = s.buttonTitle
            toggle.image = Self.icon(s.isRunning ? "pause.fill" : "play.fill")
        }
        button?.title = " " + s.displayTime
        button?.toolTip = "专注拾光 · \(s.phase)\(s.status) · \(s.displayTime)"
        button?.setAccessibilityLabel("\(s.phase)\(s.status)，剩余 \(s.displayTime)")
        header.update(s)
        last = s
    }
}
