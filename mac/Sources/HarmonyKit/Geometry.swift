import Foundation

/// A device display size in pixels.
public struct DisplaySize: Equatable, Hashable, Sendable {
    public var width: Int
    public var height: Int
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
    public var aspectRatio: Double {
        height == 0 ? 0 : Double(width) / Double(height)
    }
    public var isLandscape: Bool { width > height }
}

/// Maps points from the displayed video surface into device pixel coordinates.
///
/// The mirror view renders the frame letterboxed inside an arbitrary rectangle.
/// `devicePoint(forViewPoint:in:)` removes the letterbox and scales into device
/// pixels, clamped to valid bounds, so taps always land on-screen.
public struct CoordinateMapper: Sendable {
    public let device: DisplaySize
    public init(device: DisplaySize) {
        self.device = device
    }

    /// Given a point inside `viewRect` (origin top-left, y-down), and the frame
    /// rendered with aspect-fit (letterboxed) inside that rect, return the
    /// corresponding device pixel coordinate.
    public func devicePoint(forViewPoint p: CGPoint, in viewRect: CGSize) -> (x: Int, y: Int) {
        let normalized = normalizedPoint(forViewPoint: p, in: viewRect)
        return devicePoint(forNormalized: normalized)
    }

    /// Convert a view point to a normalized [0,1] point within the letterboxed frame.
    public func normalizedPoint(forViewPoint p: CGPoint, in viewRect: CGSize) -> CGPoint {
        guard viewRect.width > 0, viewRect.height > 0, device.width > 0, device.height > 0 else {
            return CGPoint(x: 0, y: 0)
        }
        let viewAspect = viewRect.width / viewRect.height
        let devAspect = CGFloat(device.aspectRatio)

        var drawW = viewRect.width
        var drawH = viewRect.height
        if viewAspect > devAspect {
            // View is wider than the frame: pillarbox (bars left/right).
            drawW = viewRect.height * devAspect
        } else {
            // View is taller: letterbox (bars top/bottom).
            drawH = viewRect.width / devAspect
        }
        let offsetX = (viewRect.width - drawW) / 2
        let offsetY = (viewRect.height - drawH) / 2

        let nx = (p.x - offsetX) / drawW
        let ny = (p.y - offsetY) / drawH
        return CGPoint(x: clamp01(nx), y: clamp01(ny))
    }

    /// Convert a normalized [0,1] point into device pixel coordinates (clamped).
    public func devicePoint(forNormalized n: CGPoint) -> (x: Int, y: Int) {
        let x = Int((n.x * CGFloat(device.width)).rounded())
        let y = Int((n.y * CGFloat(device.height)).rounded())
        return (clamp(x, 0, device.width - 1), clamp(y, 0, device.height - 1))
    }
}

@inline(__always) func clamp01(_ v: CGFloat) -> CGFloat { min(max(v, 0), 1) }
@inline(__always) func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(max(v, lo), hi) }
