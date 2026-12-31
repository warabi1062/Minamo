#!/usr/bin/env swift
// Creates App/AppIcon.icns from Design/AppIcon.svg. Run it at the root of the repository after changing the SVG.
//
//   swift Scripts/make-icon.swift

import SwiftUI

let source = "Design/AppIcon.svg", output = "App/AppIcon.icns"
guard let artwork = NSImage(contentsOfFile: source) else { fatalError("Could not read \(source)") }

let iconset = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }

/// The macOS icon shape: a white rounded square of 824 out of 1024, with room for the shadow around it.
func render(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        .retagging(with: .sRGB)!
    let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = graphics
    graphics.imageInterpolation = .high
    let context = graphics.cgContext
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)

    let frame = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tile = RoundedRectangle(cornerRadius: 185, style: .continuous).path(in: frame).cgPath
    context.saveGState()
    // Shadow sizes ignore the scale, so multiply them here
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 20 * scale, color: CGColor(gray: 0, alpha: 0.3))
    context.setFillColor(.white)
    context.addPath(tile)
    context.fillPath()
    context.restoreGState()
    artwork.draw(in: frame)
    graphics.flushGraphics()
    return bitmap.representation(using: .png, properties: [:])!
}

// Adding images of 32 or less makes macOS 27 draw a gray frame around small icons. Without them, it scales down the larger ones nicely
for size in [128, 256, 512] {
    try render(pixels: size).write(to: iconset.appending(path: "icon_\(size)x\(size).png"))
    try render(pixels: size * 2).write(to: iconset.appending(path: "icon_\(size)x\(size)@2x.png"))
}

let iconutil = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", "-o", output, iconset.path])
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("Could not create \(output)") }
