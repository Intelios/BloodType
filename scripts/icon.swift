// Draws the app icon: a drop with a T in it, on a dark tile. Usage: swift scripts/icon.swift out.icns
import AppKit

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    let t = NSAffineTransform(); t.scale(by: s); t.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(red: 0.17, green: 0.16, blue: 0.17, alpha: 1), ending: NSColor(red: 0.07, green: 0.07, blue: 0.07, alpha: 1))!.draw(in: tile, angle: -90)
    let drop = NSBezierPath()
    drop.move(to: NSPoint(x: 512, y: 800))
    drop.curve(to: NSPoint(x: 702, y: 430), controlPoint1: NSPoint(x: 572, y: 690), controlPoint2: NSPoint(x: 702, y: 560))
    drop.curve(to: NSPoint(x: 512, y: 240), controlPoint1: NSPoint(x: 702, y: 325), controlPoint2: NSPoint(x: 617, y: 240))
    drop.curve(to: NSPoint(x: 322, y: 430), controlPoint1: NSPoint(x: 407, y: 240), controlPoint2: NSPoint(x: 322, y: 325))
    drop.curve(to: NSPoint(x: 512, y: 800), controlPoint1: NSPoint(x: 322, y: 560), controlPoint2: NSPoint(x: 452, y: 690))
    NSGradient(starting: NSColor(red: 0.93, green: 0.27, blue: 0.27, alpha: 1), ending: NSColor(red: 0.66, green: 0.08, blue: 0.12, alpha: 1))!.draw(in: drop, angle: -90)
    // A T cut into the drop.
    NSColor(red: 0.09, green: 0.09, blue: 0.09, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 404, y: 490, width: 216, height: 58), xRadius: 14, yRadius: 14).fill()
    NSBezierPath(roundedRect: NSRect(x: 483, y: 310, width: 58, height: 230), xRadius: 14, yRadius: 14).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = CommandLine.arguments[1]
let set = NSTemporaryDirectory() + "BloodType-\(getpid()).iconset"
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    try! draw(pt).write(to: URL(fileURLWithPath: "\(set)/icon_\(pt)x\(pt).png"))
    try! draw(pt * 2).write(to: URL(fileURLWithPath: "\(set)/icon_\(pt)x\(pt)@2x.png"))
}
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); p.arguments = ["-c", "icns", set, "-o", out]
try! p.run(); p.waitUntilExit()
try! FileManager.default.removeItem(atPath: set)
exit(p.terminationStatus)
