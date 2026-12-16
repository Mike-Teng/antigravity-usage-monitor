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

// Map SVG 256x256 (content rect 12..244, 232x232) into macOS HIG 824x824 squircle (100..924)
func svgPt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    let scale = 824.0 / 232.0
    return CGPoint(x: 100.0 + (x - 12.0) * scale, y: 100.0 + (y - 12.0) * scale)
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

    // Ensure full transparent canvas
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

    // 2. Clip inside squircle for background, glow, gauge ring, and arch
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Dark linear background gradient (#222733 -> #181b24 -> #11141b)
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

    // Subtle radial ambient glow behind the arch
    let glowGrad = makeGradient([
        (0.0, srgbColor(49, 134, 255, 0.22)),
        (0.55, srgbColor(0, 185, 92, 0.08)),
        (1.0, srgbColor(24, 27, 36, 0.0))
    ])
    ctx.drawRadialGradient(
        glowGrad,
        startCenter: CGPoint(x: 512, y: 492),
        startRadius: 0,
        endCenter: CGPoint(x: 512, y: 492),
        endRadius: 320,
        options: []
    )

    // 3. Full 360° gauge track ring
    let svgScale = 824.0 / 232.0
    let ringRadius: CGFloat = 86.0 * svgScale
    let ringWidth: CGFloat = 14.0 * svgScale

    ctx.saveGState()
    ctx.addArc(
        center: CGPoint(x: 512, y: 512),
        radius: ringRadius,
        startAngle: 0,
        endAngle: 2.0 * .pi,
        clockwise: false
    )
    ctx.setLineWidth(ringWidth)
    ctx.setStrokeColor(srgbColor(255, 255, 255, 0.09))
    ctx.strokePath()
    ctx.restoreGState()

    // 4. Active 76% quota arc starting at 12 o'clock clockwise
    let arcPath = CGMutablePath()
    arcPath.addArc(
        center: CGPoint(x: 512, y: 512),
        radius: ringRadius,
        startAngle: -.pi / 2.0,
        endAngle: -.pi / 2.0 + 2.0 * .pi * 0.76,
        clockwise: false
    )
    let strokedArc = arcPath.copy(
        strokingWithWidth: ringWidth,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 4.0
    )
    ctx.saveGState()
    ctx.addPath(strokedArc)
    ctx.clip()
    let ringGrad = makeGradient([
        (0.0, srgbColor(52, 211, 153)),
        (0.55, srgbColor(34, 211, 238)),
        (1.0, srgbColor(49, 134, 255))
    ])
    ctx.drawLinearGradient(
        ringGrad,
        start: CGPoint(x: 100, y: 100),
        end: CGPoint(x: 924, y: 924),
        options: []
    )
    ctx.restoreGState()

    // 5. Antigravity stylized arch (exact geometry from assets/icon.svg)
    let archPath = CGMutablePath()
    archPath.move(to: svgPt(84, 166))
    archPath.addCurve(
        to: svgPt(110, 107),
        control1: svgPt(93, 156),
        control2: svgPt(101, 135)
    )
    archPath.addCurve(
        to: svgPt(128, 82),
        control1: svgPt(116, 89),
        control2: svgPt(122, 82)
    )
    archPath.addCurve(
        to: svgPt(146, 107),
        control1: svgPt(134, 82),
        control2: svgPt(140, 89)
    )
    archPath.addCurve(
        to: svgPt(172, 166),
        control1: svgPt(155, 135),
        control2: svgPt(163, 156)
    )

    let archWidth: CGFloat = 19.0 * svgScale
    let strokedArch = archPath.copy(
        strokingWithWidth: archWidth,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 4.0
    )

    // Soft glow behind the arch
    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: 16.0 * scale,
        color: srgbColor(49, 134, 255, 0.35)
    )
    ctx.addPath(strokedArch)
    ctx.setFillColor(srgbColor(49, 134, 255, 0.25))
    ctx.fillPath()
    ctx.restoreGState()

    // 4-color Antigravity gradient fill inside the arch stroke
    ctx.saveGState()
    ctx.addPath(strokedArch)
    ctx.clip()
    let agyGrad = makeGradient([
        (0.0, srgbColor(49, 134, 255)),
        (0.35, srgbColor(0, 185, 92)),
        (0.70, srgbColor(255, 228, 50)),
        (1.0, srgbColor(252, 65, 61))
    ])
    ctx.drawLinearGradient(
        agyGrad,
        start: svgPt(84, 172),
        end: svgPt(172, 82),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // End squircle clip
    ctx.restoreGState()

    // 6. Subtle inner border highlight on squircle
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()
    ctx.addPath(squirclePath)
    ctx.setLineWidth(6.0)
    ctx.setStrokeColor(srgbColor(255, 255, 255, 0.16))
    ctx.strokePath()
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
