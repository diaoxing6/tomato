// Run from the source directory: swift Tools/MakeIcon.swift
// Pass a folder as the first argument to also keep the intermediate iconset there.
import AppKit
import Foundation

private let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
private func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    let channels = [hex >> 16, (hex >> 8) & 255, hex & 255].map { CGFloat($0) / 255 }
    return CGColor(colorSpace: rgb, components: channels + [alpha])!
}

private typealias Stops = [(CGFloat, CGColor)]
private func gradient(_ stops: Stops) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: stops.map { $0.1 } as CFArray, locations: stops.map { $0.0 })!
}

private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

private func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2*r, height: 2*r), transform: nil)
}

private extension CGMutablePath {
    func start(_ x: CGFloat, _ y: CGFloat) { move(to: point(x,y)) }
    func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addCurve(to: point(x,y), control1: point(a,b), control2: point(c,d))
    }
}

private extension CGContext {
    func inside(_ path: CGPath, _ draw: () -> Void) {
        saveGState()
        addPath(path)
        clip()
        draw()
        restoreGState()
    }
    func paint(_ path: CGPath, _ c: CGColor) {
        setFillColor(c)
        addPath(path)
        fillPath()
    }
    func line(_ path: CGPath, _ width: CGFloat, _ c: CGColor) {
        setStrokeColor(c)
        setLineWidth(width)
        addPath(path)
        strokePath()
    }
    func wash(_ path: CGPath, _ a: CGPoint, _ b: CGPoint, _ stops: Stops) {
        inside(path) {
            drawLinearGradient(gradient(stops), start: a, end: b,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }
    func light(_ path: CGPath, _ p: CGPoint, _ r: CGFloat, _ c: Int, _ opacity: CGFloat) {
        inside(path) {
            drawRadialGradient(gradient([(0, color(c,opacity)), (1, color(c,0))]),
                               startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [])
        }
    }
    func shadow(_ path: CGPath, _ dy: CGFloat, _ radius: CGFloat, _ c: CGColor) {
        saveGState()
        setShadow(offset: CGSize(width: 0, height: -dy), blur: radius, color: c)
        paint(path, c.copy(alpha: 1)!)
        restoreGState()
    }
}

private func tilePath() -> CGPath {
    let path = CGMutablePath()
    path.start(512,100)
    for i in 0..<4 {
        let rotation = CGAffineTransform(translationX: 512, y: 512)
            .rotated(by: CGFloat(i) * .pi/2).translatedBy(x: -512, y: -512)
        path.addLine(to: point(629,100), transform: rotation)
        path.addCurve(to: point(819,121), control1: point(730,100), control2: point(779,102), transform: rotation)
        path.addCurve(to: point(903,205), control1: point(855,138), control2: point(886,169), transform: rotation)
        path.addCurve(to: point(924,395), control1: point(922,245), control2: point(924,294), transform: rotation)
        path.addLine(to: point(924,512), transform: rotation)
    }
    path.closeSubpath()
    return path
}

private func drawIcon(_ g: CGContext, pixels: Int, target: Int) {
    g.scaleBy(x: CGFloat(pixels)/1024, y: -CGFloat(pixels)/1024)
    g.translateBy(x: 0, y: -1024)
    g.setLineCap(.round)
    let small = target <= 32
    let tile = tilePath()
    g.shadow(tile, 13, 23, color(0x001126, 0.36))
    g.wash(tile, point(420,100), point(616,900), [
        (0,color(0x213A5B)), (0.56,color(0x0D1D37)), (1,color(0x070F21))
    ])
    g.light(tile, point(100,140), 790, 0x428CA3, 0.52)
    g.light(tile, point(845,843), 455, 0x254CAC, 0.46)
    g.inside(tile) {
        g.line(tile, 8, color(0xC1F6FF,0.15))
        g.light(tile, point(502,597), 372, 0x0098FF, 0.28)
    }

    // The broad shoulders and the two soft bottom lobes form the tomato silhouette.
    let body = CGMutablePath()
    body.start(512,346)
    body.curve(450,346,435,318,358,335)
    body.curve(261,356,205,453,213,567)
    body.curve(223,725,336,832,466,810)
    body.curve(497,804,527,804,558,810)
    body.curve(688,832,801,725,811,567)
    body.curve(819,453,763,356,666,335)
    body.curve(589,318,574,346,512,346)
    body.closeSubpath()
    g.shadow(body, 25, 43, color(0x000512,0.65))
    g.wash(body, point(390,315), point(558,826), [
        (0,color(0x91F8FF)), (0.3,color(0x25CEFF)), (0.66,color(0x118EF9)), (1,color(0x2456DB))
    ])
    g.light(body, point(265,438), 225, 0xDDFFFF, 0.66)
    g.light(body, point(778,643), 211, 0x10DEFF, 0.69)
    g.light(body, point(467,804), 182, 0x0DDFFC, 0.45)
    g.inside(body) {
        g.line(body, 20, color(0x00569F,0.15))
        g.line(body, 7, color(0xB8FBFF,0.58))
    }

    let x: CGFloat = 512, y: CGFloat = 577
    let rim = disc(x,y,201)
    let face = disc(x,y,187)
    g.wash(rim, point(465,384),point(562,770),[
        (0,color(0x006BBD)), (0.53,color(0x49C7FF)), (1,color(0x97F5FF))
    ])
    g.wash(face, point(424,393),point(584,756),[
        (0,color(0x091934)), (0.62,color(0x103B66)), (1,color(0x0C5283))
    ])
    g.light(face, point(621,687), 213, 0x0078CC, 0.6)
    g.light(face, point(352,495), 169, 0x3372A8, 0.45)
    g.line(face, 5, color(0x033475,0.48))

    // Two tapered leaves and a curved stem.
    let leaves = CGMutablePath()
    leaves.start(493,276)
    leaves.curve(488,247,473,228,458,217)
    leaves.curve(443,206,453,183,473,185)
    leaves.curve(512,187,546,230,546,274)
    leaves.curve(580,245,630,239,687,264)
    leaves.curve(699,270,698,277,684,280)
    leaves.curve(637,290,621,339,553,335)
    leaves.curve(524,334,501,347,467,341)
    leaves.curve(406,331,395,282,345,263)
    leaves.curve(335,259,333,252,345,249)
    leaves.curve(415,228,463,245,493,276)
    leaves.closeSubpath()
    g.shadow(leaves, 13, 22, color(0x002339,0.45))
    g.wash(leaves, point(485,200),point(512,347),[
        (0,color(0xD1FFD2)), (0.38,color(0x60FFC2)), (1,color(0x02BFA2))
    ])
    g.light(leaves,point(356,242),140,0xD4FFD3,0.84)
    g.light(leaves,point(655,243),122,0xA1FFE1,0.85)
    g.inside(leaves) {
        g.line(leaves, 6, color(0xD1FFFF,0.39))
    }

    // A deliberately simple clock face at the small Dock and Finder sizes.
    if !small {
        for i in 0..<12 {
            let a = CGFloat(i) * .pi / 6
            let index = CGMutablePath()
            let major = i % 3 == 0
            if !major && target <= 64 { continue }
            let r: CGFloat = major ? 134 : 150
            index.start(x+sin(a)*r, y-cos(a)*r)
            index.addLine(to: point(x+sin(a)*158, y-cos(a)*158))
            g.line(index, major ? 15 : 10, color(0xADF6FF, major ? 0.95 : 0.54))
        }
    }

    let hands = CGMutablePath()
    hands.start(434,522)
    hands.addLine(to: point(x,y))
    hands.addLine(to: point(615,489))
    g.setLineJoin(.round)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -6), blur: 10, color: color(0x000419,0.47))
    g.line(hands, small ? 59 : 38, color(0xF8FFFF))
    g.restoreGState()
    if !small { g.paint(disc(x,y,25), color(0xF8FFFF)) }
}

private func render(_ size: Int, to url: URL) throws {
    let n = max(1024, size)
    let flags = CGImageAlphaInfo.premultipliedLast.rawValue
    func context(_ pixels: Int) -> CGContext {
        CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                  bytesPerRow: 0, space: rgb, bitmapInfo: flags)!
    }
    let source = context(n)
    drawIcon(source, pixels: n, target: size)
    let output = context(size)
    output.interpolationQuality = .high
    output.draw(source.makeImage()!, in: CGRect(x: 0,y: 0,width: size,height: size))
    let image = NSBitmapImageRep(cgImage: output.makeImage()!)
    try image.representation(using: .png, properties: [:])!.write(to: url,options: .atomic)
}

let files = FileManager.default
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let assets = root.appendingPathComponent("Assets")
let savePreviews = CommandLine.arguments.count > 1
let outputDir = savePreviews ? URL(fileURLWithPath: CommandLine.arguments[1]) : files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let iconset = outputDir.appendingPathComponent("AppIcon.iconset")
try files.createDirectory(at: iconset, withIntermediateDirectories: true)
try files.createDirectory(at: assets, withIntermediateDirectories: true)
defer { if !savePreviews { try? files.removeItem(at: outputDir) } }

for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(size)x\(size)\(suffix).png"
        try render(size * scale, to: iconset.appendingPathComponent(name))
    }
}

// A modern ICNS file stores PNG representations with big-endian record lengths.
func header(_ code: String, _ bytes: Int) -> Data {
    var length = UInt32(bytes + 8).bigEndian
    return Data(code.utf8) + withUnsafeBytes(of: &length) { Data($0) }
}

var contents = Data(), table = Data()
for (size, regular, retina) in [(16,"icp4","ic11"), (32,"icp5","ic12"),
                                (128,"ic07","ic13"), (256,"ic08","ic14"), (512,"ic09","ic10")] {
    for (suffix, code) in [("",regular), ("@2x",retina)] {
        let png = try Data(contentsOf: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
        let record = header(code,png.count)
        table += record
        contents += record + png
    }
}
let body = header("TOC ",table.count) + table + contents
let destination = assets.appendingPathComponent("AppIcon.icns")
try (header("icns",body.count) + body).write(to: destination,options: .atomic)
guard let decoded = NSImage(contentsOf: destination), !decoded.representations.isEmpty else {
    fatalError("Failed to decode \(destination.path)")
}
print("Built \(destination.path) with \(decoded.representations.count) representations")
