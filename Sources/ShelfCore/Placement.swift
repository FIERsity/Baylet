import CoreGraphics
import Foundation

public enum Edge: String, Sendable {
    case left, right

    /// Keep every exposed part of a staggered display edge. A side Dock occupies
    /// its own strip, so use the visible boundary rather than covering the Dock.
    public func activationBands(screen: CGRect, visible: CGRect? = nil, others: [CGRect]) -> [CGRect] {
        let usable = screen.intersection(visible ?? screen)
        guard !usable.isNull, usable.width >= 152, usable.height >= 170 else { return [] }
        let inset = min(68, screen.height * 0.12)
        let lower = max(screen.minY + inset, usable.minY + 6)
        let upper = min(screen.maxY - inset, usable.maxY - 6)
        guard upper - lower >= 136 else { return [] }
        let x = self == .right ? usable.maxX - 28 : usable.minX
        let probe = self == .right ? screen.maxX + 0.5 : screen.minX - 0.5
        var segments = [lower...upper]
        for rect in others where rect.minX <= probe && probe < rect.maxX {
            segments = segments.flatMap { run -> [ClosedRange<CGFloat>] in
                guard run.lowerBound < rect.maxY && rect.minY < run.upperBound else { return [run] }
                var keep: [ClosedRange<CGFloat>] = []
                if run.lowerBound < rect.minY { keep.append(run.lowerBound...rect.minY) }
                if rect.maxY < run.upperBound { keep.append(rect.maxY...run.upperBound) }
                return keep
            }
        }
        return segments.compactMap {
            let length = $0.upperBound - $0.lowerBound
            return length >= 136 ? CGRect(x: x, y: $0.lowerBound, width: 28, height: length) : nil
        }.sorted { a, b in a.height == b.height ? a.minY < b.minY : a.height > b.height }
    }

    public func activationBand(screen: CGRect, others: [CGRect]) -> CGRect? {
        activationBands(screen: screen, others: others).first
    }

    public func panel(size: CGSize, in usable: CGRect, at anchor: CGFloat) -> CGRect {
        let safe = usable.insetBy(dx: 9, dy: 9)
        let w = min(safe.width, size.width)
        let h = min(safe.height, size.height)
        let x = self == .right ? safe.maxX - w : safe.minX
        let y = min(max(anchor - h * 0.5, safe.minY), safe.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h).integral
    }

    public func receiver(in band: CGRect) -> CGRect {
        CGRect(x: self == .right ? band.maxX - 150 : band.minX, y: band.minY, width: 150, height: band.height)
    }

    /// Anchor the visible orb at the pointer, leaving room for the caption.
    public func bubble(in usable: CGRect, band: CGRect, at y: CGFloat) -> CGRect {
        let center = min(max(y.rounded(), usable.minY + 99), usable.maxY - 69)
        let x = self == .right ? band.maxX - 150 : band.minX
        return CGRect(x: x, y: center - 98, width: 150, height: 166)
    }
}

/// Track motion only while a foreign left-button gesture is in progress. A drag
/// pasteboard can outlive a drag, so its previous type alone is never evidence.
public struct DragIntent {
    public enum Evidence: Equatable { case unknown, files, unsupported }
    private let origin: CGPoint
    private var moved: Bool
    public let initialChange: Int

    public init(start: CGPoint, change: Int, alreadyDragging: Bool = false) {
        origin = start
        initialChange = change
        moved = alreadyDragging
    }

    public mutating func approach(at position: CGPoint, bands: [CGRect]) -> CGRect? {
        if !moved {
            moved = hypot(position.x - origin.x, position.y - origin.y) >= 4
        }
        guard moved else { return nil }
        return bands.first {
            position.y >= $0.minY && position.y < $0.maxY &&
            position.x >= $0.minX - 120 && position.x < $0.maxX + 120
        }
    }

    public func receiver(near band: CGRect, edge: Edge, evidence: Evidence) -> CGRect? {
        switch evidence {
        case .unsupported: return nil
        case .files: return band
        case .unknown:
            // Several drag providers declare their types only at the destination.
            // Let AppKit negotiate on a tiny strip without claiming the full band.
            return CGRect(x: edge == .right ? band.maxX - 5 : band.minX,
                          y: band.minY, width: 5, height: band.height)
        }
    }
}
