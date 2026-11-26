// Draws an app icon: an SF Symbol in white on a rounded square of the accent color, at every
// size an `.iconset` needs. Used by scripts/package-macos.sh.
//
//   swift scripts/make-icon.swift <symbol> <output.iconset>

import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <symbol> <output.iconset>\n".utf8))
    exit(1)
}
let symbol = arguments[1]
let output = URL(fileURLWithPath: arguments[2])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

/// The accent color token's light value, `--spar-color-accent`.
let accent = NSColor(srgbRed: 0x25 / 255, green: 0x63 / 255, blue: 0xEB / 255, alpha: 1)
let deeper = NSColor(srgbRed: 0x1E / 255, green: 0x40 / 255, blue: 0xAF / 255, alpha: 1)

func draw(pixels: Int) throws -> Data {
    guard
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { throw CocoaError(.featureUnsupported) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let size = CGFloat(pixels)
    // The macOS icon grid: the shape is 824 of 1024, centered, with a 185.4 corner radius.
    let inset = size * 100 / 1024
    let shape = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let path = NSBezierPath(
        roundedRect: shape, xRadius: size * 185.4 / 1024, yRadius: size * 185.4 / 1024)
    NSGradient(starting: accent, ending: deeper)?.draw(in: path, angle: -90)
    let configuration = NSImage.SymbolConfiguration(pointSize: size * 0.42, weight: .medium)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration)
    {
        let fitted = image.size
        image.draw(
            in: NSRect(
                x: (size - fitted.width) / 2, y: (size - fitted.height) / 2, width: fitted.width,
                height: fitted.height))
    }
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.featureUnsupported)
    }
    return png
}

for points in [16, 32, 128, 256, 512] {
    try draw(pixels: points).write(
        to: output.appendingPathComponent("icon_\(points)x\(points).png"))
    try draw(pixels: points * 2).write(
        to: output.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
