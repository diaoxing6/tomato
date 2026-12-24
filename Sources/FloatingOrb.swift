import AppKit

/// Never steals keyboard focus or brings the rest of the app forward while dragging.
@MainActor
private final class OrbPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// OrbFace paints both halves together. Keep native buttons for accessibility and
/// tooltips, but share the dial's drag threshold instead of NSButton's tracking loop.
@MainActor
private final class OrbButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {}
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { superview?.mouseDown(with: event) }
    override func mouseDragged(with event: NSEvent) { superview?.mouseDragged(with: event) }
    override func mouseUp(with event: NSEvent) { superview?.mouseUp(with: event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

@MainActor
final class OrbView: NSView {
    private var trackingArea: NSTrackingArea?
    private let toggle = OrbButton(frame: .zero)
    private let skip = OrbButton(frame: .zero)
    private var highlighted: OrbAction? { didSet { if highlighted != oldValue { needsDisplay = true } } }
    private var downAction: OrbAction? { didSet { if downAction != oldValue { needsDisplay = true } } }
    private var gesture: OrbGesture?
    var isDragging: Bool { gesture?.dragged == true }
    var onDrop: (() -> Void)?
    var onOpen: (() -> Void)?
    var onToggle: (() -> Void)?
    var onSkip: (() -> Void)?
    private(set) var snapshot: TimerSnapshot?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityHelp("点时间打开番茄钟，拖动调整位置")
        for button in [toggle, skip] {
            button.title = ""
            button.isBordered = false
            button.target = self
            button.action = #selector(press(_:))
            addSubview(button)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onOpen?(); return true }

    override func layout() {
        super.layout()
        toggle.frame = OrbLayout.hitRect(.toggle, in: bounds)
        skip.frame = OrbLayout.hitRect(.skip, in: bounds)
    }
    @objc private func press(_ button: OrbButton) {
        if button === toggle { onToggle?() }
        if button === skip { onSkip?() }
    }
    func displayState(_ s: TimerSnapshot) {
        guard s != snapshot else { return }
        // A stage can finish while the mouse is held. Never act on the new stage.
        if s.mode != snapshot?.mode || s.isRunning != snapshot?.isRunning || s.durationSec != snapshot?.durationSec {
            if downAction != .open { downAction = nil }
        }
        if s.buttonTitle != snapshot?.buttonTitle {
            toggle.toolTip = s.buttonTitle
            toggle.setAccessibilityLabel(s.buttonTitle)
        }
        if s.mode != snapshot?.mode {
            let title = s.mode == "focus" ? "下一阶段 · 跳过专注，进入短休息（不计入统计）" : "下一阶段 · 结束休息，进入专注"
            skip.toolTip = title
            skip.setAccessibilityLabel(title)
        }
        snapshot = s
        setAccessibilityLabel("\(s.phase)，\(s.status)，剩余 \(s.displayTime)")
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        if let snapshot {
            OrbFace.draw(in: bounds, state: snapshot, hovered: highlighted != nil,
                         highlighted: highlighted, pressed: downAction == highlighted ? downAction : nil)
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        highlighted = OrbLayout.action(at: convert(event.locationInWindow, from: nil), in: bounds)
    }
    override func mouseExited(with event: NSEvent) { highlighted = nil }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        begin(at: window.convertPoint(toScreen: event.locationInWindow))
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        move(to: window.convertPoint(toScreen: event.locationInWindow))
    }
    override func mouseUp(with event: NSEvent) {
        guard let window else { return }
        end(at: window.convertPoint(toScreen: event.locationInWindow))
    }

    private func action(at point: NSPoint) -> OrbAction? {
        guard let window else { return nil }
        return OrbLayout.action(at: convert(window.convertPoint(fromScreen: point), from: nil), in: bounds)
    }
    func begin(at point: NSPoint) {
        guard let window, let action = action(at: point) else { return }
        highlighted = action
        downAction = action
        gesture = OrbGesture(start: point, origin: window.frame.origin)
    }
    func move(to point: NSPoint) {
        if let origin = gesture?.update(to: point) {
            downAction = nil
            window?.setFrameOrigin(origin)
        }
        highlighted = action(at: point)
    }
    func end(at point: NSPoint) {
        guard gesture != nil else { return }
        move(to: point)
        let didMove = isDragging
        let click = downAction
        gesture = nil
        downAction = nil
        if didMove { onDrop?(); return }
        guard let click, click == highlighted else { return }
        switch click {
        case .open: onOpen?()
        case .toggle: press(toggle)
        case .skip: press(skip)
        }
    }
    func cancelGesture() {
        gesture = nil
        downAction = nil
        highlighted = nil
    }
}

@MainActor
final class FloatingOrb {
    private let defaults: UserDefaults
    private let positionKey = "orbPosition-v1"
    private let panel: OrbPanel
    let face: OrbView
    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }
    private var preferredScreen: UInt32?

    init(defaults: UserDefaults = .standard, open: @escaping () -> Void) {
        self.defaults = defaults
        let side = OrbLayout.diameter(defaults.integer(forKey: "orbSize"))
        let bounds = NSRect(x: 0, y: 0, width: side, height: side)
        panel = OrbPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        face = OrbView(frame: bounds)
        panel.title = "专注拾光 · 悬浮球"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.isExcludedFromWindowsMenu = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.acceptsMouseMovedEvents = true
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .ignoresCycle]
        panel.contentView = face
        face.onOpen = open
        face.onDrop = { [weak self] in self?.didDrop() }
    }

    private func displayID(_ screen: NSScreen?) -> UInt32? {
        (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    private var screens: [OrbLayout.Display] {
        NSScreen.screens.compactMap { screen in
            guard let id = displayID(screen) else { return nil }
            return .init(id: id, bounds: screen.visibleFrame)
        }
    }
    private func didDrop() {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        guard let display = OrbLayout.nearest(center, in: screens) else { return }
        let choice = OrbLayout(center: center, display: display)
        if let data = try? JSONEncoder().encode(choice) {
            defaults.set(data, forKey: positionKey)
        }
        reposition()
    }
    func reposition(reset: Bool = false) {
        if reset { defaults.removeObject(forKey: positionKey) }
        guard !face.isDragging else { return }
        let saved = defaults.data(forKey: positionKey).flatMap { try? JSONDecoder().decode(OrbLayout.self, from: $0) }
        let displays = screens
        guard let display = displays.first(where: { $0.id == saved?.screen })
                ?? displays.first(where: { $0.id == preferredScreen }) ?? displays.first else { return }
        let target = OrbLayout.frame(saved: saved, display: display,
                                     size: OrbLayout.diameter(defaults.integer(forKey: "orbSize")))
        panel.setFrame(target, display: true)
        panel.invalidateShadow()
    }
    func show(_ snapshot: TimerSnapshot, on screen: NSScreen?) {
        face.displayState(snapshot)
        guard !panel.isVisible else { return }
        if let id = displayID(screen) { preferredScreen = id }
        reposition()
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }
    func dismiss() {
        guard panel.isVisible else { return }
        face.cancelGesture()
        panel.orderOut(nil)
    }
}
