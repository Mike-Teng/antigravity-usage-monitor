#!/usr/bin/env swift

import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: render_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let iconSizes: [(filename: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func srgbColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(
        colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        components: [r / 255.0, g / 255.0, b / 255.0, a]
    )!
}

func makeGradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let colors = stops.map { $0.1 } as CFArray
    let locations = stops.map { $0.0 }
    return CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations)!
}

// Map 16x16 MenuBarStatusIcon coordinates (content rect 1..15, 14x14) into macOS HIG 824x824 squircle (100..924)
func iconPt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    let scale = 824.0 / 14.0
    return CGPoint(x: 100.0 + (x - 1.0) * scale, y: 100.0 + (y - 1.0) * scale)
}

func renderIcon(pixels: Int) throws -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "RenderIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }
    rep.size = NSSize(width: pixels, height: pixels)

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "RenderIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext

    ctx.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))

    let scale = CGFloat(pixels) / 1024.0
    // Flip to 1024x1024 top-down virtual coordinate system
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: scale, y: -scale)

    let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircleRadius: CGFloat = 185.4
    let squirclePath = CGPath(
        roundedRect: squircleRect,
        cornerWidth: squircleRadius,
        cornerHeight: squircleRadius,
        transform: nil
    )

    // 1. Subtle macOS HIG drop shadow beneath the squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -14.0 * scale),
        blur: 22.0 * scale,
        color: srgbColor(0, 0, 0, 0.34)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(srgbColor(24, 27, 36, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Dark linear background gradient inside squircle (#222733 -> #181b24 -> #11141b)
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    let bgGrad = makeGradient([
        (0.0, srgbColor(34, 39, 51)),
        (0.55, srgbColor(24, 27, 36)),
        (1.0, srgbColor(17, 20, 27))
    ])
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: 100, y: 100),
        end: CGPoint(x: 924, y: 924),
        options: []
    )

    // 3. Clean white Antigravity arch matching MenuBarStatusIcon
    let unitScale = 824.0 / 14.0
    let archPath = CGMutablePath()
    archPath.move(to: iconPt(4.5, 11.5))
    archPath.addCurve(
        to: iconPt(8.0, 4.5),
        control1: iconPt(5.7, 8.8),
        control2: iconPt(6.8, 4.5)
    )
    archPath.addCurve(
        to: iconPt(11.5, 11.5),
        control1: iconPt(9.2, 4.5),
        control2: iconPt(10.3, 8.8)
    )

    ctx.addPath(archPath)
    ctx.setLineWidth(1.9 * unitScale)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(srgbColor(240, 240, 240, 0.95))
    ctx.strokePath()

    // End squircle clip
    ctx.restoreGState()

    // 4. Subtle border highlight on squircle
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.setLineWidth(28.0)
    ctx.setStrokeColor(srgbColor(255, 255, 255, 0.20))
    ctx.clip()
    ctx.addPath(squirclePath)
    ctx.strokePath()
    ctx.restoreGState()

    // 5. Vivid emerald status dot notched at bottom-right (matching MenuBarStatusIcon)
    let dotCenter = iconPt(12.9, 12.9)
    let outerR = 2.9 * unitScale
    let innerR = 2.0 * unitScale

    ctx.saveGState()
    ctx.setFillColor(srgbColor(24, 27, 36, 1.0))
    ctx.fillEllipse(in: CGRect(
        x: dotCenter.x - outerR,
        y: dotCenter.y - outerR,
        width: outerR * 2,
        height: outerR * 2
    ))
    ctx.setFillColor(srgbColor(52, 211, 153, 1.0))
    ctx.fillEllipse(in: CGRect(
        x: dotCenter.x - innerR,
        y: dotCenter.y - innerR,
        width: innerR * 2,
        height: innerR * 2
    ))
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "RenderIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    return pngData
}

for entry in iconSizes {
    let data = try renderIcon(pixels: entry.pixels)
    let fileURL = outputDir.appendingPathComponent(entry.filename)
    try data.write(to: fileURL)
}
