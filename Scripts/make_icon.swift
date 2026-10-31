// Draws the Sweeply app icon (1024×1024 PNG): a teal→mint tile, a sweeping arc and a sparkle.
// Usage: swift Scripts/make_icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "icon_1024.png"

let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Rounded tile with the standard macOS margin.
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let tile = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: NSColor.black.withAlphaComponent(0.3).cgColor)
ctx.addPath(tile)
ctx.setFillColor(NSColor.black.cgColor)
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tile)
ctx.clip()
let colors = [
    NSColor(red: 0.04, green: 0.33, blue: 0.40, alpha: 1).cgColor,
    NSColor(red: 0.07, green: 0.60, blue: 0.53, alpha: 1).cgColor,
    NSColor(red: 0.36, green: 0.88, blue: 0.66, alpha: 1).cgColor,
] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])

// Soft glow in the upper corner.
let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [NSColor.white.withAlphaComponent(0.35).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                      locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: rect.maxX - 160, y: rect.maxY - 160), startRadius: 0,
                       endCenter: CGPoint(x: rect.maxX - 160, y: rect.maxY - 160), endRadius: 520, options: [])

// Sweeping arc.
let center = CGPoint(x: size / 2 - 30, y: size / 2 + 10)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
ctx.setLineWidth(64)
ctx.setLineCap(.round)
ctx.addArc(center: center, radius: 250, startAngle: .pi * 0.95, endAngle: .pi * 1.75, clockwise: false)
ctx.strokePath()
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
ctx.setLineWidth(34)
ctx.addArc(center: center, radius: 160, startAngle: .pi * 1.0, endAngle: .pi * 1.6, clockwise: false)
ctx.strokePath()

// Four-point sparkle.
func sparkle(at p: CGPoint, radius r: CGFloat, alpha: CGFloat) {
    let path = CGMutablePath()
    let w = r * 0.28
    path.move(to: CGPoint(x: p.x, y: p.y + r))
    path.addQuadCurve(to: CGPoint(x: p.x + r, y: p.y), control: CGPoint(x: p.x + w, y: p.y + w))
    path.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r), control: CGPoint(x: p.x + w, y: p.y - w))
    path.addQuadCurve(to: CGPoint(x: p.x - r, y: p.y), control: CGPoint(x: p.x - w, y: p.y - w))
    path.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r), control: CGPoint(x: p.x - w, y: p.y + w))
    ctx.addPath(path)
    ctx.setFillColor(NSColor.white.withAlphaComponent(alpha).cgColor)
    ctx.fillPath()
}
sparkle(at: CGPoint(x: size / 2 + 110, y: size / 2 + 120), radius: 175, alpha: 1)
sparkle(at: CGPoint(x: size / 2 - 200, y: size / 2 + 200), radius: 70, alpha: 0.85)
ctx.restoreGState()

image.unlockFocus()

let rep = NSBitmapImageRep(cgImage: image.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
