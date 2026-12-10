#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: CommandLine.arguments[1])

func renderIcon(pixels: Int) -> CGImage {
    let rep = NSBitmapImageRep(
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
    )!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx

    let cg = ctx.cgContext
    let s = CGFloat(pixels)
    cg.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // macOS Big Sur+ squircle proportions (~80% canvas)
    let pad = s * 0.095
    let box = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let corner = box.width * 0.225
    let squircle = CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Subtle drop shadow
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.04, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    cg.addPath(squircle)
    cg.setFillColor(NSColor(srgbRed: 0.06, green: 0.09, blue: 0.18, alpha: 1.0).cgColor)
    cg.fillPath()
    cg.restoreGState()

    // Background deep midnight-to-indigo gradient
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()
    let bgGrad = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            NSColor(srgbRed: 0.05, green: 0.08, blue: 0.16, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0.09, green: 0.15, blue: 0.30, alpha: 1.0).cgColor,
            NSColor(srgbRed: 0.06, green: 0.11, blue: 0.22, alpha: 1.0).cgColor
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    cg.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: box.minX, y: box.maxY),
        end: CGPoint(x: box.maxX, y: box.minY),
        options: []
    )

    // Subtle radial glow in center
    let glowGrad = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            NSColor(srgbRed: 0.10, green: 0.45, blue: 0.85, alpha: 0.26).cgColor,
            NSColor(srgbRed: 0.10, green: 0.45, blue: 0.85, alpha: 0.0).cgColor
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    let center = CGPoint(x: box.midX, y: box.midY)
    cg.drawRadialGradient(glowGrad, startCenter: center, startRadius: 0, endCenter: center, endRadius: box.width * 0.55, options: [])

    // Subtle horizontal grid lines
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.08).cgColor)
    cg.setLineWidth(max(1.0, s * 0.005))
    for f in [0.34, 0.50, 0.66] {
        let y = box.minY + box.height * CGFloat(f)
        cg.move(to: CGPoint(x: box.minX + box.width * 0.10, y: y))
        cg.addLine(to: CGPoint(x: box.maxX - box.width * 0.10, y: y))
    }
    cg.strokePath()

    // Upper pulse waveform (Upload Pink)
    let upPath = CGMutablePath()
    let upPts: [(CGFloat, CGFloat)] = [
        (0.14, 0.54), (0.28, 0.54), (0.37, 0.64), (0.45, 0.44),
        (0.55, 0.76), (0.64, 0.48), (0.73, 0.61), (0.86, 0.54)
    ]
    for (idx, p) in upPts.enumerated() {
        let pt = CGPoint(x: box.minX + box.width * p.0, y: box.minY + box.height * p.1)
        if idx == 0 { upPath.move(to: pt) } else { upPath.addLine(to: pt) }
    }
    cg.saveGState()
    cg.setShadow(offset: .zero, blur: s * 0.035, color: NSColor(srgbRed: 1.0, green: 0.14, blue: 0.42, alpha: 0.75).cgColor)
    cg.addPath(upPath)
    cg.setStrokeColor(NSColor(srgbRed: 1.0, green: 0.18, blue: 0.45, alpha: 1.0).cgColor)
    cg.setLineWidth(max(1.5, s * 0.042))
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.strokePath()
    cg.restoreGState()

    // Lower pulse waveform (Download Mint/Green)
    let dnPath = CGMutablePath()
    let dnPts: [(CGFloat, CGFloat)] = [
        (0.14, 0.42), (0.26, 0.42), (0.36, 0.28), (0.46, 0.52),
        (0.56, 0.24), (0.66, 0.48), (0.75, 0.36), (0.86, 0.42)
    ]
    for (idx, p) in dnPts.enumerated() {
        let pt = CGPoint(x: box.minX + box.width * p.0, y: box.minY + box.height * p.1)
        if idx == 0 { dnPath.move(to: pt) } else { dnPath.addLine(to: pt) }
    }
    cg.saveGState()
    cg.setShadow(offset: .zero, blur: s * 0.035, color: NSColor(srgbRed: 0.0, green: 0.88, blue: 0.48, alpha: 0.75).cgColor)
    cg.addPath(dnPath)
    cg.setStrokeColor(NSColor(srgbRed: 0.10, green: 0.90, blue: 0.50, alpha: 1.0).cgColor)
    cg.setLineWidth(max(1.5, s * 0.042))
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.strokePath()
    cg.restoreGState()

    // Crisp inner glass rim
    cg.addPath(squircle)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
    cg.setLineWidth(max(1.0, s * 0.012))
    cg.strokePath()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

func encodeImage(_ cgImage: CGImage, uti: String, quality: CGFloat? = nil) -> Data {
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, uti as CFString, 1, nil) else {
        fatalError("Failed to create CGImageDestination for \(uti)")
    }
    var opts: [CFString: Any] = [:]
    if let quality {
        opts[kCGImageDestinationLossyCompressionQuality] = quality
    }
    CGImageDestinationAddImage(dest, cgImage, opts.isEmpty ? nil : opts as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to finalize CGImageDestination for \(uti)")
    }
    return out as Data
}

func encodeBestCompact(_ cgImage: CGImage, allowJP2: Bool) -> Data {
    let png = encodeImage(cgImage, uti: "public.png")
    guard allowJP2 else { return png }
    let jp2 = encodeImage(cgImage, uti: "public.jpeg-2000", quality: 0.65)
    return jp2.count < png.count ? jp2 : png
}

let png16 = encodeBestCompact(renderIcon(pixels: 16), allowJP2: false)
let png32 = encodeBestCompact(renderIcon(pixels: 32), allowJP2: false)
let png64 = encodeBestCompact(renderIcon(pixels: 64), allowJP2: false)
let img128 = encodeBestCompact(renderIcon(pixels: 128), allowJP2: true)
let img256 = encodeBestCompact(renderIcon(pixels: 256), allowJP2: true)
let img512 = encodeBestCompact(renderIcon(pixels: 512), allowJP2: true)

let chunks: [(String, Data)] = [
    ("icp4", png16),
    ("icp5", png32),
    ("ic11", png32),
    ("ic12", png64),
    ("ic07", img128),
    ("ic08", img256),
    ("ic09", img512)
]

var body = Data()
for (tag, payload) in chunks {
    precondition(tag.utf8.count == 4)
    body.append(contentsOf: tag.utf8)
    var chunkLen = UInt32(8 + payload.count).bigEndian
    withUnsafeBytes(of: &chunkLen) { body.append(contentsOf: $0) }
    body.append(payload)
}

var icnsData = Data("icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
withUnsafeBytes(of: &totalLen) { icnsData.append(contentsOf: $0) }
icnsData.append(body)

try FileManager.default.createDirectory(
    at: outputICNS.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
try icnsData.write(to: outputICNS, options: .atomic)
