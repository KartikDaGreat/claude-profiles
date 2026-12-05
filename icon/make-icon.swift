// Renders AppIcon.icns: two overlapping profiles on a warm clay squircle.
// Run: swift icon/make-icon.swift icon   (needs iconutil, part of macOS)
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// Person silhouette: round head + rounded shoulders, centered at (cx, cy) with height h.
func personPath(cx: CGFloat, cy: CGFloat, h: CGFloat, bottom: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let headR = h * 0.22
    let headCY = cy + h * 0.24
    p.addEllipse(in: CGRect(x: cx - headR, y: headCY - headR, width: headR * 2, height: headR * 2))
    let bodyW = h * 0.78
    let bodyTop = cy - h * 0.04
    let bodyH = bodyTop - bottom
    let body = CGRect(x: cx - bodyW / 2, y: bodyTop - bodyH, width: bodyW, height: bodyH)
    let r = bodyW * 0.42
    // Rounded top corners, flat bottom.
    p.move(to: CGPoint(x: body.minX, y: body.minY))
    p.addLine(to: CGPoint(x: body.minX, y: body.maxY - r))
    p.addArc(tangent1End: CGPoint(x: body.minX, y: body.maxY), tangent2End: CGPoint(x: body.midX, y: body.maxY), radius: r)
    p.addArc(tangent1End: CGPoint(x: body.maxX, y: body.maxY), tangent2End: CGPoint(x: body.maxX, y: body.minY), radius: r)
    p.addLine(to: CGPoint(x: body.maxX, y: body.minY))
    p.closeSubpath()
    return p
}

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s / 1024, y: s / 1024)

    // macOS icon grid: 824pt body inside a 1024 canvas, continuous-corner squircle.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow under the tile.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.28))
    ctx.addPath(squircle); ctx.setFillColor(color(0xC8603F)); ctx.fillPath()
    ctx.restoreGState()

    // Warm clay gradient.
    ctx.saveGState()
    ctx.addPath(squircle); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                          colors: [color(0xE8956F), color(0xD4704C), color(0xB2532F)] as CFArray,
                          locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Soft top highlight.
    let hl = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                        colors: [color(0xFFFFFF, 0.18), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(hl, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])

    // Both profiles sit on one baseline, cut cleanly there.
    let baseline: CGFloat = 250
    ctx.clip(to: CGRect(x: 0, y: baseline, width: 1024, height: 1024))

    // Back profile (cream, behind, up-left).
    let back = personPath(cx: 425, cy: 590, h: 440, bottom: baseline - 40)
    ctx.addPath(back); ctx.setFillColor(color(0xFBE3D3, 0.78)); ctx.fillPath()

    // Front profile (white, down-right), with a clay outline so the two read as separate.
    let front = personPath(cx: 605, cy: 500, h: 440, bottom: baseline - 40)
    ctx.addPath(front); ctx.setStrokeColor(color(0xCC6542)); ctx.setLineWidth(34); ctx.strokePath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: color(0x6B2A12, 0.30))
    ctx.addPath(front); ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()
    ctx.restoreGState()
    ctx.restoreGState()

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: outDir).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(size: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(size: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! render(size: 1024).write(to: URL(fileURLWithPath: outDir).appendingPathComponent("AppIcon-1024.png"))

let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", URL(fileURLWithPath: outDir).appendingPathComponent("AppIcon.icns").path]
try! task.run(); task.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(task.terminationStatus == 0 ? "Wrote \(outDir)/AppIcon.icns" : "iconutil failed")
