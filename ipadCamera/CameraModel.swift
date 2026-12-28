import AVFoundation
import MediaPipeTasksVision
import UIKit

/// One pinch. `id` makes repeated clicks at the same spot distinct.
struct AirClick: Equatable {
    let id: Int
    let point: CGPoint   // 0...1 in the upright frame
}

final class CameraModel: NSObject, ObservableObject {
    // Published values are only changed on the main thread.
    @Published private(set) var gesture: HandGesture?
    @Published private(set) var landmarks: [CGPoint] = []   // 0...1 in the upright frame
    @Published private(set) var pointer: CGPoint?           // smoothed index fingertip, while pointing
    @Published private(set) var isPinching = false
    @Published private(set) var click: AirClick?
    @Published private(set) var frameSize = CGSize(width: 1280, height: 720)
    @Published private(set) var message: String?
    @Published private(set) var permissionDenied = false

    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "camera")
    private let output = AVCaptureVideoDataOutput()
    private var stabilizer = GestureStabilizer()
    private var smoother = PointSmoother()
    private var pinch = PinchDetector()
    private var drag: PinchDrag?
    private var lostFrames = 0
    private let maxLostFrames = 8   // how long a drag survives losing sight of the hand

    // Used only on `queue`.
    private var recognizer: GestureRecognizer?
    private var position: AVCaptureDevice.Position = .front
    private var orientation: AVCaptureVideoOrientation = .portrait
    private var isConfigured = false
    private var lastTimestamp = -1

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self else { return }
            DispatchQueue.main.async { self.permissionDenied = !granted }
            guard granted else { return }
            self.queue.async {
                self.configureIfNeeded()
                if self.isConfigured, !self.session.isRunning { self.session.startRunning() }
            }
        }
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
        clearReading()
    }

    func flipCamera() {
        queue.async {
            guard self.isConfigured else { return }
            let next: AVCaptureDevice.Position = self.position == .front ? .back : .front
            self.useCamera(next)
        }
        clearReading()
    }

    func setOrientation(_ new: AVCaptureVideoOrientation) {
        queue.async {
            self.orientation = new
            self.applyOrientation()
        }
    }

    private func configureIfNeeded() {
        guard !isConfigured else { return }
        do {
            if recognizer == nil {
                recognizer = try RecognizerFactory.make(mode: .liveStream, delegate: self)
            }
        } catch {
            show("Could not load hand tracking: \(error.localizedDescription)")
            return
        }
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if !session.outputs.contains(output) {
            guard session.canAddOutput(output) else { return show("Could not read camera frames.") }
            session.addOutput(output)
        }
        isConfigured = useCamera(position)
    }

    @discardableResult
    private func useCamera(_ new: AVCaptureDevice.Position) -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: new),
              let input = try? AVCaptureDeviceInput(device: device) else {
            show("No camera available on this device.")
            return false
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        let previous = session.inputs
        previous.forEach(session.removeInput)
        // Every camera supports .high, so switching cannot fail on the preset.
        session.sessionPreset = .high
        guard session.canAddInput(input) else {
            previous.forEach { if session.canAddInput($0) { session.addInput($0) } }
            show("Could not open the camera.")
            return false
        }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        position = new
        applyOrientation()
        show(nil)
        return true
    }

    /// Makes frames arrive upright, and mirrored for the front camera to match the preview.
    private func applyOrientation() {
        guard let connection = output.connection(with: .video) else { return }
        if connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = position == .front
        }
    }

    private func show(_ text: String?) {
        DispatchQueue.main.async { self.message = text }
    }

    private func clearReading() {
        stabilizer.reset()
        gesture = nil
        landmarks = []
        pointer = nil
        smoother.reset()
        isPinching = false
        drag = nil
        lostFrames = 0
    }
}

extension CameraModel: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let recognizer, let image = try? MPImage(sampleBuffer: sampleBuffer) else { return }
        // MediaPipe requires strictly increasing timestamps.
        let now = Int(ProcessInfo.processInfo.systemUptime * 1000)
        lastTimestamp = max(now, lastTimestamp + 1)
        try? recognizer.recognizeAsync(image: image, timestampInMilliseconds: lastTimestamp)

        let size = CGSize(width: image.width, height: image.height)
        DispatchQueue.main.async { if self.frameSize != size { self.frameSize = size } }
    }
}

extension CameraModel: GestureRecognizerLiveStreamDelegate {
    func gestureRecognizer(_ gestureRecognizer: GestureRecognizer,
                           didFinishGestureRecognition result: GestureRecognizerResult?,
                           timestampInMilliseconds: Int, error: Error?) {
        let points = result?.handPoints ?? []
        DispatchQueue.main.async {
            let reading = result?.handGesture(frameSize: self.frameSize)
            self.landmarks = points
            if self.handlePinch(points) { return }
            let stable = self.stabilizer.update(reading)
            if self.gesture != stable { self.gesture = stable }
            if stable == .pointing, points.count == 21 {
                self.pointer = self.smoother.update(points[Pointing.indexTip])
            } else if self.pointer != nil {
                self.pointer = nil
                self.smoother.reset()
            }
        }
    }

    /// Returns true while a pinch controls the cursor, so the gesture and cursor are otherwise left alone.
    private func handlePinch(_ points: [CGPoint]) -> Bool {
        guard let hand = PinchReading(points: points, frameSize: frameSize) else {
            lostFrames += 1
            if isPinching, lostFrames <= maxLostFrames { return true }
            endPinch()
            return false
        }
        lostFrames = 0
        let clicked = pinch.update(hand)
        guard let cursor = pointer, pinch.isDown || hand.isClosing else {
            endPinch()
            return false
        }
        if clicked {
            drag = PinchDrag(points: points, cursor: cursor)
            isPinching = true
            click = AirClick(id: (click?.id ?? 0) + 1, point: cursor)
        } else if !pinch.isDown {
            endPinch()
        } else if let drag, hand.gap <= PinchDetector.openGap {
            pointer = smoother.update(drag.cursor(points: points))
        }
        return true
    }

    private func endPinch() {
        drag = nil
        if isPinching { isPinching = false }
    }
}
