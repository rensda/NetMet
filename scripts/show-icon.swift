// Saves the icon macOS shows for an app, at 256, 64, 32 and 16 pixels side by side.
// Usage: swift scripts/show-icon.swift <app> <png>
import AppKit

let app = URL(fileURLWithPath: CommandLine.arguments[1]).path
let icon = NSWorkspace.shared.icon(forFile: app)
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 368, pixelsHigh: 256, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
var x: CGFloat = 0
for size: CGFloat in [256, 64, 32, 16] {
    icon.draw(in: NSRect(x: x, y: 0, width: size, height: size))
    x += size
}
NSGraphicsContext.current?.flushGraphics()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
