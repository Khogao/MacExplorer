#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates a crisp macOS 27 Liquid Glass squircle App Icon (.iconset -> .icns)
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources"
let iconsetURL = URL(fileURLWithPath: outDir).appendingPathComponent("MacExplorer.iconset")
let fm = FileManager.default
try? fm.removeItem(at: iconsetURL)
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

    // macOS squircle background inset
    let pad = s * 0.08
    let rect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let corner = rect.width * 0.225
    let squircle = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Soft outer drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.04, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    ctx.addPath(squircle)
    ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.45, blue: 0.92, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Deep ocean-to-cyan Liquid Glass gradient inside squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colors = [
        NSColor(calibratedRed: 0.07, green: 0.30, blue: 0.72, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.14, green: 0.58, blue: 0.96, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.32, green: 0.78, blue: 0.99, alpha: 1.0).cgColor,
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
    }

    // Specular glass highlight arc at top
    let glossRect = CGRect(x: rect.minX - rect.width * 0.1, y: rect.midY + rect.height * 0.08, width: rect.width * 1.2, height: rect.height * 0.65)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.16).cgColor)
    ctx.fillEllipse(in: glossRect)

    // Stylized frosted Finder folder glyph in center
    let fw = rect.width * 0.62
    let fh = rect.height * 0.46
    let fx = rect.midX - fw * 0.5
    let fy = rect.midY - fh * 0.52

    // Back folder tab
    let tabPath = CGMutablePath()
    tabPath.addRoundedRect(in: CGRect(x: fx, y: fy + fh * 0.64, width: fw * 0.42, height: fh * 0.34), cornerWidth: s * 0.04, cornerHeight: s * 0.04)
    ctx.addPath(tabPath)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.72).cgColor)
    ctx.fillPath()

    // Front folder body
    let bodyRect = CGRect(x: fx, y: fy, width: fw, height: fh * 0.80)
    let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: s * 0.055, cornerHeight: s * 0.055, transform: nil)
    ctx.addPath(bodyPath)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.94).cgColor)
    ctx.fillPath()

    // Subtle lightning / speed slash in center of folder
    let bolt = CGMutablePath()
    let cx = bodyRect.midX
    let cy = bodyRect.midY
    let bw = bodyRect.width * 0.16
    let bh = bodyRect.height * 0.52
    bolt.move(to: CGPoint(x: cx + bw * 0.15, y: cy + bh * 0.52))
    bolt.addLine(to: CGPoint(x: cx - bw * 0.72, y: cy - bh * 0.04))
    bolt.addLine(to: CGPoint(x: cx - bw * 0.02, y: cy - bh * 0.04))
    bolt.addLine(to: CGPoint(x: cx - bw * 0.18, y: cy - bh * 0.52))
    bolt.addLine(to: CGPoint(x: cx + bw * 0.72, y: cy + bh * 0.06))
    bolt.addLine(to: CGPoint(x: cx + bw * 0.02, y: cy + bh * 0.06))
    bolt.closeSubpath()
    ctx.addPath(bolt)
    ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.44, blue: 0.90, alpha: 1.0).cgColor)
    ctx.fillPath()

    // Subtle specular rim stroke
    ctx.addPath(squircle)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.32).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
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

for (name, px) in specs {
    if let data = renderIcon(size: px) {
        try data.write(to: iconsetURL.appendingPathComponent(name))
    }
}
print("Generated iconset at \(iconsetURL.path)")
