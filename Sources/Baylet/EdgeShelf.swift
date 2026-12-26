import AppKit
import ShelfCore

private final class Grip: DropSurface {
    var hover: ((Bool) -> Void)?
    var click: (() -> Void)?
    var options: ((NSView) -> Void)?
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        tracking = next
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { bounds.contains(point) ? self : nil }
    override func mouseEntered(with event: NSEvent) { hover?(true) }
    override func mouseExited(with event: NSEvent) { hover?(false) }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { options?(self) } else { click?() }
    }
    override func rightMouseDown(with event: NSEvent) { options?(self) }
    override func accessibilityPerformPress() -> Bool { click?(); return true }
}

/// A very thin highlight keeps the clear glass legible on a nearly flat desktop.
/// AppKit still owns the material, refraction, and accessibility fallbacks.
private final class OrbContent: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 4,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
              !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let face = NSBezierPath(ovalIn: bounds)
        face.addClip()
        let r = bounds.width / 2
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let soft = NSColor.white.withAlphaComponent(0)
        let rim = NSGradient(colors: [soft, soft, .white.withAlphaComponent(0.17)],
                             atLocations: [0, 0.84, 1], colorSpace: .deviceRGB)
        rim?.draw(fromCenter: center, radius: 0, toCenter: center, radius: r, options: [])
        let start = NSPoint(x: center.x - r*0.47, y: center.y - r*0.88)
        NSGradient(starting: .white.withAlphaComponent(0.32), ending: soft)?
            .draw(fromCenter: start, radius: 0, toCenter: start, radius: r*0.62, options: [])
        let ring = NSBezierPath(ovalIn: bounds)
        ring.append(NSBezierPath(ovalIn: bounds.insetBy(dx: 1.1, dy: 1.1)))
        ring.windingRule = .evenOdd
        NSGradient(colors: [0.74, 0.26, 0.12, 0.46].map { NSColor.white.withAlphaComponent($0) })?
            .draw(in: ring, angle: 62)
    }
}

/// The registered destination stays alive as the small edge band becomes a drop target.
@MainActor
final class EdgeShelf {
    let panel = FloatingPanel()
    let screen: NSScreen
    let edge: Edge
    let band: NSRect
    let bands: [NSRect]
    private let surface = Grip(frame: .zero)
    private let glass = NSGlassEffectView()
    private let inside = OrbContent()
    private let number = caption("", size: 13, weight: .semibold)
    private let hint = NSGlassEffectView()
    private var entries: [Entry] = []
    private var activeBand: NSRect?
    private var armed: Bool { activeBand != nil }
    private var hovering = false
    private(set) var receiving = false
    private let restingY: CGFloat
    private var hidden = false
    var anchor: CGFloat { restingY }
    var clicked: (() -> Void)?
    var options: ((NSView) -> Void)?
    var received: (([URL]) -> Bool)?

    /// Prefer the display containing the pointer, then the closest available grip.
    /// A display boxed in by neighbors may have no exposed side of its own.
    static func nearest(in sides: [EdgeShelf], to location: NSPoint) -> EdgeShelf? {
        let local = sides.filter { $0.screen.frame.contains(location) }
        func distance(_ side: EdgeShelf) -> CGFloat {
            let x = side.edge == .left ? side.band.minX : side.band.maxX
            return hypot(location.x - x, location.y - side.anchor)
        }
        return (local.isEmpty ? sides : local).min { distance($0) < distance($1) }
    }

    init(screen: NSScreen, edge: Edge, band: NSRect, additional: [NSRect] = [], height: GripHeight = .lower) {
        self.screen = screen
        self.edge = edge
        self.band = band
        bands = [band] + additional
        restingY = height.anchor(in: band)
        panel.level = .statusBar
        panel.contentView = surface
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.001).cgColor
        surface.addSubview(glass)
        glass.style = .clear
        glass.contentView = inside
        number.alignment = .center
        number.textColor = .white
        number.shadow = textShadow()
        surface.addSubview(number)
        let label = caption("松开以暂存", size: 12, weight: .medium)
        label.frame = NSRect(x: 4, y: 3, width: 78, height: 18)
        label.alignment = .center
        hint.appearance = NSAppearance(named: .darkAqua)
        hint.style = .regular
        hint.tintColor = NSColor(calibratedWhite: 0.05, alpha: 0.66)
        hint.cornerRadius = 12
        let hintBody = FlippedView()
        hint.contentView = hintBody
        hintBody.wantsLayer = true
        hintBody.layer?.cornerRadius = 12
        hintBody.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.40).cgColor
        label.textColor = .white
        hintBody.addSubview(label)
        surface.addSubview(hint)
        surface.setAccessibilityElement(true)
        surface.setAccessibilityRole(.button)
        surface.click = { [weak self] in
            guard let self, !self.armed, !self.receiving else { return }
            self.clicked?()
        }
        surface.options = { [weak self] view in
            guard let self, !self.armed, !self.receiving else { return }
            self.options?(view)
        }
        surface.hover = { [weak self] in self?.hover($0) }
        surface.enter = { [weak self] in self?.presentBall(at: $0.y) }
        surface.leave = { [weak self] in self?.endDrop() }
        surface.receive = { [weak self] urls in
            guard let self else { return false }
            let ok = self.received?(urls) ?? false
            self.disarm()
            return ok
        }
    }

    private func textShadow() -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.7)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = .zero
        return shadow
    }

    func update(_ items: [Entry], hidden: Bool) {
        self.hidden = hidden
        entries = items
        number.stringValue = items.count > 99 ? "99+" : String(items.count)
        let side = edge == .left ? "左侧" : "右侧"
        surface.setAccessibilityLabel("打开\(side)暂存区，\(items.count) 项")
        if hidden {
            receiving = false
            activeBand = nil
            surface.resetDrag()
        }
        if !receiving { layoutRest(hovered: false) }
    }

    func arm(in area: NSRect? = nil) {
        let next = area ?? band
        guard activeBand != next, !receiving, !hidden else { return }
        activeBand = next
        layoutRest(hovered: false)
    }

    func disarm() {
        guard armed || receiving else { return }
        activeBand = nil
        receiving = false
        surface.resetDrag()
        layoutRest(hovered: false)
    }

    private func hover(_ inside: Bool) {
        guard !hidden, !armed, !receiving, !entries.isEmpty, inside != hovering else { return }
        layoutRest(hovered: inside)
    }

    private func layoutRest(hovered: Bool) {
        hovering = hovered
        glass.layer?.removeAnimation(forKey: "edge")
        inside.subviews.forEach { $0.removeFromSuperview() }
        hint.isHidden = true
        number.isHidden = !hovered
        glass.isHidden = entries.isEmpty || (activeBand.map { !$0.contains(NSPoint(x: $0.midX, y: restingY)) } ?? false)
        if hidden || (entries.isEmpty && !armed) {
            panel.orderOut(nil)
            return
        }
        let w: CGFloat = hovered ? 34 : 11
        let x = edge == .right ? band.maxX - w : band.minX
        let rect = activeBand ?? NSRect(x: x, y: restingY - 28, width: w, height: 56)
        panel.setFrame(rect, display: true)
        let diameter: CGFloat = 52
        let offset: CGFloat = hovered ? 34 : 10
        let origin = edge == .right ? rect.width - offset : offset - diameter
        let y = rect.maxY - restingY
        glass.cornerRadius = diameter / 2
        inside.needsDisplay = true
        glass.frame = NSRect(x: origin, y: y - diameter/2, width: diameter, height: diameter)
        number.frame = NSRect(x: edge == .right ? w - 30 : 0, y: y - 9, width: 30, height: 18)
        panel.orderFrontRegardless()
    }

    func presentBall(at y: CGFloat) {
        guard !hidden, !receiving else { return }
        receiving = true
        let rect = edge.bubble(in: screen.visibleFrame, band: activeBand ?? band, at: y)
        panel.setFrame(rect, display: true)
        panel.orderFrontRegardless()
        glass.isHidden = false
        number.isHidden = true
        glass.cornerRadius = 62
        inside.needsDisplay = true
        let frame = NSRect(x: edge == .right ? 16 : 10, y: 6, width: 124, height: 124)
        glass.frame = frame
        inside.subviews.forEach { $0.removeFromSuperview() }
        let urls = entries.prefix(3).compactMap { $0.resolve() }
        if urls.isEmpty {
            let mark = NSImageView(image: symbol("tray.and.arrow.down", "加入暂存区"))
            mark.symbolConfiguration = .init(pointSize: 35, weight: .medium)
            mark.frame = NSRect(x: 32, y: 32, width: 60, height: 60)
            inside.addSubview(mark)
        } else {
            for (i,url) in urls.enumerated().reversed() {
                let icon = FileIcon(url: url, side: 67)
                icon.frame.origin = NSPoint(x: 18 + i * 11, y: 36 - i * 9)
                icon.frameCenterRotation = CGFloat(6 - 10 * i)
                inside.addSubview(icon)
            }
        }
        hint.frame = NSRect(x: frame.midX - 43, y: 136, width: 86, height: 24)
        hint.isHidden = false
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // One short entrance. The hit target itself is full size throughout.
        glass.wantsLayer = true
        let reveal = CABasicAnimation(keyPath: "transform")
        let origin = CATransform3DMakeTranslation(edge == .right ? 36 : -36, 0, 0)
        reveal.fromValue = NSValue(caTransform3D: CATransform3DScale(origin, 0.74, 0.93, 1))
        reveal.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        reveal.duration = 0.17
        reveal.timingFunction = CAMediaTimingFunction(controlPoints: 0.19, 0.80, 0.38, 1)
        glass.layer?.add(reveal, forKey: "edge")
    }

    private func endDrop() {
        guard receiving else { return }
        receiving = false
        layoutRest(hovered: false)
    }
}
