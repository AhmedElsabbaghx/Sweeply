// Draws the Sweeply app icon (1024×1024 PNG): a dark glass tile, a glowing mint sweep and a spark at its center.
// Usage: swift Scripts/make_icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "icon_1024.png"
let mint = NSColor(red: 0.37, green: 0.94, blue: 0.69, alpha: 1)
let space = CGColorSpaceCreateDeviceRGB()

let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Rounded tile with the standard macOS margin.
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let tile = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: NSColor.black.withAlphaComponent(0.45).cgColor)
ctx.addPath(tile)
ctx.setFillColor(NSColor.black.cgColor)
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tile)
ctx.clip()

// Graphite glass.
let body = CGGradient(colorsSpace: space, colors: [
    NSColor(red: 0.13, green: 0.15, blue: 0.15, alpha: 1).cgColor,
    NSColor(red: 0.04, green: 0.05, blue: 0.05, alpha: 1).cgColor,
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(body, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])

// Light pooled behind the mark and along the lower edge.
func pool(_ center: CGPoint, _ radius: CGFloat, _ alpha: CGFloat) {
    let glow = CGGradient(colorsSpace: space, colors: [mint.withAlphaComponent(alpha).cgColor, mint.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}
pool(CGPoint(x: size / 2, y: size / 2), 380, 0.26)
pool(CGPoint(x: size / 2, y: rect.minY - 40), 420, 0.34)

// The sweep: an arc that fades from nothing into bright mint, drawn in short steps.
let center = CGPoint(x: size / 2, y: size / 2)
let radius: CGFloat = 232
let start = CGFloat.pi * 1.28
let sweep = CGFloat.pi * 1.52
let steps = 160
ctx.setLineCap(.round)
for pass in 0..<2 {
    if pass == 0 {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 46, color: mint.withAlphaComponent(0.85).cgColor)
    }
    for i in 0..<steps {
        let t = CGFloat(i) / CGFloat(steps)
        let a0 = start - sweep * t
        let a1 = start - sweep * (t + 1.4 / CGFloat(steps))
        let ease = t * t
        ctx.setLineWidth(18 + 58 * t)
        ctx.setStrokeColor((pass == 0 ? mint : NSColor(red: 0.72, green: 1, blue: 0.87, alpha: 1)).withAlphaComponent(ease).cgColor)
        ctx.addArc(center: center, radius: radius, startAngle: a0, endAngle: a1, clockwise: true)
        ctx.strokePath()
    }
    if pass == 0 { ctx.restoreGState() }
}

// Four-point spark at the center of the sweep.
func sparkle(at p: CGPoint, radius r: CGFloat) {
    let path = CGMutablePath()
    let w = r * 0.16
    path.move(to: CGPoint(x: p.x, y: p.y + r))
    path.addQuadCurve(to: CGPoint(x: p.x + r, y: p.y), control: CGPoint(x: p.x + w, y: p.y + w))
    path.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r), control: CGPoint(x: p.x + w, y: p.y - w))
    path.addQuadCurve(to: CGPoint(x: p.x - r, y: p.y), control: CGPoint(x: p.x - w, y: p.y - w))
    path.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r), control: CGPoint(x: p.x - w, y: p.y + w))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 40, color: mint.cgColor)
    ctx.addPath(path)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
}
sparkle(at: center, radius: 128)

// Sheen on the top half of the glass.
let sheen = CGGradient(colorsSpace: space, colors: [NSColor.white.withAlphaComponent(0.1).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: size / 2 + 60), options: [])
ctx.restoreGState()

// Bright glass edge, stronger at the top.
ctx.saveGState()
ctx.addPath(tile)
ctx.setLineWidth(5)
ctx.replacePathWithStrokedPath()
ctx.clip()
let edge = CGGradient(colorsSpace: space, colors: [NSColor.white.withAlphaComponent(0.6).cgColor, mint.withAlphaComponent(0.3).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(edge, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])
ctx.restoreGState()

image.unlockFocus()

let rep = NSBitmapImageRep(cgImage: image.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
