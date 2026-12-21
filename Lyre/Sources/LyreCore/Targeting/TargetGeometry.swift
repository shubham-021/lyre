import CoreGraphics
import Foundation

/// Window-relative edge-anchored geometry (Quartz top-left origin: +x right, +y down).
public enum TargetGeometry {
    /// Forces top-edge anchoring when `isOverlay == true` so downward expansion preserves offsetY.
    public static func makePinnedSpot(
        screenPoint: CGPoint,
        windowFrame: CGRect,
        isOverlay: Bool = false
    ) -> PinnedSpot {
        let safeW = max(windowFrame.width, 1)
        let safeH = max(windowFrame.height, 1)
        let localX = screenPoint.x - windowFrame.origin.x
        let localY = screenPoint.y - windowFrame.origin.y
        let normX = localX / safeW
        let normY = localY / safeH

        let anchorEdge: AnchorEdge
        if isOverlay {
            if normX < 1.0 / 3.0 {
                anchorEdge = .topLeft
            } else if normX > 2.0 / 3.0 {
                anchorEdge = .topRight
            } else {
                anchorEdge = .topCenter
            }
        } else {
            anchorEdge = nearestAnchorEdge(normX: normX, normY: normY)
        }

        let anchor = anchorPoint(for: anchorEdge, in: windowFrame)
        return PinnedSpot(
            anchorEdge: anchorEdge,
            offsetX: Double(screenPoint.x - anchor.x),
            offsetY: Double(screenPoint.y - anchor.y),
            normalizedX: Double(normX),
            normalizedY: Double(normY),
            recordedWindowWidth: Double(windowFrame.width),
            recordedWindowHeight: Double(windowFrame.height)
        )
    }

    public static func resolveScreenPoint(for spot: PinnedSpot, in windowFrame: CGRect) -> CGPoint {
        let anchor = anchorPoint(for: spot.anchorEdge, in: windowFrame)
        let rawX = anchor.x + CGFloat(spot.offsetX)
        let rawY = anchor.y + CGFloat(spot.offsetY)

        let clampedX = min(max(rawX, windowFrame.minX + 1), windowFrame.maxX - 1)
        let clampedY = min(max(rawY, windowFrame.minY + 1), windowFrame.maxY - 1)
        return CGPoint(x: clampedX, y: clampedY)
    }

    public static func anchorPoint(for edge: AnchorEdge, in frame: CGRect) -> CGPoint {
        switch edge {
        case .topLeft:      return CGPoint(x: frame.minX, y: frame.minY)
        case .topCenter:    return CGPoint(x: frame.midX, y: frame.minY)
        case .topRight:     return CGPoint(x: frame.maxX, y: frame.minY)
        case .centerLeft:   return CGPoint(x: frame.minX, y: frame.midY)
        case .center:       return CGPoint(x: frame.midX, y: frame.midY)
        case .centerRight:  return CGPoint(x: frame.maxX, y: frame.midY)
        case .bottomLeft:   return CGPoint(x: frame.minX, y: frame.maxY)
        case .bottomCenter: return CGPoint(x: frame.midX, y: frame.maxY)
        case .bottomRight:  return CGPoint(x: frame.maxX, y: frame.maxY)
        }
    }

    public static func nearestAnchorEdge(normX: CGFloat, normY: CGFloat) -> AnchorEdge {
        let col = normX < 1.0 / 3.0 ? 0 : (normX > 2.0 / 3.0 ? 2 : 1)
        let row = normY < 1.0 / 3.0 ? 0 : (normY > 2.0 / 3.0 ? 2 : 1)
        switch (row, col) {
        case (0, 0): return .topLeft
        case (0, 1): return .topCenter
        case (0, 2): return .topRight
        case (1, 0): return .centerLeft
        case (1, 1): return .center
        case (1, 2): return .centerRight
        case (2, 0): return .bottomLeft
        case (2, 1): return .bottomCenter
        default:     return .bottomRight
        }
    }
}
