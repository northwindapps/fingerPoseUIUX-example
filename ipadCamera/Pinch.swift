import CoreGraphics

/// Thumb-to-index measurements for one frame.
struct PinchReading {
    /// Gap between thumb tip and index tip, relative to palm size, so distance from the camera does not matter.
    let gap: CGFloat
    /// True when the index finger is curled into the palm, as in a fist.
    let indexCurled: Bool

    init(gap: CGFloat, indexCurled: Bool) {
        self.gap = gap
        self.indexCurled = indexCurled
    }

    init?(points: [CGPoint], frameSize: CGSize) {
        guard points.count == 21 else { return nil }
        func distance(_ a: Int, _ b: Int) -> CGFloat {
            hypot((points[a].x - points[b].x) * frameSize.width, (points[a].y - points[b].y) * frameSize.height)
        }
        let palm = max(distance(0, 9), distance(5, 17))
        guard palm > 0 else { return nil }
        gap = distance(4, 8) / palm
        indexCurled = distance(0, 8) < distance(0, 6) * 0.9
    }

    /// Fingers are closing: hold the cursor still so the click lands where the user aimed.
    var isClosing: Bool { gap < 0.4 && !indexCurled }
}

/// Reports one click per pinch. The fingers must open again before the next click.
struct PinchDetector {
    static let closeGap: CGFloat = 0.25
    static let openGap: CGFloat = 0.35
    static let requiredFrames = 2

    private(set) var isDown = false
    private var closedFrames = 0
    private var openFrames = 0

    mutating func update(_ reading: PinchReading) -> Bool {
        if isDown {
            // One noisy frame must not drop something being dragged.
            openFrames = reading.gap > Self.openGap ? openFrames + 1 : 0
            if openFrames >= Self.requiredFrames {
                openFrames = 0
                isDown = false
            }
            return false
        }
        guard reading.gap < Self.closeGap, !reading.indexCurled else {
            closedFrames = 0
            return false
        }
        closedFrames += 1
        guard closedFrames >= Self.requiredFrames else { return false }
        closedFrames = 0
        isDown = true
        return true
    }
}

/// Moves the cursor with the hand while pinched, starting from where the cursor was frozen.
struct PinchDrag {
    private let startHand: CGPoint
    private let startCursor: CGPoint

    init(points: [CGPoint], cursor: CGPoint) {
        startHand = Self.pinchPoint(points)
        startCursor = cursor
    }

    func cursor(points: [CGPoint]) -> CGPoint {
        let hand = Self.pinchPoint(points)
        return CGPoint(x: startCursor.x + hand.x - startHand.x, y: startCursor.y + hand.y - startHand.y)
    }

    /// Midway between thumb tip and index tip, which stays put when the fingers open to let go.
    private static func pinchPoint(_ p: [CGPoint]) -> CGPoint {
        CGPoint(x: (p[4].x + p[8].x) / 2, y: (p[4].y + p[8].y) / 2)
    }
}
