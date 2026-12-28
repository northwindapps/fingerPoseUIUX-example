import AVFoundation
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let camera: CameraModel

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = camera.session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onOrientation = { [weak camera] in camera?.setOrientation($0) }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) { view.syncOrientation() }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onOrientation: ((AVCaptureVideoOrientation) -> Void)?
    private var lastSent: AVCaptureVideoOrientation?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // A 180° turn does not trigger a layout pass, so listen for rotation too.
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(self, selector: #selector(rotated),
                                               name: UIDevice.orientationDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncOrientation()
    }

    @objc private func rotated() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.syncOrientation() }
    }

    func syncOrientation() {
        guard let interface = window?.windowScene?.interfaceOrientation,
              let video = AVCaptureVideoOrientation(rawValue: interface.rawValue) else { return }
        if let connection = previewLayer.connection, connection.isVideoOrientationSupported,
           connection.videoOrientation != video {
            connection.videoOrientation = video
        }
        if lastSent != video {
            lastSent = video
            onOrientation?(video)
        }
    }
}
