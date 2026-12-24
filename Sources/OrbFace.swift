import AppKit
import CoreText

/// A 120-point dial in a non-flipped view. Positive y points towards twelve o'clock.
@MainActor
enum OrbFace {
    private static func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }

    private static func gradient(_ colors: [CGColor]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                   colors: colors as CFArray, locations: nil)!
    }

    static func draw(in bounds: NSRect, state: TimerSnapshot, hovered: Bool,
                     highlighted: OrbAction? = nil, pressed: OrbAction? = nil) {
        guard let g = NSGraphicsContext.current?.cgContext, !bounds.isEmpty else { return }
        g.saveGState()
        defer { g.restoreGState() }
        let scale = min(bounds.width, bounds.height) / 120
        g.translateBy(x: bounds.midX, y: bounds.midY)
        g.scaleBy(x: scale, y: scale)
        g.setLineCap(.round)
        g.setLineJoin(.round)

        let focus = state.mode == "focus"
        let paused = !state.isRunning && state.remainingSec < state.durationSec
        let fraction = min(1, max(0, CGFloat(state.remainingSec) / CGFloat(max(state.durationSec, 1))))
        drawSurface(g, focus: focus, hovered: hovered && pressed != .open)
        drawRing(g, fraction: fraction, focus: focus, hovered: hovered && pressed != .open)
        g.saveGState()
        g.translateBy(x: 0, y: 8)
        g.scaleBy(x: 0.86, y: 0.86)
        drawPhase(g, focus: focus)
        g.restoreGState()

        let time = String(format: "%02d:%02d", state.remainingSec / 60, state.remainingSec % 60)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 30, weight: .semibold)
        let digits = NSAttributedString(string: time, attributes: [.font: font, .foregroundColor: NSColor.white])
        let line = CTLineCreateWithAttributedString(digits)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        g.textMatrix = .identity
        g.textPosition = CGPoint(x: -width / 2, y: -font.capHeight / 2)
        CTLineDraw(line, g)

        drawControls(g, focus: focus, running: state.isRunning, paused: paused,
                     highlighted: highlighted, pressed: pressed)
    }

    private static func drawControls(_ g: CGContext, focus: Bool, running: Bool, paused: Bool,
                                     highlighted: OrbAction?, pressed: OrbAction?) {
        let rect = OrbLayout.controls
        let radius = rect.height / 2
        let capsule = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let (left, right) = rect.divided(atDistance: rect.width / 2, from: .minXEdge)
        g.saveGState()
        defer { g.restoreGState() }
        g.addPath(capsule)
        g.clip()
        let tint = paused ? 0xFFCB7A : (focus ? 0x61CEFF : 0x62EFBD)
        g.setFillColor(color(tint))
        g.fill(left)
        g.setFillColor(color(0xD5F6FF, 0.17))
        g.fill(right)
        if let action = pressed ?? highlighted, action != .open {
            g.setFillColor(pressed != nil ? color(0x00142B, 0.26) : color(0xFFFFFF, 0.22))
            g.fill(action == .toggle ? left : right)
        }
        g.addPath(capsule)
        g.setStrokeColor(color(0xEDFCFF, 0.23))
        g.setLineWidth(1.4)
        g.strokePath()

        for (action, half) in [(OrbAction.toggle, left), (OrbAction.skip, right)] {
            g.saveGState()
            // The rounded ends shift each half's optical centre slightly inwards.
            let skip = action == .skip
            g.translateBy(x: half.midX + (skip ? -1 : 1), y: half.midY)
            if pressed == action { g.scaleBy(x: 0.87, y: 0.87) }
            let ink = color(skip ? 0xF3FCFF : 0x09243B)
            g.setFillColor(ink)
            g.setStrokeColor(ink)
            if running && !skip {
                g.setLineWidth(3.6)
                for x in [-3.4, 3.4] {
                    g.move(to: CGPoint(x: x, y: -4.4))
                    g.addLine(to: CGPoint(x: x, y: 4.4))
                }
                g.strokePath()
            } else {
                // A rounded triangle, followed by a separate end bar for the skip action.
                let back: CGFloat = skip ? -5.5 : -3.8
                g.setLineWidth(2)
                g.move(to: CGPoint(x: back, y: -5.1))
                g.addLine(to: CGPoint(x: skip ? 1.8 : 5, y: 0))
                g.addLine(to: CGPoint(x: back, y: 5.1))
                g.closePath()
                g.drawPath(using: .fillStroke)
                if skip {
                    g.setLineWidth(2.6)
                    g.move(to: CGPoint(x: 5.3, y: -4.8))
                    g.addLine(to: CGPoint(x: 5.3, y: 4.8))
                    g.strokePath()
                }
            }
            g.restoreGState()
        }
    }

    private static func drawSurface(_ g: CGContext, focus: Bool, hovered: Bool) {
        let sphere = CGRect(x: -60, y: -60, width: 120, height: 120)
        g.addEllipse(in: sphere)
        g.clip()
        let light = CGPoint(x: -25, y: 46)
        let colors = focus ? [0x254F77, 0x102741, 0x08152D] : [0x195D5F, 0x103636, 0x062223]
        g.drawRadialGradient(gradient(colors.map { color($0) }), startCenter: light, startRadius: 0,
                             endCenter: light, endRadius: 108, options: [.drawsAfterEndLocation])
        let glow = focus ? 0x2499FE : 0x0FD7AB
        let reflection = CGPoint(x: 14, y: -72)
        g.drawRadialGradient(gradient([color(glow, 0.38), color(glow, 0)]),
                             startCenter: reflection, startRadius: 0, endCenter: reflection,
                             endRadius: 56, options: [])
        if hovered {
            g.setFillColor(color(0xD5FFFF, 0.075))
            g.fill(sphere)
        }
        g.setStrokeColor(color(0xD5FFFF, hovered ? 0.54 : 0.23))
        g.setLineWidth(1.6)
        g.strokeEllipse(in: sphere)
    }

    private static func drawRing(_ g: CGContext, fraction: CGFloat, focus: Bool, hovered: Bool) {
        let r: CGFloat = 54
        let thickness: CGFloat = hovered ? 3.8 : 3.2
        let track = CGRect(x: -r, y: -r, width: 2*r, height: 2*r)
        g.setLineWidth(thickness)
        g.setStrokeColor(color(0xC5F1FF, 0.14))
        g.strokeEllipse(in: track)
        guard fraction > 0 else { return }

        let ring = CGMutablePath()
        if fraction == 1 {
            ring.addEllipse(in: track)
        } else {
            ring.addArc(center: .zero, radius: r, startAngle: .pi/2,
                        endAngle: .pi/2 - 2 * .pi * fraction, clockwise: true)
        }
        let accent = focus ? 0x31BDFF : 0x3DEFB1
        g.saveGState()
        g.setShadow(offset: .zero, blur: (hovered ? 7 : 5) * g.ctm.a, color: color(accent, 0.85))
        g.setStrokeColor(color(accent))
        g.addPath(ring)
        g.strokePath()
        g.restoreGState()

        g.saveGState()
        g.addPath(ring)
        g.replacePathWithStrokedPath()
        g.clip()
        let shades = focus ? [0x99F2FF, accent, 0x388DFF] : [0xB8FFDB, accent, 0x10BAB8]
        g.drawLinearGradient(gradient(shades.map { color($0) }), start: CGPoint(x: -17, y: 52),
                             end: CGPoint(x: 17, y: -52), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        g.restoreGState()
    }

    private static func drawPhase(_ g: CGContext, focus: Bool) {
        let tint = color(focus ? 0x93DEFF : 0x92FBD4)
        g.setFillColor(tint)
        g.setStrokeColor(tint)
        g.setLineWidth(2.2)
        if focus {
            // Briefcase with a raised handle and clasp.
            g.addPath(CGPath(roundedRect: CGRect(x: -4.5, y: 27, width: 9, height: 7),
                             cornerWidth: 2.4, cornerHeight: 2.4, transform: nil))
            g.strokePath()
            g.addPath(CGPath(roundedRect: CGRect(x: -12, y: 13, width: 24, height: 18),
                             cornerWidth: 3.2, cornerHeight: 3.2, transform: nil))
            g.fillPath()
            g.setStrokeColor(color(0x143453))
            g.setLineWidth(1.8)
            g.move(to: CGPoint(x: -11.5, y: 24))
            g.addQuadCurve(to: CGPoint(x: 11.5, y: 24), control: CGPoint(x: 0, y: 20))
            g.strokePath()
            g.fill(CGRect(x: -1.6, y: 20, width: 3.2, height: 4))
        } else {
            // Coffee cup, saucer and two wisps of steam.
            g.strokeEllipse(in: CGRect(x: 5, y: 19, width: 7, height: 7))
            g.move(to: CGPoint(x: -11, y: 27))
            g.addLine(to: CGPoint(x: 8, y: 27))
            g.addLine(to: CGPoint(x: 8, y: 24))
            g.addQuadCurve(to: CGPoint(x: 0, y: 15), control: CGPoint(x: 8, y: 15))
            g.addLine(to: CGPoint(x: -3, y: 15))
            g.addQuadCurve(to: CGPoint(x: -11, y: 24), control: CGPoint(x: -11, y: 15))
            g.fillPath()
            g.move(to: CGPoint(x: -11, y: 12.5))
            g.addLine(to: CGPoint(x: 9, y: 12.5))
            for x in [-5.0, 1.5] {
                g.move(to: CGPoint(x: x, y: 30.5))
                g.addCurve(to: CGPoint(x: x, y: 36), control1: CGPoint(x: x + 2, y: 33),
                           control2: CGPoint(x: x - 2, y: 33.5))
            }
            g.strokePath()
        }
    }
}
