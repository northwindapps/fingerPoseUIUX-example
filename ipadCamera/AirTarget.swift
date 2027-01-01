import SwiftUI

/// Everything in the playground that can be clicked with a pinch.
enum AirTarget: Hashable {
    case scissors, peace, switchCamera, checklist

    /// The target under `point`, allowing some slack because aiming in the air is imprecise.
    static func hit<Key: Hashable>(_ point: CGPoint, in frames: [Key: CGRect], slack: CGFloat = 24) -> Key? {
        func distance(_ r: CGRect) -> CGFloat { hypot(r.midX - point.x, r.midY - point.y) }
        return frames
            .filter { $0.value.insetBy(dx: -slack, dy: -slack).contains(point) }
            .min { distance($0.value) < distance($1.value) }?.key
    }
}

/// Buttons that a pinch can press inside a list, where preferences are not reliable.
/// Only the outlines watch this, so moving the cursor does not rebuild the list.
final class AirButtons<Key: Hashable>: ObservableObject {
    @Published fileprivate(set) var hovered: Key?
    fileprivate var frames: [Key: CGRect] = [:]
}

private struct AirButtonModifier<Key: Hashable>: ViewModifier {
    let key: Key
    @ObservedObject var buttons: AirButtons<Key>

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.cursor, lineWidth: buttons.hovered == key ? 5 : 0)
                    .padding(-4)
                    .allowsHitTesting(false)
            }
            .background(GeometryReader { geo in
                let frame = geo.frame(in: .global)
                Color.clear
                    .onAppear { buttons.frames[key] = frame }
                    .onChange(of: frame) { buttons.frames[key] = $0 }
                    .onDisappear { buttons.frames[key] = nil }
            })
    }
}

/// Shows the cursor and presses the button under it when the fingers pinch.
struct PinchLayer<Key: Hashable>: View {
    @ObservedObject var camera: CameraModel
    let buttons: AirButtons<Key>
    let isActive: Bool
    let press: (Key) -> Void

    @State private var screen = CGSize.zero

    var body: some View {
        PointerLayer(camera: camera, paused: !isActive, screen: $screen)
            .ignoresSafeArea()
            .onChange(of: camera.pointer) { point in
                let new = isActive ? point.flatMap(target) : nil
                if buttons.hovered != new { buttons.hovered = new }
            }
            .onChange(of: isActive) { if !$0 { buttons.hovered = nil } }
            .onChange(of: camera.click) { click in
                if isActive, let click, let key = target(click.point) { press(key) }
            }
    }

    private func target(_ point: CGPoint) -> Key? {
        AirTarget.hit(Pointing.viewPoint(point, frameSize: camera.frameSize, in: screen), in: buttons.frames)
    }
}

struct AirTargetFrames<Key: Hashable>: PreferenceKey {
    static var defaultValue: [Key: CGRect] { [:] }
    static func reduce(value: inout [Key: CGRect], nextValue: () -> [Key: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    func airButton<Key: Hashable>(_ key: Key, in buttons: AirButtons<Key>) -> some View {
        modifier(AirButtonModifier(key: key, buttons: buttons))
    }

    func airTarget<Key: Hashable>(_ target: Key) -> some View {
        background(GeometryReader { geo in
            Color.clear.preference(key: AirTargetFrames<Key>.self, value: [target: geo.frame(in: .global)])
        })
    }
}
