// Generates assets/AppIcon.icns for Pluck.
//
// Usage: swift tools/gen_icon.swift [output.icns]
//
// The mark: a macOS-style squircle in an indigo/violet gradient holding a
// glassy screenshot panel framed by white selection brackets, with a coral
// marker-drawn "P" (Pluck + annotation) inside.

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let baseSize: CGFloat = 1024

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255
    let g = CGFloat((hex >> 8) & 0xFF) / 255
    let b = CGFloat(hex & 0xFF) / 255
    return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func cgPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

// Apple-like continuous squircle: superellipse with exponent 5.
func squirclePath(cx: CGFloat, cy: CGFloat, half: CGFloat, n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + half * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + half * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        if i == 0 { path.move(to: cgPoint(x, y)) } else { path.addLine(to: cgPoint(x, y)) }
    }
    path.closeSubpath()
    return path
}

func roundedRectPath(_ rect: CGRect, radius r: CGFloat) -> CGPath {
    let k = r * 0.5522847498
    let x0 = rect.minX, x1 = rect.maxX, y0 = rect.minY, y1 = rect.maxY
    let path = CGMutablePath()
    path.move(to: cgPoint(x0 + r, y0))
    path.addLine(to: cgPoint(x1 - r, y0))
    path.addCurve(to: cgPoint(x1, y0 + r), control1: cgPoint(x1 - r + k, y0), control2: cgPoint(x1, y0 + r - k))
    path.addLine(to: cgPoint(x1, y1 - r))
    path.addCurve(to: cgPoint(x1 - r, y1), control1: cgPoint(x1, y1 - r + k), control2: cgPoint(x1 - r + k, y1))
    path.addLine(to: cgPoint(x0 + r, y1))
    path.addCurve(to: cgPoint(x0, y1 - r), control1: cgPoint(x0 + r - k, y1), control2: cgPoint(x0, y1 - r + k))
    path.addLine(to: cgPoint(x0, y0 + r))
    path.addCurve(to: cgPoint(x0 + r, y0), control1: cgPoint(x0, y0 + r - k), control2: cgPoint(x0 + r - k, y0))
    path.closeSubpath()
    return path
}

func linearGradient(_ ctx: CGContext, colors: [(UInt32, CGFloat)], locations: [CGFloat],
                    start: CGPoint, end: CGPoint) {
    let cgColors = colors.map { color($0.0, $0.1) } as CFArray
    let grad = CGGradient(colorsSpace: srgb, colors: cgColors, locations: locations)!
    ctx.drawLinearGradient(grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func radialGlow(_ ctx: CGContext, center: CGPoint, radius: CGFloat,
                inner: (UInt32, CGFloat), outer: (UInt32, CGFloat)) {
    let grad = CGGradient(colorsSpace: srgb,
                          colors: [color(inner.0, inner.1), color(outer.0, outer.1)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0,
                           endCenter: center, endRadius: radius, options: [])
}

// One corner bracket of the selection frame, matching `rect` with corner radius `r`.
// `arm` is the total distance from the corner along each edge.
func bracketPath(rect: CGRect, radius r: CGFloat, arm: CGFloat, corner: Int) -> CGPath {
    let k = r * 0.5522847498
    let x0 = rect.minX, x1 = rect.maxX, y0 = rect.minY, y1 = rect.maxY
    let path = CGMutablePath()
    switch corner {
    case 0: // top-left
        path.move(to: cgPoint(x0 + arm, y0))
        path.addLine(to: cgPoint(x0 + r, y0))
        path.addCurve(to: cgPoint(x0, y0 + r), control1: cgPoint(x0 + r - k, y0), control2: cgPoint(x0, y0 + r - k))
        path.addLine(to: cgPoint(x0, y0 + arm))
    case 1: // top-right
        path.move(to: cgPoint(x1 - arm, y0))
        path.addLine(to: cgPoint(x1 - r, y0))
        path.addCurve(to: cgPoint(x1, y0 + r), control1: cgPoint(x1 - r + k, y0), control2: cgPoint(x1, y0 + r - k))
        path.addLine(to: cgPoint(x1, y0 + arm))
    case 2: // bottom-right
        path.move(to: cgPoint(x1, y1 - arm))
        path.addLine(to: cgPoint(x1, y1 - r))
        path.addCurve(to: cgPoint(x1 - r, y1), control1: cgPoint(x1, y1 - r + k), control2: cgPoint(x1 - r + k, y1))
        path.addLine(to: cgPoint(x1 - arm, y1))
    default: // bottom-left
        path.move(to: cgPoint(x0, y1 - arm))
        path.addLine(to: cgPoint(x0, y1 - r))
        path.addCurve(to: cgPoint(x0 + r, y1), control1: cgPoint(x0, y1 - r + k), control2: cgPoint(x0 + r - k, y1))
        path.addLine(to: cgPoint(x0 + arm, y1))
    }
    return path
}

// Marker-drawn "P": slightly tilted stem plus a hand-drawn bowl.
func markerPath() -> CGPath {
    let path = CGMutablePath()
    // Stem
    path.move(to: cgPoint(430, 690))
    path.addLine(to: cgPoint(462, 372))
    // Bowl, continuing from the stem top back into the stem mid.
    let stemTop = cgPoint(462, 372)
    path.move(to: stemTop)
    path.addCurve(to: cgPoint(628, 505),
                  control1: cgPoint(608, 330), control2: cgPoint(690, 408))
    path.addCurve(to: cgPoint(472, 545),
                  control1: cgPoint(594, 562), control2: cgPoint(520, 566))
    return path
}

func drawIcon(in ctx: CGContext, size: CGFloat) {
    // Work in a 1024x1024 top-left-origin space, scaled to the target size.
    ctx.saveGState()
    let scale = size / baseSize
    ctx.translateBy(x: 0, y: size)
    ctx.scaleBy(x: scale, y: -scale)

    // --- Squircle background ---
    let squircle = squirclePath(cx: 512, cy: 512, half: 412)

    // Soft drop shadow under the tile.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 20), blur: 38, color: color(0x0B0730, 0.34))
    ctx.addPath(squircle)
    ctx.setFillColor(color(0x4A36E8))
    ctx.fillPath()
    ctx.restoreGState()

    // Base gradient + highlights, clipped to the squircle.
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    linearGradient(ctx,
                   colors: [(0x8A79FF, 1), (0x5A45F3, 1), (0x3421B8, 1), (0x1F1180, 1)],
                   locations: [0, 0.42, 0.8, 1],
                   start: cgPoint(180, 40), end: cgPoint(860, 1000))
    radialGlow(ctx, center: cgPoint(300, 150), radius: 560,
               inner: (0xFFFFFF, 0.36), outer: (0xFFFFFF, 0))
    radialGlow(ctx, center: cgPoint(820, 900), radius: 480,
               inner: (0x12064F, 0.42), outer: (0x12064F, 0))
    // Inner rim highlight.
    ctx.addPath(squircle)
    ctx.setStrokeColor(color(0xFFFFFF, 0.22))
    ctx.setLineWidth(7)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // --- Glass screenshot panel ---
    let panelRect = CGRect(x: 272, y: 272, width: 480, height: 480)
    let panel = roundedRectPath(panelRect, radius: 104)
    ctx.saveGState()
    ctx.addPath(panel)
    ctx.clip()
    linearGradient(ctx,
                   colors: [(0xFFFFFF, 0.18), (0xFFFFFF, 0.06)],
                   locations: [0, 1],
                   start: cgPoint(512, 272), end: cgPoint(512, 752))
    ctx.restoreGState()
    ctx.addPath(panel)
    ctx.setStrokeColor(color(0xFFFFFF, 0.24))
    ctx.setLineWidth(8)
    ctx.strokePath()

    // --- Selection brackets ---
    let bracketWidth: CGFloat = 56
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 20, color: color(0x0B0730, 0.30))
    ctx.setStrokeColor(color(0xFFFFFF, 1))
    ctx.setLineWidth(bracketWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    for corner in 0..<4 {
        ctx.addPath(bracketPath(rect: panelRect, radius: 104, arm: 206, corner: corner))
        ctx.strokePath()
    }
    ctx.restoreGState()

    // --- Coral marker "P" ---
    let marker = markerPath()
    let markerWidth: CGFloat = 78
    ctx.saveGState()
    // Tilt the letter slightly for a hand-drawn feel.
    ctx.translateBy(x: 512, y: 512)
    ctx.rotate(by: -0.055)
    ctx.translateBy(x: -512, y: -512)

    // Drop shadow pass, then gradient fill clipped to the stroked path.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 22, color: color(0x12073A, 0.36))
    ctx.addPath(marker)
    ctx.setStrokeColor(color(0xFF6A5A))
    ctx.setLineWidth(markerWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(marker)
    ctx.setLineWidth(markerWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    linearGradient(ctx,
                   colors: [(0xFFD26B, 1), (0xFF9A4D, 1), (0xFF4D6D, 1)],
                   locations: [0, 0.5, 1],
                   start: cgPoint(560, 330), end: cgPoint(440, 690))
    ctx.restoreGState()
    ctx.restoreGState()

    ctx.restoreGState()
}

func render(size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    ctx.setAllowsAntialiasing(true)
    drawIcon(in: ctx, size: CGFloat(size))
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fatalError("cannot create PNG destination at \(url.path)")
    }
    CGImageDestinationAddImage(dest, image, nil)
    precondition(CGImageDestinationFinalize(dest), "failed to write \(url.path)")
}

let args = CommandLine.arguments
let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let outputURL = args.count > 1
    ? URL(fileURLWithPath: args[1])
    : repoRoot.appendingPathComponent("assets/AppIcon.icns")

try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pluck-icon-\(getpid())")
let iconset = tmpDir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: tmpDir)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]
var cache: [Int: CGImage] = [:]
for (name, px) in entries {
    let image = cache[px] ?? render(size: px)
    cache[px] = image
    writePNG(image, to: iconset.appendingPathComponent(name))
}

// Also export a 1024 preview next to the icns when generating into assets/.
if args.count <= 1 {
    writePNG(cache[1024]!, to: repoRoot.appendingPathComponent("assets/AppIcon.png"))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconset.path, "-o", outputURL.path]
try proc.run()
proc.waitUntilExit()
try? FileManager.default.removeItem(at: tmpDir)
precondition(proc.terminationStatus == 0, "iconutil failed")
print("Generated \(outputURL.path)")
