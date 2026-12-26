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
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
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

/// The file receiver stays fixed for the whole drag. Its non-interactive
/// glass float can then follow the cursor without invalidating the session.
@MainActor
final class EdgeShelf {
    let panel = FloatingPanel()
    let bubblePanel = FloatingPanel()
    let screen: NSScreen
    let edge: Edge
    let band: NSRect
    let bands: [NSRect]
    let anchor: CGFloat
    private let surface = Grip(frame: .zero)
    private let grip = GlassFrame(radius: 24, circular: true)
    private let number = caption("", size: 13, weight: .semibold)
    private let arrow = NSImageView()
    private let float = FlippedView()
    private let gripMotion = Motion()
    private let bubbleMotion = Motion()
    private var count = 0
    private var activeBand: NSRect?
    private var armed: Bool { activeBand != nil }
    private var hovering = false
    private var confirmation: DispatchWorkItem?
    private(set) var receiving = false
    private(set) var expanded = false
    private var hidden = false
    var clicked: (() -> Void)?
    var options: ((NSView) -> Void)?
    var received: (([URL]) -> Bool)?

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
        anchor = height.anchor(in: band)
        panel.level = .statusBar
        panel.contentView = surface
        surface.wantsLayer = true
        surface.addSubview(grip)
        grip.material.style = .regular
        number.alignment = .center
        arrow.image = symbol(edge == .right ? "chevron.right" : "chevron.left", "收起暂存区")
        arrow.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        arrow.contentTintColor = .labelColor
        surface.addSubview(number)
        surface.addSubview(arrow)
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
        surface.move = { [weak self] in self?.follow($0) }
        surface.leave = { [weak self] in self?.endDrop() }
        surface.receive = { [weak self] urls in
            guard let self else { return false }
            let ok = self.received?(urls) ?? false
            self.disarm()
            if ok { self.confirmDrop() }
            return ok
        }
        prepareBubble()
    }

    private func prepareBubble() {
        bubblePanel.level = .statusBar
        bubblePanel.ignoresMouseEvents = true
        bubblePanel.contentView = float
        float.wantsLayer = true
        float.setAccessibilityElement(false)
        let ball = GlassFrame(radius: 59, circular: true)
        ball.frame = NSRect(x: edge == .right ? 19 : 13, y: 9, width: 118, height: 118)
        let face = OrbContent()
        ball.material.contentView = face
        // Resolve no bookmarks and request no thumbnails on drag entry. The
        // symbol describes the incoming operation, independent of the old shelf.
        let mark = NSImageView(image: symbol("tray.and.arrow.down.fill", "加入暂存区"))
        mark.symbolConfiguration = .init(pointSize: 38, weight: .medium)
        mark.contentTintColor = .secondaryLabelColor
        mark.frame = NSRect(x: 27, y: 27, width: 66, height: 66)
        face.addSubview(mark)
        float.addSubview(ball)
        let hint = GlassFrame(radius: 13)
        hint.frame = NSRect(x: ball.frame.midX - 45, y: 134, width: 90, height: 26)
        let label = caption("松开以暂存", size: 12, weight: .medium)
        label.frame = NSRect(x: 2, y: 5, width: 88, height: 18)
        label.alignment = .center
        let body = FlippedView()
        body.addSubview(label)
        hint.material.contentView = body
        float.addSubview(hint)
    }

    func update(_ items: [Entry], hidden: Bool, expanded: Bool = false) {
        let changed = self.expanded != expanded || self.hidden != hidden
        let countChanged = count != items.count
        self.hidden = hidden
        self.expanded = expanded
        if expanded {
            confirmation?.cancel()
            confirmation = nil
        }
        count = items.count
        number.stringValue = count > 99 ? "99+" : String(count)
        let side = edge == .left ? "左侧" : "右侧"
        let verb = expanded ? "收起" : "打开"
        surface.setAccessibilityLabel("\(verb)\(side)暂存区，\(count) 项")
        if hidden {
            retire()
            return
        }
        if !receiving, changed || countChanged || !panel.isVisible {
            layoutGrip(animated: changed || countChanged)
        }
    }

    func retire() {
        confirmation?.cancel()
        confirmation = nil
        receiving = false
        activeBand = nil
        updateBacking()
        hovering = false
        surface.resetDrag()
        gripMotion.stop(at: 0)
        bubbleMotion.stop(at: 0)
        panel.orderOut(nil)
        bubblePanel.orderOut(nil)
    }

    // WindowServer can skip a completely transparent drag destination.
    // A direct drag onto the grip can arrive before the gesture monitor.
    // Only back the receiving surface for the duration of the drag.
    private func updateBacking() {
        surface.layer?.backgroundColor = armed || receiving ? NSColor.white.withAlphaComponent(0.001).cgColor : nil
    }

    func arm(in area: NSRect? = nil) {
        let next = area ?? band
        guard activeBand != next, !receiving, !hidden else { return }
        confirmation?.cancel()
        confirmation = nil
        activeBand = next
        updateBacking()
        hovering = false
        layoutGrip(animated: false)
    }

    func disarm() {
        guard armed || receiving else { return }
        activeBand = nil
        receiving = false
        updateBacking()
        surface.resetDrag()
        hideBall()
        layoutGrip(animated: false)
    }

    private func confirmDrop() {
        guard !hidden, !expanded, count > 0, panel.alphaValue > 0 else { return }
        confirmation?.cancel()
        let close = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.confirmation = nil
            if !self.hovering && !self.expanded && !self.armed { self.layoutGrip(animated: true) }
        }
        confirmation = close
        layoutGrip(animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: close)
    }

    private func hover(_ inside: Bool) {
        guard !hidden, !armed, !receiving, count > 0 || expanded, inside != hovering else { return }
        hovering = inside
        if !expanded { layoutGrip(animated: true) }
    }

    private func dockRect(wide: Bool) -> NSRect {
        let width: CGFloat = wide ? 34 : 11
        return NSRect(x: edge == .right ? band.maxX - width : band.minX, y: anchor - 28, width: width, height: 56)
    }

    private func placeTarget(_ rect: NSRect) {
        if panel.frame != rect { panel.setFrame(rect, display: false) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func layoutGrip(animated: Bool) {
        guard !hidden, !receiving else { return }
        if count == 0 && !armed && !expanded {
            confirmation?.cancel()
            confirmation = nil
            hovering = false
            gripMotion.stop(at: 0)
            panel.orderOut(nil)
            return
        }
        let wide = (hovering || expanded || confirmation != nil) && !armed
        let keepWide = animated && gripMotion.value > 0
        placeTarget(activeBand ?? dockRect(wide: wide || keepWide))
        grip.isHidden = (count == 0 && !expanded) || activeBand.map { anchor < $0.minY || anchor > $0.maxY } == true
        arrow.isHidden = !expanded || armed
        number.isHidden = expanded || armed
        gripMotion.play(to: wide ? 1 : 0, duration: animated ? (wide ? 0.16 : 0.135) : 0, in: panel) {
            [weak self] progress in self?.paintGrip(progress)
        } completion: { [weak self] in
            guard let self, !wide, !self.armed, !self.receiving else { return }
            self.placeTarget(self.dockRect(wide: false))
            self.paintGrip(0)
        }
    }

    private func paintGrip(_ p: CGFloat) {
        let width = panel.frame.width
        let depth = 9 + 23 * p
        let y = panel.frame.maxY - anchor
        let x = edge == .right ? width - depth : depth - 48
        grip.frame = NSRect(x: x, y: y - 24, width: 48, height: 48)
        let labelX = edge == .right ? width - 29 + (1 - p) * 14 : 1 - (1 - p) * 14
        let frame = NSRect(x: labelX, y: y - 9, width: 28, height: 18)
        number.frame = frame
        arrow.frame = frame
        number.alphaValue = p
        arrow.alphaValue = p
    }

    func presentBall(at y: CGFloat) {
        guard !hidden, !receiving else { return }
        let region = activeBand ?? band
        receiving = true
        if !armed { updateBacking() }
        hovering = false
        gripMotion.stop(at: 0)
        grip.isHidden = true
        number.isHidden = true
        arrow.isHidden = true
        // A fixed receiver covers one exposed edge segment only for the
        // duration of the negotiated file drag. It never crosses a display seam.
        let receiver = edge.receiver(in: region)
        placeTarget(receiver)
        let frame = edge.bubble(in: screen.visibleFrame, band: region, at: y)
        if bubblePanel.frame != frame { bubblePanel.setFrame(frame, display: false) }
        bubblePanel.alphaValue = panel.alphaValue
        float.layoutSubtreeIfNeeded()
        bubbleMotion.play(to: 1, duration: 0.19, in: bubblePanel) { [weak self] p in
            self?.paintBall(p)
        }
        bubblePanel.orderFrontRegardless()
    }

    func follow(_ location: NSPoint) {
        guard receiving, panel.frame.contains(location) else { return }
        let next = edge.bubble(in: screen.visibleFrame, band: activeBand ?? band, at: location.y)
        if bubblePanel.frame.origin != next.origin { bubblePanel.setFrameOrigin(next.origin) }
    }

    private func paintBall(_ p: CGFloat) {
        Motion.reveal(float, progress: p, fromRight: edge == .right, distance: 45, scale: 0.46, verticalScale: 0.68)
    }

    private func hideBall() {
        guard bubblePanel.isVisible else { return }
        bubbleMotion.play(to: 0, duration: 0.145, in: bubblePanel) { [weak self] p in
            self?.paintBall(p)
        } completion: { [weak self] in self?.bubblePanel.orderOut(nil) }
    }

    private func endDrop() {
        guard receiving else { return }
        receiving = false
        updateBacking()
        hideBall()
        layoutGrip(animated: false)
    }
}
