import AppKit

private final class GlassRim: FlippedView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Give the material its own edge inside the window. A glass view exactly
/// flush with a transparent window can clip the highlight along straight
/// edges but leave a dark fringe at the four corners.
final class GlassFrame: FlippedView {
    let material = NSGlassEffectView()
    private let rim = GlassRim()

    init(radius: CGFloat, circular: Bool = false) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = circular ? .circular : .continuous
        layer?.cornerRadius = radius
        material.cornerRadius = radius + 1
        material.style = circular ? .clear : .regular
        addSubview(material)
        rim.wantsLayer = true
        rim.layer?.cornerRadius = radius
        rim.layer?.cornerCurve = layer?.cornerCurve ?? .continuous
        rim.layer?.borderWidth = 0.75
        addSubview(rim)
        updateRim()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        material.frame = bounds.insetBy(dx: -1, dy: -1)
        rim.frame = bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateRim()
    }

    private func updateRim() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        rim.layer?.borderColor = NSColor.white.withAlphaComponent(dark ? 0.24 : 0.44).cgColor
    }
}
