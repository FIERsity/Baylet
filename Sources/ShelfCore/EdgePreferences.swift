import Foundation

/// The single-edge values match preferences saved by earlier releases.
public enum EdgeMode: String, CaseIterable, Sendable {
    case left, right, both

    public init(stored value: String?) {
        self = value.flatMap(Self.init(rawValue:)) ?? .right
    }

    public var enabledEdges: [Edge] {
        switch self {
        case .left: [.left]
        case .right: [.right]
        case .both: [.right, .left]
        }
    }
}

public enum GripHeight: String, CaseIterable, Sendable {
    case upper, middle, lower

    public init(stored value: String?) {
        self = value.flatMap(Self.init(rawValue:)) ?? .lower
    }

    public func anchor(in band: CGRect) -> CGFloat {
        let fraction: CGFloat = switch self {
        case .upper: 0.72
        case .middle: 0.5
        case .lower: 0.28
        }
        return (band.minY + band.height * fraction).rounded()
    }
}
