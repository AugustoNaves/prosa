// Draws the Windows icons from the same "Calçadão" waves as the Mac icon (scripts/make-icon.swift):
// app icon PNGs (packed into icon.ico by make-icons.py) and the two tray icons (idle and recording).
// Runs on a Mac: swiftc -O windows/scripts/make-icons.swift -o /tmp/make-icons && /tmp/make-icons windows/src-tauri/icons
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let charcoal = NSColor(srgbRed: 0x2C / 255.0, green: 0x2C / 255.0, blue: 0x2A / 255.0, alpha: 1)
let cream = NSColor(srgbRed: 0xF1 / 255.0, green: 0xEF / 255.0, blue: 0xE8 / 255.0, alpha: 1)
let red = NSColor(srgbRed: 0xE5 / 255.0, green: 0x3E / 255.0, blue: 0x3E / 255.0, alpha: 1)

func render(size: Int, insetRatio: CGFloat, recording: Bool) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size)
    let inset = s * insetRatio
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    charcoal.setFill()
    NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225).fill()
    let width = rect.width * 0.66
    let left = rect.midX - width / 2
    let amplitude = rect.height * 0.055
    let wavelength = width / 1.35
    cream.setStroke()
    for offset in [0.12, -0.12] as [CGFloat] {
        let mid = rect.midY + rect.height * offset
        let path = NSBezierPath()
        path.lineWidth = max(1.6, rect.width * 0.085)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        var x: CGFloat = 0
        path.move(to: NSPoint(x: left, y: mid))
        while x < width {
            x = min(width, x + max(0.25, s / 256))
            path.line(to: NSPoint(x: left + x, y: mid + sin(x / wavelength * 2 * .pi) * amplitude))
        }
        path.stroke()
    }
    if recording {
        let d = s * 0.46
        let dot = NSRect(x: s - d, y: 0, width: d, height: d)
        charcoal.setFill()
        NSBezierPath(ovalIn: dot).fill()
        red.setFill()
        NSBezierPath(ovalIn: dot.insetBy(dx: s * 0.05, dy: s * 0.05)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for size in [16, 24, 32, 48, 64, 128, 256] {
    try render(size: size, insetRatio: 0.03, recording: false)?.write(to: out.appendingPathComponent("app-\(size).png"))
}
try render(size: 32, insetRatio: 0.03, recording: false)?.write(to: out.appendingPathComponent("32x32.png"))
try render(size: 128, insetRatio: 0.03, recording: false)?.write(to: out.appendingPathComponent("128x128.png"))
try render(size: 512, insetRatio: 0.03, recording: false)?.write(to: out.appendingPathComponent("icon.png"))
try render(size: 32, insetRatio: 0.0, recording: false)?.write(to: out.appendingPathComponent("tray-idle.png"))
try render(size: 32, insetRatio: 0.0, recording: true)?.write(to: out.appendingPathComponent("tray-recording.png"))
