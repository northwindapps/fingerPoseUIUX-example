import CoreGraphics

/// Finger geometry based on MediaPipe's 21 hand points (0 = wrist, 8 = index fingertip).
enum Pointing {
    static let indexTip = 8

    /// True when only the index finger is extended, in any direction. The thumb is ignored.
    /// `points` are 0...1, so the frame size is needed to compare distances correctly.
    static func isPointing(_ points: [CGPoint], frameSize: CGSize) -> Bool {
        guard points.count == 21 else { return false }
        func reach(_ i: Int) -> CGFloat {
            hypot((points[i].x - points[0].x) * frameSize.width,
                  (points[i].y - points[0].y) * frameSize.height)
        }
        // Fingertip distance from the wrist compared with that finger's middle joint.
        let indexExtended = reach(8) > reach(6) * 1.15
        let othersFolded = [(12, 10), (16, 14), (20, 18)].allSatisfy { reach($0.0) < reach($0.1) * 1.05 }
        return indexExtended && othersFolded
    }

    /// Converts a 0...1 frame point to view coordinates, matching the preview's aspect-fill crop.
    static func viewPoint(_ p: CGPoint, frameSize: CGSize, in size: CGSize) -> CGPoint {
        guard frameSize.width > 0, frameSize.height > 0 else { return .zero }
        let scale = max(size.width / frameSize.width, size.height / frameSize.height)
        return CGPoint(x: size.width / 2 + (p.x - 0.5) * frameSize.width * scale,
                       y: size.height / 2 + (p.y - 0.5) * frameSize.height * scale)
    }
}

/// Smooths jitter when the finger is still, and follows closely when it moves fast.
struct PointSmoother {
    private var last: CGPoint?

    mutating func update(_ p: CGPoint) -> CGPoint {
        guard let old = last else { last = p; return p }
        let distance = hypot(p.x - old.x, p.y - old.y)
        let follow = min(1, 0.25 + distance * 12)
        let new = CGPoint(x: old.x + (p.x - old.x) * follow, y: old.y + (p.y - old.y) * follow)
        last = new
        return new
    }

    mutating func reset() { last = nil }
}
