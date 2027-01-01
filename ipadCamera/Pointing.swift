import Foundation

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

    /// 1, 2 or 3 raised fingers, and nil for any other shape. The thumb is ignored.
    static func fingerCount(_ points: [CGPoint], frameSize: CGSize) -> Int? {
        guard points.count == 21 else { return nil }
        func reach(_ i: Int) -> CGFloat {
            hypot((points[i].x - points[0].x) * frameSize.width,
                  (points[i].y - points[0].y) * frameSize.height)
        }
        let fingers = [(8, 6), (12, 10), (16, 14), (20, 18)]
        let raised = fingers.map { reach($0.0) > reach($0.1) * 1.15 }
        let folded = fingers.map { reach($0.0) < reach($0.1) * 1.05 }
        // A half-bent finger is neither, so the count is not guessed.
        guard zip(raised, folded).allSatisfy({ $0 != $1 }) else { return nil }
        switch raised {
        case [true, false, false, false]: return 1
        case [true, true, false, false]: return 2
        case [true, true, true, false], [false, true, true, true]: return 3
        default: return nil
        }
    }

    /// Converts a 0...1 frame point to view coordinates, matching the preview's aspect-fill crop.
    static func viewPoint(_ p: CGPoint, frameSize: CGSize, in size: CGSize) -> CGPoint {
        guard frameSize.width > 0, frameSize.height > 0 else { return .zero }
        let scale = max(size.width / frameSize.width, size.height / frameSize.height)
        return CGPoint(x: size.width / 2 + (p.x - 0.5) * frameSize.width * scale,
                       y: size.height / 2 + (p.y - 0.5) * frameSize.height * scale)
    }
}

/// Picks a number once the same count of fingers has been held. A brief misreading does not restart it.
struct FingerPicker {
    let duration: TimeInterval
    private let tolerance: TimeInterval = 0.2
    private(set) var fingers: Int?
    private(set) var progress = 0.0
    private var start: TimeInterval = 0
    private var lastSeen: TimeInterval = 0

    init(duration: TimeInterval) { self.duration = duration }

    mutating func update(_ reading: Int?, now: TimeInterval) -> Int? {
        if let reading, reading == fingers {
            lastSeen = now
        } else if fingers == nil || now - lastSeen > tolerance {
            fingers = reading
            start = now
            lastSeen = now
            progress = 0
        }
        guard let held = fingers else { return nil }
        progress = min(1, (now - start) / duration)
        guard progress >= 1, reading == held else { return nil }
        reset()
        return held
    }

    mutating func reset() { self = FingerPicker(duration: duration) }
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
