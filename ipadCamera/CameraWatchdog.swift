import Foundation

/// Notices when the camera goes quiet. Times are in seconds of system uptime.
struct CameraWatchdog {
    static let staleAfter: TimeInterval = 0.7     // then the hand on screen is out of date
    static let restartAfter: TimeInterval = 3     // then the camera is considered stopped

    private var lastResult: TimeInterval = 0
    private var lastFrame: TimeInterval?          // nil until the camera is meant to be running

    mutating func cameraStarted(now: TimeInterval) { lastFrame = now }
    mutating func cameraStopped() { lastFrame = nil }
    mutating func frameArrived(now: TimeInterval) { if lastFrame != nil { lastFrame = now } }
    mutating func resultArrived(now: TimeInterval) { lastResult = now }

    func isStale(now: TimeInterval) -> Bool { now - lastResult > Self.staleAfter }

    /// True once per quiet period of `restartAfter`, so attempts are spaced out.
    mutating func shouldRestart(now: TimeInterval) -> Bool {
        guard let last = lastFrame, now - last > Self.restartAfter else { return false }
        lastFrame = now
        return true
    }
}
