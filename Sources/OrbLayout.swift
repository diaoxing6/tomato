import Foundation
import CoreGraphics

enum OrbAction: Equatable {
    case open, toggle, skip
}

/// Position relative to the *usable* screen, so a change in display scale, menu bar
/// or Dock configuration never puts the timer out of reach.
struct OrbLayout: Codable, Equatable {
    /// Non-flipped, in the same 120-point coordinate space as OrbFace.
    static let controls = CGRect(x: -32, y: -41, width: 64, height: 24)
    static func hitRect(_ action: OrbAction, in bounds: CGRect) -> CGRect {
        if action == .open { return bounds }
        let scale = min(bounds.width, bounds.height) / 120
        let width = max(28, controls.width / 2 * scale + 2)
        let height = max(24, controls.height * scale + 4)
        return CGRect(x: action == .toggle ? bounds.midX - width : bounds.midX,
                      y: bounds.midY + controls.midY * scale - height / 2,
                      width: width, height: height)
    }
    static func action(at point: CGPoint, in bounds: CGRect) -> OrbAction? {
        let radius = min(bounds.width, bounds.height) / 2
        let dx = point.x - bounds.midX, dy = point.y - bounds.midY
        guard radius > 0, dx * dx + dy * dy <= radius * radius else { return nil }
        if hitRect(.toggle, in: bounds).contains(point) { return .toggle }
        if hitRect(.skip, in: bounds).contains(point) { return .skip }
        return .open
    }
    let screen: UInt32
    let x: CGFloat
    let y: CGFloat

    struct Display {
        let id: UInt32
        let bounds: CGRect
    }

    static func nearest(_ point: CGPoint, in screens: [Display]) -> Display? {
        func distance(_ screen: Display) -> CGFloat {
            let rect = screen.bounds
            let dx = max(0, rect.minX - point.x, point.x - rect.maxX)
            let dy = max(0, rect.minY - point.y, point.y - rect.maxY)
            return dx * dx + dy * dy
        }
        return screens.min { distance($0) < distance($1) }
    }

    static func diameter(_ preference: Int) -> CGFloat {
        [96, 120, 152].contains(preference) ? CGFloat(preference) : 120
    }

    init(center: CGPoint, display: Display) {
        screen = display.id
        x = min(1, max(0, (center.x - display.bounds.minX) / max(1, display.bounds.width)))
        y = min(1, max(0, (center.y - display.bounds.minY) / max(1, display.bounds.height)))
    }

    static func frame(saved: OrbLayout?, display: Display, size: CGFloat) -> CGRect {
        let area = display.bounds
        let side = min(size, area.width, area.height)
        let pad = max(0, min(5, (area.width - side) / 2, (area.height - side) / 2))
        let cx: CGFloat
        let cy: CGFloat
        if let saved, saved.screen == display.id, saved.x.isFinite, saved.y.isFinite {
            cx = area.minX + area.width * saved.x
            cy = area.minY + area.height * saved.y
        } else {
            cx = area.maxX - side / 2 - 26
            cy = area.midY
        }
        let x = min(max((cx - side / 2).rounded(), area.minX + pad), area.maxX - pad - side)
        let y = min(max((cy - side / 2).rounded(), area.minY + pad), area.maxY - pad - side)
        return CGRect(x: x, y: y, width: side, height: side)
    }
}

/// Once the click tolerance is crossed it stays a drag, even if the pointer returns
/// to its starting point. All coordinates are in global screen points.
struct OrbGesture {
    let start: CGPoint
    let original: CGPoint
    private(set) var dragged = false

    init(start: CGPoint, origin: CGPoint) {
        self.start = start
        self.original = origin
    }
    mutating func update(to point: CGPoint) -> CGPoint? {
        let dx = point.x - start.x, dy = point.y - start.y
        guard dragged || dx * dx + dy * dy >= 16 else { return nil }
        dragged = true
        return CGPoint(x: (original.x + dx).rounded(), y: (original.y + dy).rounded())
    }
}
