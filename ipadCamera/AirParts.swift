import SwiftUI

/// The dimmed camera picture with the hand drawn on it, used behind forms.
struct CameraBackdrop: View {
    @ObservedObject var camera: CameraModel
    let paused: Bool

    var body: some View {
        ZStack {
            Color.black
            CameraPreview(camera: camera)
            Color.black.opacity(0.7)
            HandOverlay(points: camera.landmarks, frameSize: camera.frameSize).opacity(paused ? 0.15 : 0.5)
        }
    }
}

/// The cursor, plus the full screen size that cursor positions are measured in.
struct PointerLayer: View {
    @ObservedObject var camera: CameraModel
    let paused: Bool
    @Binding var screen: CGSize

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear
                if !paused, let pointer = camera.pointer {
                    PointerView(pointer: pointer, frameSize: camera.frameSize,
                                isPinching: camera.isPinching, showsCoordinates: false)
                }
            }
            .onAppear { screen = geo.size }
            .onChange(of: geo.size) { screen = $0 }
        }
        .allowsHitTesting(false)
    }
}

/// Fills up while a thumb or palm is held.
struct HoldRing: View {
    let thumb: Double
    let palm: Double

    var body: some View {
        let progress = max(thumb, palm)
        if progress > 0 {
            Text(thumb > 0 ? "👍" : "✋")
                .font(.system(size: 80))
                .frame(width: 180, height: 180)
                .background(.regularMaterial, in: Circle())
                .overlay {
                    Circle().trim(from: 0, to: progress)
                        .stroke(.green, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .allowsHitTesting(false)
        }
    }
}
