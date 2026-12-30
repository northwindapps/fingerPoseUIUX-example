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

    private var watchdog = CameraWatchdog()
    private var watchdogTimer: Timer?
    private var isRecovering = false

    // Used only on `queue`.
    private var recognizer: GestureRecognizer?
    private var position: AVCaptureDevice.Position = .front
    private var orientation: AVCaptureVideoOrientation = .portrait
    private var isConfigured = false
    private var lastTimestamp = -1

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sessionInterrupted),
                           name: .AVCaptureSessionWasInterrupted, object: session)
        center.addObserver(self, selector: #selector(sessionFailed),
                           name: .AVCaptureSessionRuntimeError, object: session)
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.checkCamera() }
        RunLoop.main.add(timer, forMode: .common)
        watchdogTimer = timer
    }

    deinit { watchdogTimer?.invalidate() }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self else { return }
            DispatchQueue.main.async { self.permissionDenied = !granted }
            guard granted else { return }
            self.queue.async {
                self.configureIfNeeded()
                guard self.isConfigured else { return }
                if !self.session.isRunning { self.session.startRunning() }
                DispatchQueue.main.async { self.watchdog.cameraStarted(now: Self.now) }
            }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            DispatchQueue.main.async { self.watchdog.cameraStopped() }
        }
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

    // MARK: Recovery

    /// Frames can stop at any time, for example when iPadOS takes the camera away.
    private func checkCamera() {
        let now = Self.now
        if hasReading, watchdog.isStale(now: now) { clearReading() }
        if watchdog.shouldRestart(now: now) {
            beginRecovery("The camera stopped. Restarting it…")
            queue.async {
                self.session.stopRunning()
                self.session.startRunning()
            }
        }
    }

    @objc private func sessionInterrupted() {
        DispatchQueue.main.async { self.beginRecovery("The camera is paused by iPadOS. It will resume by itself.") }
    }

    /// The watchdog restarts the camera if frames do not come back.
    @objc private func sessionFailed() {
        DispatchQueue.main.async { self.beginRecovery("The camera stopped. Restarting it…") }
    }

    private func beginRecovery(_ text: String) {
        isRecovering = true
        message = text
        clearReading()
    }

    private func frameArrived(size: CGSize) {
        watchdog.frameArrived(now: Self.now)
        if frameSize != size { frameSize = size }
        if isRecovering {
            isRecovering = false
            message = nil
        }
    }

    private var hasReading: Bool { gesture != nil || pointer != nil || !landmarks.isEmpty }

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
        DispatchQueue.main.async { self.frameArrived(size: size) }
    }
}

extension CameraModel: GestureRecognizerLiveStreamDelegate {
    func gestureRecognizer(_ gestureRecognizer: GestureRecognizer,
                           didFinishGestureRecognition result: GestureRecognizerResult?,
                           timestampInMilliseconds: Int, error: Error?) {
        let points = result?.handPoints ?? []
        DispatchQueue.main.async {
            self.handle(points: points, reading: result?.handGesture(frameSize: self.frameSize))
        }
    }

    /// Takes in one recognized frame. Called on the main thread.
    func handle(points: [CGPoint], reading: HandGesture?) {
        watchdog.resultArrived(now: Self.now)
        landmarks = points
        if handlePinch(points) { return }
        let stable = stabilizer.update(reading)
        if gesture != stable { gesture = stable }
        if stable == .pointing, points.count == 21 {
            pointer = smoother.update(points[Pointing.indexTip])
        } else if pointer != nil {
            pointer = nil
            smoother.reset()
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
