// Draws the 1024×1024 app icon PNG. Usage: swift scripts/make_icon.swift out.png
import AppKit

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let size = 1024

guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
    fatalError("Could not create bitmap")
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

// Background squircle on the standard macOS icon grid (824pt body inside 1024 canvas).
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bg = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGradient(colors: [color(0.16, 0.12, 0.38), color(0.85, 0.35, 0.36), color(0.99, 0.69, 0.30)])!
    .draw(in: bg, angle: 90)

let center = NSPoint(x: 512, y: 512)
func circle(_ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
}

// Lens barrel
color(1, 1, 1, 0.95).setFill()
circle(270).fill()
color(0.10, 0.10, 0.14).setFill()
circle(222).fill()

// Hour ticks around the lens
color(1, 1, 1, 0.9).setStroke()
for i in 0..<12 {
    let angle = CGFloat(i) * .pi / 6
    let inner: CGFloat = i % 3 == 0 ? 170 : 188
    let path = NSBezierPath()
    path.lineWidth = i % 3 == 0 ? 16 : 9
    path.lineCapStyle = .round
    path.move(to: NSPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner))
    path.line(to: NSPoint(x: center.x + cos(angle) * 205, y: center.y + sin(angle) * 205))
    path.stroke()
}

// Clock hands
func hand(angleDegrees: CGFloat, length: CGFloat, width: CGFloat, color c: NSColor) {
    let a = angleDegrees * .pi / 180
    let path = NSBezierPath()
    path.lineWidth = width
    path.lineCapStyle = .round
    path.move(to: center)
    path.line(to: NSPoint(x: center.x + cos(a) * length, y: center.y + sin(a) * length))
    c.setStroke()
    path.stroke()
}
hand(angleDegrees: 90, length: 150, width: 22, color: color(1, 1, 1))
hand(angleDegrees: 20, length: 110, width: 22, color: color(0.99, 0.69, 0.30))

color(1, 1, 1).setFill()
circle(26).fill()

// Recording dot
color(0.95, 0.23, 0.23).setFill()
NSBezierPath(ovalIn: NSRect(x: 735, y: 735, width: 90, height: 90)).fill()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("PNG encode failed") }
try png.write(to: URL(fileURLWithPath: outPath))
print("Wrote \(outPath)")
