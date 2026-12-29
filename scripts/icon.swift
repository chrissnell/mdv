// Draws the app icon: swift scripts/icon.swift OUTPUT.iconset
import AppKit

let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let u = CGFloat(px) / 1024
    let tile = NSBezierPath(roundedRect: NSRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u), xRadius: 186 * u, yRadius: 186 * u)
    NSGradient(starting: NSColor(srgbRed: 0.17, green: 0.18, blue: 0.22, alpha: 1),
               ending: NSColor(srgbRed: 0.09, green: 0.09, blue: 0.12, alpha: 1))!.draw(in: tile, angle: -90)
    // A heading mark, then lines of text.
    let hash = NSAttributedString(string: "#", attributes: [
        .font: NSFont.systemFont(ofSize: 430 * u, weight: .bold), .foregroundColor: NSColor(srgbRed: 0.42, green: 0.70, blue: 1, alpha: 1)])
    hash.draw(at: NSPoint(x: 205 * u, y: 408 * u))
    func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ alpha: CGFloat) {
        NSColor(white: 1, alpha: alpha).setFill()
        NSBezierPath(roundedRect: NSRect(x: x * u, y: y * u, width: w * u, height: 52 * u), xRadius: 26 * u, yRadius: 26 * u).fill()
    }
    bar(530, 650, 270, 0.95)
    bar(225, 370, 575, 0.55)
    bar(225, 260, 400, 0.55)
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size)@2x.png"))
}
