import AVFoundation
import XCTest
@testable import ipadCamera

final class CameraRecoveryTests: XCTestCase {
    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// An open hand spread out enough not to look like a pinch.
    private let hand = (0..<21).map { CGPoint(x: 0.3 + 0.02 * CGFloat($0), y: 0.8 - 0.03 * CGFloat($0)) }

    private func showHand(_ camera: CameraModel, _ gesture: HandGesture) {
        for _ in 0..<6 { camera.handle(points: hand, reading: gesture) }
    }

    func testFrozenHandIsCleared() {
        let camera = CameraModel()
        showHand(camera, .pointing)
        XCTAssertNotNil(camera.pointer)
        XCTAssertEqual(camera.gesture, .pointing)
        wait(1.2)   // no more frames
        XCTAssertNil(camera.pointer)
        XCTAssertNil(camera.gesture)
        XCTAssertTrue(camera.landmarks.isEmpty)
    }

    func testFrozenThumbCannotFinishAHold() {
        let camera = CameraModel()
        showHand(camera, .thumbsUp)
        XCTAssertEqual(camera.gesture, .thumbsUp)
        wait(0.98)  // just under the one second a hold needs
        XCTAssertNil(camera.gesture)
    }

    func testSteadyHandIsKept() {
        let camera = CameraModel()
        for _ in 0..<15 {
            camera.handle(points: hand, reading: .pointing)
            wait(0.1)
        }
        XCTAssertNotNil(camera.pointer)
    }

    func testInterruptionClearsHandAndExplains() {
        let camera = CameraModel()
        showHand(camera, .pointing)
        NotificationCenter.default.post(name: .AVCaptureSessionWasInterrupted, object: camera.session)
        wait(0.1)
        XCTAssertNil(camera.pointer)
        XCTAssertNotNil(camera.message)
    }

    func testRestartsOnlyWhenACameraThatShouldRunGoesQuiet() {
        var dog = CameraWatchdog()
        XCTAssertFalse(dog.shouldRestart(now: 100), "not started")
        dog.cameraStarted(now: 100)
        dog.frameArrived(now: 102)
        XCTAssertFalse(dog.shouldRestart(now: 104))
        XCTAssertTrue(dog.shouldRestart(now: 105.5))
        XCTAssertFalse(dog.shouldRestart(now: 106), "attempts are spaced out")
        XCTAssertTrue(dog.shouldRestart(now: 109))
        dog.cameraStopped()
        dog.frameArrived(now: 110)   // a late frame must not wake it up
        XCTAssertFalse(dog.shouldRestart(now: 200))
    }
}
