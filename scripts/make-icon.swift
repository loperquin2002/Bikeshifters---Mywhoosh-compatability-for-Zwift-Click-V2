// Renders the BikeShifters app icon into an .iconset folder; build-app.sh turns it into AppIcon.icns.
//   swift scripts/make-icon.swift <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset")
try? FileManager.default.removeItem(at: out)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)

    // macOS icon grid: ~80% body with a soft drop shadow, continuous-corner rounded square.
    let inset = s * 0.1
    let body = NSRect(x: inset, y: inset * 1.15, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = s * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [NSColor(srgbRed: 1.00, green: 0.55, blue: 0.16, alpha: 1),
                        NSColor(srgbRed: 0.93, green: 0.27, blue: 0.10, alpha: 1)])!
        .draw(in: shape, angle: -90)

    // Bicycle glyph.
    let white = NSColor.white
    let config = NSImage.SymbolConfiguration(pointSize: s * 0.36, weight: .semibold)
        .applying(.init(paletteColors: [white]))
    if let bike = NSImage(systemSymbolName: "bicycle", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        let size = bike.size
        bike.draw(in: NSRect(x: (s - size.width) / 2, y: body.minY + body.height * 0.40,
                             width: size.width, height: size.height))
    }

    // "−" and "+" shifter buttons.
    let r = body.width * 0.105
    let cy = body.minY + body.height * 0.25
    for (i, sign) in ["−", "+"].enumerated() {
        let cx = s / 2 + (i == 0 ? -1 : 1) * body.width * 0.17
        let circle = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
        white.withAlphaComponent(0.95).setFill()
        circle.fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: r * 1.7, weight: .heavy),
            .foregroundColor: NSColor(srgbRed: 0.93, green: 0.30, blue: 0.10, alpha: 1),
        ]
        let text = NSAttributedString(string: sign, attributes: attrs)
        let ts = text.size()
        text.draw(at: NSPoint(x: cx - ts.width / 2, y: cy - ts.height / 2 + r * 0.05))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
print("Wrote \(out.path)")
