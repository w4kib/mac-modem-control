// Draws the app icon at every size macOS wants. Usage: swift scripts/make-icon.swift <iconset-dir>
// Design: dark teal squircle, a tuning-dial ring of tick marks, an amber modem burst crossing it,
// and a red transmit LED in the gap at the bottom of the dial.
import AppKit
import CoreGraphics

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Draws on a 1024 x 1024 canvas, y pointing up. macOS icons keep their art in an 824-point body with margin around it.
func draw(_ g: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    let mid = CGPoint(x: 512, y: 512)

    // Soft drop shadow under the body.
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: color(0x000000, 0.5))
    g.setFillColor(color(0x0A1A25))
    g.addPath(shape); g.fillPath()
    g.restoreGState()

    g.saveGState()
    g.addPath(shape); g.clip()

    // Background: deep teal to near-black, with a glow behind the dial and a faint sheen across the top.
    let bg = CGGradient(colorsSpace: space, colors: [color(0x185068), color(0x07141D)] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    let glow = CGGradient(colorsSpace: space, colors: [color(0x38B6D2, 0.34), color(0x38B6D2, 0)] as CFArray, locations: [0, 1])!
    g.drawRadialGradient(glow, startCenter: mid, startRadius: 0, endCenter: mid, endRadius: 430, options: [])
    let sheen = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.10), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 600), options: [])

    // Tuning dial: 41 ticks over 270 degrees, open at the bottom, every fifth one long.
    g.setLineCap(.round)
    for i in 0...40 {
        let angle = (225 - 270 * CGFloat(i) / 40) * .pi / 180
        let major = i % 5 == 0
        let outer: CGFloat = 326, inner = outer - (major ? 60 : 34)
        g.setStrokeColor(color(0x9BE8F4, major ? 0.95 : 0.45))
        g.setLineWidth(major ? 13 : 8)
        g.move(to: CGPoint(x: mid.x + inner * cos(angle), y: mid.y + inner * sin(angle)))
        g.addLine(to: CGPoint(x: mid.x + outer * cos(angle), y: mid.y + outer * sin(angle)))
        g.strokePath()
    }

    // Carrier baseline.
    g.setStrokeColor(color(0x9BE8F4, 0.30))
    g.setLineWidth(5)
    g.move(to: CGPoint(x: 258, y: 512)); g.addLine(to: CGPoint(x: 766, y: 512)); g.strokePath()

    // The modem burst: a carrier under a bell-shaped envelope, glowing amber.
    let burst = CGMutablePath()
    var x: CGFloat = 262
    while x <= 762 {
        let env = exp(-pow((x - 512) / 128, 2))
        let y = 512 + 196 * env * sin((x - 512) / 100 * 2 * .pi)
        if x == 262 { burst.move(to: CGPoint(x: x, y: y)) } else { burst.addLine(to: CGPoint(x: x, y: y)) }
        x += 2
    }
    g.setLineJoin(.round)
    for (width, alpha) in [(64.0, 0.10), (44.0, 0.16), (28.0, 0.26)] {
        g.setStrokeColor(color(0xFFB11F, alpha)); g.setLineWidth(width)
        g.addPath(burst); g.strokePath()
    }
    g.setStrokeColor(color(0xFFD27A)); g.setLineWidth(17)
    g.addPath(burst); g.strokePath()
    g.setStrokeColor(color(0xFFF1CC)); g.setLineWidth(6)
    g.addPath(burst); g.strokePath()

    // Transmit LED in the gap of the dial.
    let led = CGPoint(x: 512, y: 196)
    let ledGlow = CGGradient(colorsSpace: space, colors: [color(0xFF5A4E, 0.65), color(0xFF5A4E, 0)] as CFArray, locations: [0, 1])!
    g.drawRadialGradient(ledGlow, startCenter: led, startRadius: 0, endCenter: led, endRadius: 70, options: [])
    g.setFillColor(color(0xFF6A5E))
    g.fillEllipse(in: CGRect(x: led.x - 24, y: led.y - 24, width: 48, height: 48))
    g.setFillColor(color(0xFFC2BC))
    g.fillEllipse(in: CGRect(x: led.x - 11, y: led.y + 2, width: 14, height: 14))

    g.restoreGState()

    // Thin highlight on the edge of the body.
    g.setStrokeColor(color(0xFFFFFF, 0.12)); g.setLineWidth(3)
    g.addPath(shape); g.strokePath()
}

func png(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    draw(ctx.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count == 2 else { print("usage: make-icon.swift <iconset-dir>"); exit(2) }
let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let sizes: [(String, Int)] = [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                              ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)]
for (name, px) in sizes { try png(pixels: px).write(to: dir.appendingPathComponent("icon_\(name).png")) }
print("wrote \(sizes.count) icons to \(dir.path)")
