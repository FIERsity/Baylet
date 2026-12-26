import AppKit
import QuartzCore

/// Finite transitions driven by the screen showing the control. Each new
/// transition starts at the last displayed value, including a quick reversal.
@MainActor
final class Motion {
    private var link: CADisplayLink?
    private var update: ((CGFloat) -> Void)?
    private var completion: (() -> Void)?
    private var started: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0
    private var firstTick = true
    private var start: CGFloat = 0
    private var target: CGFloat = 0
    private(set) var value: CGFloat = 0
    var running: Bool { link != nil }

    func stop(at value: CGFloat? = nil) {
        link?.invalidate()
        link = nil
        update = nil
        completion = nil
        if let value { self.value = value }
    }

    func play(to target: CGFloat, duration: CFTimeInterval, in window: NSWindow,
              update: @escaping (CGFloat) -> Void, completion: (() -> Void)? = nil) {
        stop()
        guard duration > 0, target != value, window.alphaValue > 0,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let screen = window.screen ?? NSScreen.main else {
            value = target
            update(target)
            completion?()
            return
        }
        start = value
        self.target = target
        self.duration = duration * max(0.48, min(1, abs(value - target)))
        self.update = update
        self.completion = completion
        started = CACurrentMediaTime()
        firstTick = true
        let link = screen.displayLink(target: self, selector: #selector(step(_:)))
        self.link = link
        link.add(to: .main, forMode: .common)
        update(start)
    }

    @objc private func step(_ sender: CADisplayLink) {
        guard link === sender else { return }
        if firstTick {
            // Laying out a newly created panel must not consume its transition.
            started = max(started, sender.targetTimestamp - 1.0 / 60.0)
            firstTick = false
        }
        let t = min(1, max(0, (sender.targetTimestamp - started) / duration))
        let remaining = 1 - CGFloat(t)
        value = target + (start - target) * remaining * remaining * (1 + 0.28 * CGFloat(t))
        let last = t >= 1
        let update = update
        let finish = completion
        if last { stop(at: target) }
        update?(value)
        if last { finish?() }
    }

    /// Only the visual layer moves. AppKit owns the final hit region from the
    /// first frame, so an incoming click or drop never waits for the reveal.
    static func reveal(_ view: NSView, progress: CGFloat, fromRight: Bool, distance: CGFloat,
                       scale: CGFloat, verticalScale: CGFloat? = nil) {
        guard let layer = view.layer else { return }
        let p = max(0, min(1, progress))
        let sx = 1 - (1 - scale) * (1 - p)
        let sy = 1 - (1 - (verticalScale ?? scale)) * (1 - p)
        let dx = (0.5 - layer.anchorPoint.x) * layer.bounds.width * (1 - sx)
        let dy = (0.5 - layer.anchorPoint.y) * layer.bounds.height * (1 - sy)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = Float(p)
        layer.setAffineTransform(CGAffineTransform(a: sx, b: 0, c: 0, d: sy,
            tx: dx + (fromRight ? 1 : -1) * distance * (1 - p), ty: dy))
        CATransaction.commit()
    }
}
