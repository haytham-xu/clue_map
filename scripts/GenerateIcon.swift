import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: GenerateIcon.swift <iconset directory>\n".utf8))
    exit(64)
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

func png(size: Int) -> Data {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    let scale = CGFloat(size) / 1024
    NSGraphicsContext.current?.imageInterpolation = .high
    let transform = NSAffineTransform(); transform.scale(by: scale); transform.concat()
    let background = NSBezierPath(roundedRect: NSRect(x: 76, y: 76, width: 872, height: 872), xRadius: 190, yRadius: 190)
    NSColor(srgbRed: 0.955, green: 0.94, blue: 0.90, alpha: 1).setFill(); background.fill()
    NSColor(srgbRed: 0.72, green: 0.31, blue: 0.27, alpha: 1).setStroke()
    let centers = [NSPoint(x: 320, y: 670), NSPoint(x: 695, y: 610), NSPoint(x: 445, y: 330)]
    let path = NSBezierPath(); path.move(to: centers[0]); path.line(to: centers[1]); path.line(to: centers[2]); path.close()
    path.lineWidth = 16; path.lineJoinStyle = .round; path.stroke()
    for (index, center) in centers.enumerated() {
        let width: CGFloat = index == 1 ? 218 : 242
        let rect = NSRect(x: center.x - width / 2, y: center.y - 90, width: width, height: 180)
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.15); shadow.shadowBlurRadius = 18; shadow.shadowOffset = NSSize(width: 0, height: -8)
        NSGraphicsContext.saveGraphicsState(); shadow.set()
        NSColor.white.setFill(); NSBezierPath(roundedRect: rect, xRadius: 26, yRadius: 26).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.10).setStroke(); NSBezierPath(roundedRect: rect, xRadius: 26, yRadius: 26).stroke()
        let dot = NSBezierPath(ovalIn: NSRect(x: rect.minX + 26, y: rect.maxY - 44, width: 12, height: 12))
        NSColor(srgbRed: 0.72, green: 0.31, blue: 0.27, alpha: 1).setFill(); dot.fill()
        NSColor(srgbRed: 0.78, green: 0.78, blue: 0.76, alpha: 1).setFill()
        for row in 0..<3 {
            NSBezierPath(roundedRect: NSRect(x: rect.minX + 26, y: rect.maxY - 76 - CGFloat(row) * 28, width: width - 52 - CGFloat(row) * 16, height: 8), xRadius: 4, yRadius: 4).fill()
        }
    }
    image.unlockFocus()
    let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
    return bitmap.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
    try png(size: size).write(to: directory.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(size: size * 2).write(to: directory.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
