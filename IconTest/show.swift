import AppKit
let apps = try FileManager.default.contentsOfDirectory(atPath: "/tmp/t").filter { $0.hasSuffix(".app") }.sorted()
let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 760, pixelsHigh: 140 * apps.count, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let c = NSGraphicsContext(bitmapImageRep: b)!
NSGraphicsContext.current = c
for (i, a) in apps.enumerated() {
    print(i, a)
    let icon = NSWorkspace.shared.icon(forFile: "/tmp/t/" + a)
    let y = CGFloat(140 * (apps.count - 1 - i))
    var x: CGFloat = 0
    for s: CGFloat in [16, 32, 64, 128] { icon.draw(in: NSRect(x: x, y: y, width: s, height: s)); x += s + 8 }
    c.cgContext.saveGState()
    c.cgContext.translateBy(x: x, y: y); c.cgContext.scaleBy(x: 2, y: 2)
    var u: CGFloat = 0
    for s: CGFloat in [16, 32, 64] { icon.draw(in: NSRect(x: u, y: 0, width: s, height: s)); u += s + 4 }
    c.cgContext.restoreGState()
}
c.flushGraphics()
try b.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/t/out.png"))
