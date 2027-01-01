import SwiftUI

/// Colors that stay readable over the camera picture in both light and dark mode.
extension Color {
    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }

    /// The fingertip cursor and the outline of the button under it.
    static let cursor = adaptive(light: rgb(0.85, 0, 0.55), dark: .systemYellow)
    /// Green that white text can be read on.
    static let go = adaptive(light: rgb(0.08, 0.52, 0.25), dark: .systemGreen)
    static let warning = adaptive(light: rgb(0.75, 0.3, 0), dark: .systemOrange)
    static let guess = adaptive(light: rgb(0.5, 0.4, 0), dark: .systemYellow)
    static let handDot = adaptive(light: .darkGray, dark: .white)
}

/// The dimmed camera picture with the hand drawn on it, used behind forms.
struct CameraBackdrop: View {
    @ObservedObject var camera: CameraModel
    let paused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
            CameraPreview(camera: camera)
            Color(.systemGroupedBackground).opacity(colorScheme == .dark ? 0.7 : 0.55)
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
