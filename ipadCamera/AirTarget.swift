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

struct AirTargetFrames<Key: Hashable>: PreferenceKey {
    static var defaultValue: [Key: CGRect] { [:] }
    static func reduce(value: inout [Key: CGRect], nextValue: () -> [Key: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    func airTarget<Key: Hashable>(_ target: Key) -> some View {
        background(GeometryReader { geo in
            Color.clear.preference(key: AirTargetFrames<Key>.self, value: [target: geo.frame(in: .global)])
        })
    }
}
