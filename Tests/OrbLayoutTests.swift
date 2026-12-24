import Foundation
import CoreGraphics

@main
enum OrbLayoutTests {
    // These rectangles represent visible frames, with gaps for the Dock and menu bar.
    static let mainDisplay = OrbLayout.Display(id: 1, bounds: CGRect(x: 64, y: 37, width: 1440, height: 900))
    static let left = OrbLayout.Display(id: 2, bounds: CGRect(x: -1600, y: -240, width: 1600, height: 900))
    static let below = OrbLayout.Display(id: 3, bounds: CGRect(x: 128, y: -1080, width: 1920, height: 1080))

    static func main() throws {
        testDisplaySelection()
        testDefaultsAndSizes()
        try testPersistenceAndScale()
        try testFallback()
        testEdges()
        testControlTargets()
        testClickTolerance()
        testDragAcrossDisplays()
        print("OrbLayout and OrbGesture: 8 test groups passed")
    }

    static func testDisplaySelection() {
        let screens = [mainDisplay, left, below]
        precondition(OrbLayout.nearest(.zero, in: []) == nil)
        for screen in screens {
            let center = CGPoint(x: screen.bounds.midX, y: screen.bounds.midY)
            precondition(OrbLayout.nearest(center, in: screens)?.id == screen.id)
        }
        // In a gap or off screen, use the distance to the nearest edge or corner.
        precondition(OrbLayout.nearest(CGPoint(x: 8, y: 100), in: screens)?.id == left.id)
        precondition(OrbLayout.nearest(CGPoint(x: 60, y: 100), in: screens)?.id == mainDisplay.id)
        precondition(OrbLayout.nearest(CGPoint(x: 109, y: 10), in: screens)?.id == below.id)
        precondition(OrbLayout.nearest(CGPoint(x: -3000, y: 950), in: screens)?.id == left.id)
    }

    static func testDefaultsAndSizes() {
        for value in [Int.min, 0, 100, 153, Int.max] {
            precondition(OrbLayout.diameter(value) == 120)
        }
        for value in [96, 120, 152] {
            let size = OrbLayout.diameter(value)
            precondition(size == CGFloat(value))
            for display in [mainDisplay, left, below] {
                let frame = OrbLayout.frame(saved: nil, display: display, size: size)
                precondition(frame.width == size && frame.height == size)
                precondition(frame.midY == display.bounds.midY)
                precondition(frame.maxX == display.bounds.maxX - 26)
            }
        }
    }

    static func testPersistenceAndScale() throws {
        let saved = OrbLayout(center: CGPoint(x: -1200, y: 435), display: left)
        precondition(saved.screen == left.id && saved.x == 0.25 && saved.y == 0.75)
        let data = try JSONEncoder().encode(saved)
        let restored = try JSONDecoder().decode(OrbLayout.self, from: data)
        precondition(restored == saved)
        for size: CGFloat in [96, 120, 152] {
            let frame = OrbLayout.frame(saved: restored, display: left, size: size)
            precondition(frame.midX == -1200 && frame.midY == 435)
        }
        let moved = OrbLayout.Display(id: left.id, bounds: CGRect(x: 1680, y: -800, width: 1280, height: 720))
        let scaled = OrbLayout.frame(saved: restored, display: moved, size: 152)
        precondition(scaled == CGRect(x: 1924, y: -336, width: 152, height: 152))
    }

    static func testFallback() throws {
        let saved = OrbLayout(center: CGPoint(x: -1300, y: 150), display: left)
        let fallback = OrbLayout.frame(saved: nil, display: mainDisplay, size: 120)
        // The saved screen disconnected. Never reinterpret its position on the remaining screen.
        precondition(OrbLayout.frame(saved: saved, display: mainDisplay, size: 120) == fallback)
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        for text in [#"{"screen":1,"x":"Infinity","y":0.7}"#, #"{"screen":1,"x":0.4,"y":"NaN"}"#] {
            let invalid = try decoder.decode(OrbLayout.self, from: Data(text.utf8))
            precondition(OrbLayout.frame(saved: invalid, display: mainDisplay, size: 120) == fallback)
        }
    }

    static func testEdges() {
        for screen in [mainDisplay, left, below] {
            let bounds = screen.bounds
            for x in [bounds.minX - 1000, bounds.maxX + 1000] {
                for y in [bounds.minY - 1000, bounds.maxY + 1000] {
                    let saved = OrbLayout(center: CGPoint(x: x, y: y), display: screen)
                    precondition(saved.x == (x < bounds.minX ? 0 : 1))
                    precondition(saved.y == (y < bounds.minY ? 0 : 1))
                    for size: CGFloat in [96, 120, 152] {
                        let frame = OrbLayout.frame(saved: saved, display: screen, size: size)
                        precondition(bounds.insetBy(dx: 5, dy: 5).contains(frame))
                        precondition(saved.x == 0 ? frame.minX == bounds.minX + 5 : frame.maxX == bounds.maxX - 5)
                        precondition(saved.y == 0 ? frame.minY == bounds.minY + 5 : frame.maxY == bounds.maxY - 5)
                    }
                }
            }
        }
        let small = OrbLayout.Display(id: 4, bounds: CGRect(x: -104, y: -100, width: 104, height: 100))
        let corner = OrbLayout(center: .zero, display: small)
        let padded = OrbLayout.frame(saved: corner, display: small, size: 96)
        precondition(padded == CGRect(x: -98, y: -98, width: 96, height: 96))
        let shrunk = OrbLayout.frame(saved: corner, display: small, size: 152)
        precondition(shrunk == CGRect(x: -100, y: -100, width: 100, height: 100))
    }

    static func testControlTargets() {
        precondition(OrbLayout.action(at: .zero, in: .zero) == nil)
        for size: CGFloat in [96, 120, 152] {
            let bounds = CGRect(x: -18, y: 12, width: size, height: size)
            let left = OrbLayout.hitRect(.toggle, in: bounds)
            let right = OrbLayout.hitRect(.skip, in: bounds)
            precondition(OrbLayout.hitRect(.open, in: bounds) == bounds)
            precondition(left.maxX == bounds.midX && right.minX == bounds.midX)
            precondition(left.size == right.size && left.minY == right.minY)
            precondition(left.width >= 28 && left.height >= 24)
            precondition(left.maxY < bounds.midY)

            // Check the painted icon centers independently of the padded hit rectangles.
            func action(_ x: CGFloat, _ y: CGFloat) -> OrbAction? {
                let point = CGPoint(x: bounds.midX + x * size / 120, y: bounds.midY + y * size / 120)
                return OrbLayout.action(at: point, in: bounds)
            }
            precondition(action(-16, -29) == .toggle && action(16, -29) == .skip)
            precondition(action(-0.5, -29) == .toggle && action(0, -29) == .skip)
            precondition(action(0, 0) == .open && action(0, 34) == .open)
            precondition(action(-41, -29) == .open && action(41, -29) == .open)
            precondition(action(-58, -29) == nil && action(58, -29) == nil)
            precondition(action(50, 50) == nil && action(0, -61) == nil)
        }
    }

    static func testClickTolerance() {
        let start = CGPoint(x: 200, y: 300)
        let origin = CGPoint(x: 150, y: 252)
        var hand = OrbGesture(start: start, origin: origin)
        for point in [start, CGPoint(x: 203.99, y: 300), CGPoint(x: 197, y: 298)] {
            precondition(hand.update(to: point) == nil && !hand.dragged)
        }
        precondition(hand.update(to: CGPoint(x: 200, y: 296)) == CGPoint(x: 150, y: 248))
        precondition(hand.dragged)
        precondition(hand.update(to: start) == origin && hand.dragged)
        var diagonal = OrbGesture(start: start, origin: origin)
        precondition(diagonal.update(to: CGPoint(x: 203, y: 303)) == CGPoint(x: 153, y: 255))
        precondition(diagonal.update(to: CGPoint(x: 201.6, y: 300.4)) == CGPoint(x: 152, y: 252))
    }

    static func testDragAcrossDisplays() {
        let origin = CGPoint(x: 920, y: 350)
        var gesture = OrbGesture(start: CGPoint(x: 973, y: 400), origin: origin)
        let finish = CGPoint(x: -1211, y: 550)
        let moved = gesture.update(to: finish)!
        precondition(moved == CGPoint(x: -1264, y: 500))
        let center = CGPoint(x: moved.x + 60, y: moved.y + 60)
        let display = OrbLayout.nearest(center, in: [mainDisplay, left, below])!
        precondition(display.id == left.id)
        let saved = OrbLayout(center: center, display: display)
        precondition(OrbLayout.frame(saved: saved, display: display, size: 120).origin == moved)
    }
}
