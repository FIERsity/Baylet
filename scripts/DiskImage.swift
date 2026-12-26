// Draw the installer at both Finder display scales. Its icons are actual
// Finder items placed by dmg-settings.py, not part of this background.
import AppKit

private let width: CGFloat = 560, height: CGFloat = 336
private func tint(_ rgb: Int, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

private func title(_ value: String, y: CGFloat, size: CGFloat, ink: Int, weight: NSFont.Weight) {
    let text = NSAttributedString(string: value, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: tint(ink)
    ])
    let rect = text.size()
    text.draw(at: NSPoint(x: (width - rect.width)/2, y: height - y - rect.height/2))
}

private func artwork(at scale: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width) * scale,
        pixelsHigh: Int(height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))

    let bounds = NSRect(x: 0, y: 0, width: width, height: height)
    NSGradient(colors: [tint(0xc6e1ff), tint(0xedf6ff), tint(0xf8fbff)])!.draw(in: bounds, angle: 78)
    for i in 0..<3 {
        let d = CGFloat(i)
        let wave = NSBezierPath()
        wave.move(to: .zero)
        wave.line(to: .init(x: 0, y: 51 - 17*d))
        wave.curve(to: .init(x: width, y: 65 - 18*d),
                   controlPoint1: .init(x: 216, y: 105 - 67*d),
                   controlPoint2: .init(x: 300, y: -44 + 69*d))
        wave.line(to: .init(x: width, y: 0))
        wave.close()
        NSGradient(starting: tint(0x76a8fa, alpha: 0.32 - 0.05*d),
                   ending: tint(0x87dedf, alpha: 0.22))!.draw(in: wave, angle: 4)
        tint(0xffffff, alpha: 0.63).setStroke()
        wave.lineWidth = 0.75
        wave.stroke()
    }
    title("Baylet", y: 46, size: 28, ink: 0x152d4d, weight: .semibold)
    title("拖到「应用程序」即可安装", y: 79, size: 14, ink: 0x39516f, weight: .regular)
    let arrow = NSBezierPath()
    arrow.move(to: .init(x: 256, y: height - 172))
    arrow.line(to: .init(x: 304, y: height - 172))
    arrow.move(to: .init(x: 289, y: height - 157))
    arrow.line(to: .init(x: 304, y: height - 172))
    arrow.line(to: .init(x: 289, y: height - 187))
    arrow.lineWidth = 4
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    tint(0x44678e, alpha: 0.70).setStroke()
    arrow.stroke()
    return bitmap.representation(using: .png, properties: [:])!
}

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for n in [1, 2] {
    let file = n == 1 ? "Background.png" : "Background@2x.png"
    try artwork(at: n).write(to: destination.appendingPathComponent(file))
}
