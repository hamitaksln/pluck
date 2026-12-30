// Generates assets/AppIcon.icns for Pluck.
//
// Usage: swift tools/gen_icon.swift [output.icns]
//
// The mark: a sunny tile (the screen) with a square plucked out of it. The hole
// shows the dark inside; the lifted piece floats up and to the right.

import AppKit
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

let baseSize: CGFloat = 1024
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

// Rounded rect with Apple's continuous corner curve.
func continuousRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
}

func rotated(_ path: CGPath, degrees: CGFloat, dx: CGFloat, dy: CGFloat) -> CGPath {
    let box = path.boundingBox
    var t = CGAffineTransform(translationX: box.midX + dx, y: box.midY + dy)
        .rotated(by: degrees * .pi / 180)
        .translatedBy(x: -box.midX, y: -box.midY)
    return path.copy(using: &t)!
}

// Vertical gradient clipped to `path`.
func fill(_ ctx: CGContext, _ path: CGPath, colors: [UInt32], from y0: CGFloat, to y1: CGFloat) {
    let grad = CGGradient(colorsSpace: srgb, colors: colors.map { color($0) } as CFArray, locations: nil)!
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

// Light inner edge.
func rim(_ ctx: CGContext, _ path: CGPath, width: CGFloat, alpha: CGFloat) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.addPath(path)
    ctx.setLineWidth(width * 2)
    ctx.setStrokeColor(color(0xFFFFFF, alpha))
    ctx.strokePath()
    ctx.restoreGState()
}

func drawIcon(in ctx: CGContext, size: CGFloat) {
    // Work in a 1024x1024 top-left-origin space, scaled to the target size.
    let scale = size / baseSize
    ctx.saveGState()
    ctx.translateBy(x: 0, y: size)
    ctx.scaleBy(x: scale, y: -scale)

    // CGContext shadows ignore the CTM, so scale them (and flip y) by hand.
    func setShadow(down: CGFloat, blur: CGFloat, _ shadowColor: CGColor) {
        ctx.setShadow(offset: CGSize(width: 0, height: -down * scale), blur: blur * scale, color: shadowColor)
    }
    func dropShadow(_ path: CGPath, down: CGFloat, blur: CGFloat, _ shadowColor: CGColor) {
        ctx.saveGState()
        setShadow(down: down, blur: blur, shadowColor)
        ctx.addPath(path)
        ctx.setFillColor(color(0x000000))
        ctx.fillPath()
        ctx.restoreGState()
    }

    // --- Tile ---
    let tile = continuousRect(CGRect(x: 100, y: 100, width: 824, height: 824), radius: 186)
    dropShadow(tile, down: 10, blur: 24, color(0x000000, 0.30))
    fill(ctx, tile, colors: [0xFFD84A, 0xFFB020, 0xFF7A2F], from: 100, to: 924)
    rim(ctx, tile, width: 4, alpha: 0.18)

    // --- Hole, with the tile's edge casting a shadow into it ---
    let hole = continuousRect(CGRect(x: 236, y: 410, width: 378, height: 378), radius: 84)
    fill(ctx, hole, colors: [0x3A1230, 0x5A1E3C], from: 410, to: 788)
    let surround = CGMutablePath()
    surround.addRect(CGRect(x: 0, y: 0, width: baseSize, height: baseSize))
    surround.addPath(hole)
    ctx.saveGState()
    ctx.addPath(hole)
    ctx.clip()
    setShadow(down: 22, blur: 34, color(0x14000F, 0.8))
    ctx.addPath(surround)
    ctx.setFillColor(color(0x000000))
    ctx.fillPath(using: .evenOdd)
    ctx.restoreGState()

    // --- Plucked piece: the same shape, lifted and tilted ---
    let piece = rotated(hole, degrees: 14, dx: 160, dy: -172)
    dropShadow(piece, down: 34, blur: 50, color(0x4A1000, 0.5))
    fill(ctx, piece, colors: [0xFFFFFF, 0xFFF1D6], from: 240, to: 640)
    rim(ctx, piece, width: 5, alpha: 0.7)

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
