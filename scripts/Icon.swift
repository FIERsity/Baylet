// Render Baylet's original icon at each Finder scale. All coordinates use a 1024 pt canvas.
import AppKit

func color(_ hex: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255)/255, green: CGFloat((hex >> 8) & 255)/255,
            blue: CGFloat(hex & 255)/255, alpha: a)
}
func fill(_ path: NSBezierPath, _ colors: [NSColor], angle: CGFloat = 90) {
    NSGradient(colors: colors)!.draw(in: path, angle: angle)
}
func stroke(_ path: NSBezierPath, _ width: CGFloat, _ ink: NSColor) {
    ink.setStroke()
    path.lineWidth = width
    path.stroke()
}
func shadow(_ path: NSBezierPath, _ ink: NSColor, _ blur: CGFloat, _ offset: CGFloat) {
    NSGraphicsContext.saveGraphicsState()
    let shade = NSShadow()
    shade.shadowColor = ink
    shade.shadowBlurRadius = blur
    shade.shadowOffset = NSSize(width: 0, height: offset)
    shade.set()
    color(0x468cd1).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
}
func draw(_ pixels: Int) throws -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let graphics = NSGraphicsContext(bitmapImageRep: rep)!
    let k = CGFloat(pixels)/1024
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphics
    let context = graphics.cgContext
    context.scaleBy(x: k, y: k)
    let base = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 192, yRadius: 192)
    shadow(base, color(0x072d6d, 0.32), 24*k, -12*k)
    base.addClip()
    fill(base, [color(0x133897), color(0x1680e2), color(0x61dbfa), color(0xcfedff)], angle: 70)
    let wave = NSBezierPath()
    wave.move(to: .init(x: 30, y: 530))
    wave.curve(to: .init(x: 980, y: 656), controlPoint1: .init(x: 455, y: 155), controlPoint2: .init(x: 731, y: 720))
    wave.line(to: .init(x: 980, y: 40))
    wave.line(to: .init(x: 30, y: 40))
    wave.close()
    fill(wave, [color(0x242a92), color(0x1647da), color(0x69b2fe)], angle: 130)
    stroke(wave, 3, color(0xffffff, 0.28))
    stroke(base, 11, color(0xffffff, 0.25))

    let orb = NSBezierPath(ovalIn: NSRect(x: 191, y: 191, width: 642, height: 642))
    shadow(orb, color(0x102387, 0.48), 35*k, -23*k)
    fill(orb, [color(0xa4fff8), color(0x28bdfd), color(0x0671e6), color(0x91e6ff)], angle: 104)
    stroke(orb, 11, color(0xf0faff, 0.82))
    NSGraphicsContext.saveGraphicsState()
    orb.addClip()
    NSGradient(starting: color(0xffffff,0.02), ending: color(0x0750bb,0.55))!
        .draw(fromCenter: .init(x: 486, y: 536), radius: 245, toCenter: .init(x: 512, y: 512), radius: 329, options: [])
    NSGraphicsContext.restoreGraphicsState()
    let glint = NSBezierPath()
    glint.appendArc(withCenter: .init(x: 512,y: 512), radius: 306, startAngle: 95, endAngle: 142)
    glint.lineCapStyle = .round
    stroke(glint, 11, color(0xffffff,0.85))
    let lower = NSBezierPath()
    lower.appendArc(withCenter: .init(x: 512,y: 512), radius: 306, startAngle: 278, endAngle: 310)
    lower.lineCapStyle = .round
    stroke(lower, 10, color(0xdfffff,0.85))

    for back in [true, false] {
        NSGraphicsContext.saveGraphicsState()
        context.translateBy(x: back ? 562 : 467, y: back ? 548 : 488)
        context.rotate(by: (back ? -13 : 10) * .pi/180)
        let card = NSBezierPath(roundedRect: NSRect(x: -124,y: -150,width: 248,height: 300), xRadius: 40,yRadius: 40)
        shadow(card, color(0x0c3f9b, 0.36), 20*k, -10*k)
        fill(card, back ? [color(0x67a6ff), color(0xa7efff)] : [color(0xc9e9ff), color(0xffffff)], angle: 75)
        stroke(card, 5, color(0xffffff,0.94))
        if !back && pixels >= 64 {
            for i in 0..<2 {
                let line = NSBezierPath(roundedRect: NSRect(x: -76, y: 52-i*44,
                    width: i == 0 ? 148 : 90, height: 16), xRadius: 8, yRadius: 8)
                color(0x4b9be6, 0.7).setFill()
                line.fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    return rep.representation(using: .png, properties: [:])!
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16,32,128,256,512] {
    for scale in 1...2 {
        let file = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
        try draw(size * scale).write(to: output.appendingPathComponent(file))
    }
}
