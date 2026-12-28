import Foundation
import MediaPipeTasksVision

enum RecognizerFactory {
    enum SetupError: LocalizedError {
        case modelMissing
        var errorDescription: String? { "gesture_recognizer.task is missing from the app." }
    }

    static func make(mode: RunningMode,
                     delegate: GestureRecognizerLiveStreamDelegate? = nil) throws -> GestureRecognizer {
        guard let path = Bundle.main.path(forResource: "gesture_recognizer", ofType: "task") else {
            throw SetupError.modelMissing
        }
        let options = GestureRecognizerOptions()
        options.baseOptions.modelAssetPath = path
        options.runningMode = mode
        options.numHands = 1
        options.gestureRecognizerLiveStreamDelegate = delegate
        return try GestureRecognizer(options: options)
    }
}

extension GestureRecognizerResult {
    /// The first hand's 21 points, 0...1 within the frame.
    var handPoints: [CGPoint] {
        landmarks.first?.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) } ?? []
    }

    func handGesture(frameSize: CGSize) -> HandGesture? {
        // Checked first because MediaPipe's own label only covers pointing upward.
        if Pointing.isPointing(handPoints, frameSize: frameSize) { return .pointing }
        guard let top = gestures.first?.first, let label = top.categoryName else { return nil }
        return HandGesture(label: label, score: top.score)
    }
}
