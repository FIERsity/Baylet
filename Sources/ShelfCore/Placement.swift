import CoreGraphics
import Foundation

public enum Edge: String {
    case left, right

    /// Subtract shared display edges and leave corners to the system.
    public func activationBand(screen: CGRect, others: [CGRect]) -> CGRect? {
        let inset: CGFloat = min(68, screen.height * 0.12)
        let x = self == .right ? screen.maxX - 28 : screen.minX
        let probe = self == .right ? screen.maxX + 0.5 : screen.minX - 0.5
        let low = screen.minY + inset, high = screen.maxY - inset
        var segments = [low...high]
        for rect in others where rect.minX <= probe && probe <= rect.maxX {
            segments = segments.flatMap { run -> [ClosedRange<CGFloat>] in
                guard run.lowerBound < rect.maxY && rect.minY < run.upperBound else { return [run] }
                var keep: [ClosedRange<CGFloat>] = []
                if run.lowerBound < rect.minY { keep.append(run.lowerBound...rect.minY) }
                if rect.maxY < run.upperBound { keep.append(rect.maxY...run.upperBound) }
                return keep
            }
        }
        guard let longest = segments.max(by: { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound }),
              longest.upperBound - longest.lowerBound >= 136 else { return nil }
        return CGRect(x: x, y: longest.lowerBound, width: 28, height: longest.upperBound - longest.lowerBound)
    }

    public func panel(size: CGSize, in usable: CGRect, at anchor: CGFloat) -> CGRect {
        let safe = usable.insetBy(dx: 9, dy: 9)
        let w = min(safe.width, size.width)
        let h = min(safe.height, size.height)
        let x = self == .right ? safe.maxX - w : safe.minX
        let y = min(max(anchor - h * 0.5, safe.minY), safe.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h).integral
    }
}
