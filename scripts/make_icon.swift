import AppKit

// Renders the 1024px app icon: a glass pie wheel with one lit slice, on a deep blue tile.
let px = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func withShadow(_ color: NSColor, blur: CGFloat, offset: NSSize = .zero, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = offset
    shadow.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

// Tile
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tileShape = NSBezierPath(roundedRect: tile, xRadius: 186, yRadius: 186)
withShadow(rgb(0, 0, 0, 0.45), blur: 30, offset: NSSize(width: 0, height: -12)) {
    rgb(0, 0, 0).setFill()
    tileShape.fill()
}
NSGradient(colors: [rgb(0.16, 0.24, 0.52), rgb(0.08, 0.10, 0.28), rgb(0.03, 0.04, 0.12)])!.draw(in: tileShape, angle: -90)

let c = NSPoint(x: 512, y: 512)
let outer: CGFloat = 300
let inner: CGFloat = 112
let count = 6
let step = 360.0 / Double(count)
let gap: CGFloat = 5 // degrees between slices

func wedge(_ i: Int) -> NSBezierPath {
    // Slice 0 at 12 o'clock, clockwise. NSBezierPath angles are counterclockwise from 3 o'clock.
    let mid = 90 - step * Double(i)
    let start = CGFloat(mid - step / 2) + gap / 2
    let end = CGFloat(mid + step / 2) - gap / 2
    let path = NSBezierPath()
    path.appendArc(withCenter: c, radius: outer, startAngle: start, endAngle: end)
    path.appendArc(withCenter: c, radius: inner, startAngle: end, endAngle: start, clockwise: true)
    path.close()
    return path
}

for i in 0..<count where i != 1 {
    let path = wedge(i)
    NSGradient(colors: [rgb(1, 1, 1, 0.26), rgb(1, 1, 1, 0.10)])!.draw(in: path, angle: -90)
    rgb(1, 1, 1, 0.35).setStroke()
    path.lineWidth = 3
    path.stroke()
}

// The lit slice, glowing.
let lit = wedge(1)
withShadow(rgb(0.38, 0.86, 1.0, 0.9), blur: 60) {
    rgb(0.38, 0.86, 1.0).setFill()
    lit.fill()
}
NSGradient(colors: [rgb(0.55, 0.93, 1.0), rgb(0.28, 0.62, 1.0)])!.draw(in: lit, angle: -60)

// Center dot.
let dot = NSBezierPath(ovalIn: NSRect(x: c.x - 44, y: c.y - 44, width: 88, height: 88))
NSGradient(colors: [rgb(1, 1, 1, 0.95), rgb(0.8, 0.86, 1, 0.85)])!.draw(in: dot, angle: -90)

NSGraphicsContext.restoreGraphicsState()
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
