import AppKit
import CoreGraphics

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
let size: CGFloat = 1024

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Outer macOS icon squircle inset (standard 824x824 inside 1024x1024)
let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let cornerRadius: CGFloat = 185
let squircle = CGPath(roundedRect: iconRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// Subtle drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 36, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
ctx.addPath(squircle)
ctx.setFillColor(CGColor(red: 0.05, green: 0.07, blue: 0.14, alpha: 1.0))
ctx.fillPath()
ctx.restoreGState()

// Clip to squircle for rich layered glass background
ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()

// Deep obsidian-midnight base gradient
let baseGrad = CGGradient(
    colorsSpace: colorSpace,
    colors: [
        CGColor(red: 0.07, green: 0.10, blue: 0.22, alpha: 1.0),
        CGColor(red: 0.04, green: 0.05, blue: 0.11, alpha: 1.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(baseGrad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

// Aurora radial glows
func drawOrb(center: CGPoint, radius: CGFloat, color: CGColor) {
    let grad = CGGradient(
        colorsSpace: colorSpace,
        colors: [color, color.copy(alpha: 0.0)!] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}

drawOrb(center: CGPoint(x: 260, y: 740), radius: 420, color: CGColor(red: 0.12, green: 0.65, blue: 1.0, alpha: 0.65))
drawOrb(center: CGPoint(x: 780, y: 310), radius: 400, color: CGColor(red: 0.68, green: 0.30, blue: 1.0, alpha: 0.58))
drawOrb(center: CGPoint(x: 340, y: 260), radius: 340, color: CGColor(red: 0.12, green: 0.90, blue: 0.72, alpha: 0.42))

// Subtle concentric glass radar rings
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
ctx.setLineWidth(3)
for r: CGFloat in [165, 250, 335] {
    ctx.strokeEllipse(in: CGRect(x: 512 - r, y: 512 - r, width: r * 2, height: r * 2))
}

// Inner translucent glass disc
let discRect = CGRect(x: 222, y: 222, width: 580, height: 580)
ctx.saveGState()
ctx.addEllipse(in: discRect)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.07))
ctx.fillPath()
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
ctx.setLineWidth(3.5)
ctx.strokeEllipse(in: discRect)
ctx.restoreGState()

// Pulse ECG waveform path
let wavePath = CGMutablePath()
wavePath.move(to: CGPoint(x: 200, y: 512))
wavePath.addLine(to: CGPoint(x: 335, y: 512))
wavePath.addLine(to: CGPoint(x: 392, y: 635))
wavePath.addLine(to: CGPoint(x: 458, y: 332))
wavePath.addLine(to: CGPoint(x: 538, y: 718))
wavePath.addLine(to: CGPoint(x: 606, y: 405))
wavePath.addLine(to: CGPoint(x: 656, y: 512))
wavePath.addLine(to: CGPoint(x: 824, y: 512))

// Soft neon glow behind pulse
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 42, color: CGColor(red: 0.22, green: 0.85, blue: 1.0, alpha: 0.95))
ctx.addPath(wavePath)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.setLineWidth(38)
ctx.setStrokeColor(CGColor(red: 0.25, green: 0.85, blue: 1.0, alpha: 0.85))
ctx.strokePath()
ctx.restoreGState()

// Gradient stroke for pulse line (same width & round caps via stroked path copy)
ctx.saveGState()
let strokedWave = wavePath.copy(strokingWithWidth: 28, lineCap: .round, lineJoin: .round, miterLimit: 4)
ctx.addPath(strokedWave)
ctx.clip()
let waveGrad = CGGradient(
    colorsSpace: colorSpace,
    colors: [
        CGColor(red: 0.22, green: 0.94, blue: 0.78, alpha: 1.0),
        CGColor(red: 0.55, green: 0.88, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.95, green: 0.98, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.78, green: 0.52, blue: 1.0, alpha: 1.0)
    ] as CFArray,
    locations: [0.0, 0.35, 0.65, 1.0]
)!
ctx.drawLinearGradient(waveGrad, start: CGPoint(x: 185, y: 512), end: CGPoint(x: 840, y: 512), options: [])
ctx.restoreGState()

// Top glass specular sheen
let sheenGrad = CGGradient(
    colorsSpace: colorSpace,
    colors: [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.28),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: 80, y: 580, width: 864, height: 480))
ctx.clip()
ctx.drawLinearGradient(sheenGrad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 580), options: [])
ctx.restoreGState()

// Crisp glass rim border
ctx.addPath(squircle)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.38))
ctx.setLineWidth(6)
ctx.strokePath()

ctx.restoreGState()

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to make CGImage\n", stderr)
    exit(1)
}
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try pngData.write(to: URL(fileURLWithPath: outputPath))
print("Generated icon PNG: \(outputPath)")
