import AppKit

/// Never steals keyboard focus or brings the rest of the app forward while dragging.
@MainActor
private final class OrbPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class OrbView: NSView {
    private var trackingArea: NSTrackingArea?
    private var hot = false { didSet { if hot != oldValue { needsDisplay = true } } }
    private var gesture: OrbGesture?
    var isDragging: Bool { gesture?.dragged == true }
    var onDrop: (() -> Void)?
    var onOpen: (() -> Void)?
    private(set) var snapshot: TimerSnapshot?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("单击打开番茄钟，拖动调整位置")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onOpen?(); return true }

    func displayState(_ s: TimerSnapshot) {
        guard s != snapshot else { return }
        snapshot = s
        setAccessibilityLabel("\(s.phase)，\(s.status)，剩余 \(s.displayTime)")
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        if let snapshot { OrbFace.draw(in: bounds, state: snapshot, hovered: hot) }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }
    override func mouseEntered(with event: NSEvent) { hot = true }
    override func mouseExited(with event: NSEvent) { hot = false }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }
    override func mouseDown(with event: NSEvent) {
        guard let window, NSBezierPath(ovalIn: bounds).contains(convert(event.locationInWindow, from: nil)) else { return }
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

    func begin(at point: NSPoint) {
        guard let window else { return }
        gesture = OrbGesture(start: point, origin: window.frame.origin)
    }
    func move(to point: NSPoint) {
        guard let origin = gesture?.update(to: point) else { return }
        window?.setFrameOrigin(origin)
    }
    func end(at point: NSPoint) {
        guard gesture != nil else { return }
        move(to: point)
        let didMove = isDragging
        gesture = nil
        if didMove { onDrop?() } else { onOpen?() }
    }
    func cancelGesture() {
        gesture = nil
        hot = false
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
