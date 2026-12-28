#!/usr/bin/env swift
// Generate Matry's macOS AppIcon.icns from the rounded-"M" Matry brand face.
// Usage: swift app/scripts/make_icon.swift [output.icns]
import AppKit
import CoreGraphics
import Foundation

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "app/Resources/AppIcon.icns"

func color(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    CGColor(
        colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255.0,
            CGFloat((hex >> 8) & 0xFF) / 255.0,
            CGFloat(hex & 0xFF) / 255.0,
            alpha,
        ]
    )!
}

func drawIcon(size px: Int) -> NSBitmapImageRep {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!

    // Top-left origin.
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: 1, y: -1)

    // Standard macOS icon inset (~9.7% margin).
    let inset = s * (100.0 / 1024.0)
    let box = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = box.width * 0.225
    let squircle = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Outer elevation shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.032, color: color(0x000000, alpha: 0.28))
    ctx.addPath(squircle)
    ctx.setFillColor(color(0x1453D6))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle.
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Vibrant macOS 27 blue-sky glass gradient backdrop.
    let bgGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(0x3B9EFF), color(0x0A74F5), color(0x174CC4)] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: box.midX, y: box.minY),
        end: CGPoint(x: box.midX, y: box.maxY),
        options: []
    )

    // Soft top radial sheen.
    let glowGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(0xFFFFFF, alpha: 0.34), color(0xFFFFFF, alpha: 0.0)] as CFArray,
        locations: [0.0, 1.0]
    )!
    let glowCenter = CGPoint(x: box.midX, y: box.minY + box.height * 0.14)
    ctx.drawRadialGradient(
        glowGrad,
        startCenter: glowCenter,
        startRadius: 0,
        endCenter: glowCenter,
        endRadius: box.width * 0.62,
        options: []
    )

    // Inner glass rim.
    ctx.addPath(squircle)
    ctx.setStrokeColor(color(0xFFFFFF, alpha: 0.35))
    ctx.setLineWidth(max(1.0, s * 0.010))
    ctx.strokePath()

    // Iconic rounded-"M" Matry face geometry (matches MatryFaceView!).
    let cx = box.midX
    let cy = box.midY + box.height * 0.02
    let u = box.width / 32.0
    let w: CGFloat = 11.2 * u
    let topY = cy - 9.2 * u
    let valleyY = cy - 5.4 * u
    let botY = cy + 9.2 * u

    let headPath = CGMutablePath()
    headPath.move(to: CGPoint(x: cx, y: valleyY))
    headPath.addCurve(
        to: CGPoint(x: cx + w, y: cy + 1.0 * u),
        control1: CGPoint(x: cx + 2.8 * u, y: topY - 1.6 * u),
        control2: CGPoint(x: cx + w, y: topY - 0.8 * u)
    )
    headPath.addCurve(
        to: CGPoint(x: cx, y: botY),
        control1: CGPoint(x: cx + w, y: botY - 0.8 * u),
        control2: CGPoint(x: cx + 5.8 * u, y: botY)
    )
    headPath.addCurve(
        to: CGPoint(x: cx - w, y: cy + 1.0 * u),
        control1: CGPoint(x: cx - 5.8 * u, y: botY),
        control2: CGPoint(x: cx - w, y: botY - 0.8 * u)
    )
    headPath.addCurve(
        to: CGPoint(x: cx, y: valleyY),
        control1: CGPoint(x: cx - w, y: topY - 0.8 * u),
        control2: CGPoint(x: cx - 2.8 * u, y: topY - 1.6 * u)
    )
    headPath.closeSubpath()

    // Soft shadow behind the white "M" face.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.020), blur: s * 0.045, color: color(0x06266A, alpha: 0.36))
    ctx.addPath(headPath)
    ctx.setFillColor(color(0xFFFFFF))
    ctx.fillPath()
    ctx.restoreGState()

    // Pearl-white -> soft sky-slate gradient fill on the "M" face.
    ctx.saveGState()
    ctx.addPath(headPath)
    ctx.clip()
    let faceGrad = CGGradient(
        colorsSpace: cs,
        colors: [color(0xFFFFFF), color(0xE8F0FC)] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(
        faceGrad,
        start: CGPoint(x: cx, y: topY - 2 * u),
        end: CGPoint(x: cx, y: botY),
        options: []
    )
    ctx.restoreGState()

    // Crisp slate-navy eyes.
    let ink = color(0x1C2438)
    let eyeSpacing = 4.4 * u
    let eyeY = cy + 0.5 * u
    let ew = 3.7 * u
    let eh = 4.9 * u
    for side in [-1.0, 1.0] {
        let ex = cx + CGFloat(side) * eyeSpacing
        let er = CGRect(x: ex - ew / 2, y: eyeY - eh / 2, width: ew, height: eh)
        let ep = CGPath(roundedRect: er, cornerWidth: ew / 2, cornerHeight: ew / 2, transform: nil)
        ctx.addPath(ep)
        ctx.setFillColor(ink)
        ctx.fillPath()

        // Crisp catchlight sparkle dot.
        let cr = 0.80 * u
        ctx.setFillColor(color(0xFFFFFF, alpha: 0.96))
        ctx.fillEllipse(in: CGRect(x: er.minX + 0.55 * u, y: er.minY + 0.65 * u, width: cr * 2, height: cr * 2))
    }

    // Minimal friendly smile arc.
    let mx = cx
    let my = cy + 4.4 * u
    let sw = 2.4 * u
    let sd = 1.65 * u
    ctx.move(to: CGPoint(x: mx - sw, y: my - 0.25 * u))
    ctx.addQuadCurve(to: CGPoint(x: mx + sw, y: my - 0.25 * u), control: CGPoint(x: mx, y: my + sd))
    ctx.setStrokeColor(color(0x1C2438, alpha: 0.86))
    ctx.setLineWidth(max(1.0, 1.35 * u))
    ctx.setLineCap(.round)
    ctx.strokePath()

    ctx.restoreGState()  // unclip squircle
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let fm = FileManager.default
let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Freefall-\(ProcessInfo.processInfo.processIdentifier).iconset")
try? fm.removeItem(at: tmpDir)
try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)

// iconset names: icon_<pt>x<pt>.png and the 2x variant with an "@2x" suffix.
let specs: [(String, Int)] = [16, 32, 128, 256, 512].flatMap { pt in
    [1, 2].map { scale in ("icon_\(pt)x\(pt)\(scale == 2 ? "@" + "2x" : "").png", pt * scale) }
}

for (name, px) in specs {
    let rep = drawIcon(size: px)
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: tmpDir.appendingPathComponent(name))
}

let outURL = URL(fileURLWithPath: outPath)
try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpDir.path, "-o", outURL.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}

// Keep a 512px preview copy only if FREEFALL_ICON_PREVIEW is set.
if let preview = ProcessInfo.processInfo.environment["FREEFALL_ICON_PREVIEW"], !preview.isEmpty {
    try? fm.removeItem(atPath: preview)
    try fm.copyItem(at: tmpDir.appendingPathComponent("icon_512x512.png"), to: URL(fileURLWithPath: preview))
}

try? fm.removeItem(at: tmpDir)
print("wrote \(outURL.path)")
