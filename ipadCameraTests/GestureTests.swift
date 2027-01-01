import MediaPipeTasksVision
import XCTest
@testable import ipadCamera

final class GestureTests: XCTestCase {
    func testPosesStartAndStopSpeech() {
        XCTAssertEqual(PoseAction(gesture: .rock, isListening: false), .start)
        XCTAssertEqual(PoseAction(gesture: .paper, isListening: true), .stop)
        XCTAssertNil(PoseAction(gesture: .rock, isListening: true))
        XCTAssertNil(PoseAction(gesture: .paper, isListening: false))
        XCTAssertNil(PoseAction(gesture: nil, isListening: true))
        XCTAssertEqual(PoseAction(gesture: .thumbsUp, isListening: true, canConfirm: true), .confirm)
        XCTAssertNil(PoseAction(gesture: .thumbsUp, isListening: false, canConfirm: false), "an empty order cannot be confirmed")
    }

    private func recognize(_ name: String, quarterTurns: Int = 0) throws -> HandGesture? {
        let path = try XCTUnwrap(Bundle(for: Self.self).path(forResource: name, ofType: "jpg"))
        let photo = rotate(try XCTUnwrap(UIImage(contentsOfFile: path)), quarterTurns: quarterTurns)
        let result = try RecognizerFactory.make(mode: .image).recognize(image: MPImage(uiImage: photo))
        let gesture = result.handGesture(frameSize: photo.size)
        // None of the sample photos shows a pinch, so none may count as one.
        let pinch = try XCTUnwrap(PinchReading(points: result.handPoints, frameSize: photo.size))
        print("PINCH \(name) turn \(quarterTurns): gap \(pinch.gap) curled \(pinch.indexCurled)")
        XCTAssertFalse(pinch.isClosing, "\(name) looks like a pinch")
        let top = result.gestures.first?.first
        print("PHOTO \(name) turn \(quarterTurns): \(top?.categoryName ?? "no hand") \(top?.score ?? 0) -> \(gesture?.rawValue ?? "nil")")
        return gesture
    }

    private func fingers(_ name: String, quarterTurns: Int = 0) throws -> Int? {
        let path = try XCTUnwrap(Bundle(for: Self.self).path(forResource: name, ofType: "jpg"))
        let photo = rotate(try XCTUnwrap(UIImage(contentsOfFile: path)), quarterTurns: quarterTurns)
        let result = try RecognizerFactory.make(mode: .image).recognize(image: MPImage(uiImage: photo))
        return Pointing.fingerCount(result.handPoints, frameSize: photo.size)
    }

    func testFingerCountInPhotos() throws {
        XCTAssertEqual(try fingers("pointing_up"), 1)
        XCTAssertEqual(try fingers("victory"), 2)
        XCTAssertNil(try fingers("open_palm"))
        XCTAssertNil(try fingers("fist"))
    }

    func testThreeFingers() {
        // Wrist at the bottom; each finger has a middle joint and a tip.
        func hand(_ raised: [Bool]) -> [CGPoint] {
            var points = [CGPoint](repeating: CGPoint(x: 0.5, y: 0.9), count: 21)
            for (i, up) in raised.enumerated() {
                points[6 + i * 4] = CGPoint(x: 0.5, y: 0.5)
                points[8 + i * 4] = CGPoint(x: 0.5, y: up ? 0.3 : 0.6)
            }
            return points
        }
        let size = CGSize(width: 720, height: 1280)
        XCTAssertEqual(Pointing.fingerCount(hand([true, true, true, false]), frameSize: size), 3)
        XCTAssertEqual(Pointing.fingerCount(hand([false, true, true, true]), frameSize: size), 3)
        XCTAssertNil(Pointing.fingerCount(hand([true, true, true, true]), frameSize: size))
        XCTAssertNil(Pointing.fingerCount([], frameSize: size))
    }

    func testFingersPickOnceHeld() {
        var picker = FingerPicker(duration: 0.8)
        XCTAssertNil(picker.update(2, now: 0))
        XCTAssertNil(picker.update(nil, now: 0.1), "one misread frame does not restart the hold")
        XCTAssertNil(picker.update(2, now: 0.2))
        XCTAssertNil(picker.update(2, now: 0.7))
        XCTAssertEqual(picker.update(2, now: 0.85), 2)
        XCTAssertNil(picker.update(1, now: 1))
        XCTAssertNil(picker.update(3, now: 1.3), "changing the number starts again")
        XCTAssertNil(picker.update(3, now: 1.9))
        XCTAssertEqual(picker.update(3, now: 2.1), 3)
    }

    private func rotate(_ image: UIImage, quarterTurns: Int) -> UIImage {
        let size = quarterTurns % 2 == 0 ? image.size : CGSize(width: image.size.height, height: image.size.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
            context.cgContext.rotate(by: CGFloat(quarterTurns) * .pi / 2)
            image.draw(at: CGPoint(x: -image.size.width / 2, y: -image.size.height / 2))
        }
    }

    func testPointingUpPhoto() throws { XCTAssertEqual(try recognize("pointing_up"), .pointing) }
    func testPointingRightPhoto() throws { XCTAssertEqual(try recognize("pointing_up", quarterTurns: 1), .pointing) }
    func testPointingDownPhoto() throws { XCTAssertEqual(try recognize("pointing_up", quarterTurns: 2), .pointing) }
    func testPointingLeftPhoto() throws { XCTAssertEqual(try recognize("pointing_up", quarterTurns: 3), .pointing) }

    func testScreenMappingMatchesAspectFill() {
        // A 100x200 frame filling a 200x200 view is scaled 2x and cropped 100 points top and bottom.
        let frame = CGSize(width: 100, height: 200), view = CGSize(width: 200, height: 200)
        XCTAssertEqual(Pointing.viewPoint(CGPoint(x: 0.5, y: 0.5), frameSize: frame, in: view), CGPoint(x: 100, y: 100))
        XCTAssertEqual(Pointing.viewPoint(CGPoint(x: 0, y: 0.25), frameSize: frame, in: view), CGPoint(x: 0, y: 0))
    }

    func testRockPhoto() throws { XCTAssertEqual(try recognize("fist"), .rock) }
    func testScissorsPhoto() throws { XCTAssertEqual(try recognize("victory"), .scissors) }
    func testThumbPhoto() throws { XCTAssertEqual(try recognize("thumb_up"), .thumbsUp) }
    func testPaperPhoto() throws { XCTAssertEqual(try recognize("open_palm"), .paper) }

    func testOnePinchIsOneClick() {
        var d = PinchDetector()
        func feed(_ gaps: [CGFloat]) -> Int {
            gaps.filter { d.update(PinchReading(gap: $0, indexCurled: false)) }.count
        }
        XCTAssertEqual(feed([0.9, 0.2, 0.9]), 0, "a single noisy frame is not a click")
        XCTAssertEqual(feed([0.2, 0.1, 0.1, 0.3, 0.1, 0.1]), 1, "holding or wobbling clicks once")
        XCTAssertEqual(feed([0.6, 0.2, 0.1]), 0, "a single open frame keeps the pinch")
        XCTAssertEqual(feed([0.6, 0.6, 0.2, 0.1]), 1, "opening allows another click")
    }

    func testDragMovesCursorByHandMovement() {
        var hand = [CGPoint](repeating: .zero, count: 21)
        hand[4] = CGPoint(x: 0.25, y: 0.5); hand[8] = CGPoint(x: 0.25, y: 0.5)
        let drag = PinchDrag(points: hand, cursor: CGPoint(x: 0.5, y: 0.25))
        XCTAssertEqual(drag.cursor(points: hand), CGPoint(x: 0.5, y: 0.25), "grabbing does not jump")
        hand[4] = CGPoint(x: 0.5, y: 0.625); hand[8] = CGPoint(x: 0.5, y: 0.625)
        XCTAssertEqual(drag.cursor(points: hand), CGPoint(x: 0.75, y: 0.375))
    }

    func testCardFollowsDragAndStaysOnScreen() {
        let screen = CGSize(width: 800, height: 1000)
        var board = CardBoard()   // rock starts at (200, 650)
        board.grab(at: CGPoint(x: 210, y: 660), in: screen)
        XCTAssertEqual(board.grabbed, .rock)
        board.drag(to: CGPoint(x: 310, y: 360), in: screen)
        XCTAssertEqual(board.center(.rock, in: screen).x, 300, accuracy: 0.01)
        XCTAssertEqual(board.center(.rock, in: screen).y, 350, accuracy: 0.01)
        board.drag(to: CGPoint(x: -500, y: 5000), in: screen)
        XCTAssertEqual(board.center(.rock, in: screen).x, 60, accuracy: 0.01)
        XCTAssertEqual(board.center(.rock, in: screen).y, 940, accuracy: 0.01)
        board.drop()
        board.drag(to: CGPoint(x: 400, y: 400), in: screen)
        XCTAssertEqual(board.center(.rock, in: screen).x, 60, accuracy: 0.01)
        board.grab(at: CGPoint(x: 400, y: 100), in: screen)
        XCTAssertNil(board.grabbed, "pinching empty space grabs nothing")
    }

    func testFistNeverClicks() {
        var d = PinchDetector()
        for _ in 0..<10 { XCTAssertFalse(d.update(PinchReading(gap: 0.1, indexCurled: true))) }
    }

    func testClickFindsNearestTarget() {
        let frames: [AirTarget: CGRect] = [.scissors: CGRect(x: 0, y: 0, width: 100, height: 40),
                                           .peace: CGRect(x: 100, y: 0, width: 100, height: 40)]
        XCTAssertEqual(AirTarget.hit(CGPoint(x: 90, y: 20), in: frames), .scissors)
        XCTAssertEqual(AirTarget.hit(CGPoint(x: 110, y: 55), in: frames), .peace)
        XCTAssertNil(AirTarget.hit(CGPoint(x: 100, y: 200), in: frames))
    }

    func testLowScoreIsIgnored() {
        XCTAssertNil(HandGesture(label: "Victory", score: 0.4))
        XCTAssertNil(HandGesture(label: "ILoveYou", score: 0.9))
    }

    func testScissorsAndPeaceShareAShape() {
        XCTAssertEqual(HandGesture.scissors.title(gameMode: true), "Scissors")
        XCTAssertEqual(HandGesture.scissors.title(gameMode: false), "Peace")
    }

    func testFlickerDoesNotChangeGesture() {
        var s = GestureStabilizer(requiredFrames: 3)
        XCTAssertNil(s.update(.rock)); XCTAssertNil(s.update(.rock))
        XCTAssertEqual(s.update(.rock), .rock)
        XCTAssertEqual(s.update(.paper), .rock)
        XCTAssertEqual(s.update(.rock), .rock)
        for _ in 0..<3 { _ = s.update(nil) }
        XCTAssertNil(s.current)
    }
}
