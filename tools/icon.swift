// Draws the app icon by hand. Usage: swift tools/icon.swift <out.iconset dir>
import AppKit
let dir = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = CGFloat(px) / 1024
    let t = NSAffineTransform(); t.scale(by: k); t.concat()
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(red: 0.16, green: 0.80, blue: 0.70, alpha: 1), ending: NSColor(red: 0.05, green: 0.42, blue: 0.78, alpha: 1))!.draw(in: body, angle: -60)
    let c = NSPoint(x: 512, y: 440)
    func arc(_ from: CGFloat, _ to: CGFloat, _ color: NSColor) {
        let a = NSBezierPath(); a.appendArc(withCenter: c, radius: 270, startAngle: from, endAngle: to, clockwise: true)
        a.lineWidth = 74; a.lineCapStyle = .round; color.setStroke(); a.stroke()
    }
    arc(205, -25, NSColor.white.withAlphaComponent(0.32))
    arc(205, 125, .white)
    let n = NSBezierPath(); n.move(to: c); n.line(to: NSPoint(x: c.x + cos(125 * .pi / 180) * 185, y: c.y + sin(125 * .pi / 180) * 185))
    n.lineWidth = 50; n.lineCapStyle = .round; NSColor.white.setStroke(); n.stroke()
    NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: c.x - 58, y: c.y - 58, width: 116, height: 116)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try! draw(s).write(to: URL(fileURLWithPath: "\(dir)/icon_\(s)x\(s).png"))
    try! draw(s * 2).write(to: URL(fileURLWithPath: "\(dir)/icon_\(s)x\(s)@2x.png"))
}
