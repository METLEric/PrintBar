// Draws the app icon: a print head over a half-finished layered block. Usage: swift make_icon.swift out.iconset
import AppKit

let out = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double, _ c: NSColor) {
    c.setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
}
for (points, scale) in [16, 32, 128, 256, 512].flatMap({ p in [(p, 1), (p, 2)] }) {
    let px = points * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.cgContext.scaleBy(x: Double(px) / 1024, y: Double(px) / 1024)
    box(100, 100, 824, 824, 185, NSColor(red: 0.13, green: 0.17, blue: 0.22, alpha: 1))
    let filament = NSColor(red: 1, green: 0.62, blue: 0.2, alpha: 1)
    for (i, w) in [440.0, 440, 440, 250].enumerated() { box(292, 260 + Double(i) * 72, w, 58, 29, filament) }
    box(452, 640, 180, 150, 28, .white)
    NSColor.white.setFill()
    let tip = NSBezierPath()
    tip.move(to: NSPoint(x: 482, y: 645)); tip.line(to: NSPoint(x: 602, y: 645))
    tip.line(to: NSPoint(x: 560, y: 560)); tip.line(to: NSPoint(x: 524, y: 560)); tip.close(); tip.fill()
    try rep.representation(using: .png, properties: [:])!
        .write(to: out.appending(path: "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
}
