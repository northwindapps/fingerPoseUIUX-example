import AudioToolbox
import SwiftUI

enum OrderTarget: Hashable { case item(String), undo, place, restart, exit }

/// A burger stand: pinch food to add it, hold a thumb up to order.
/// Everything sits in the upper part of the screen, because the hand must stay in view below the fingertip.
struct OrderView: View {
    @ObservedObject var camera: CameraModel
    @State var order = Order()
    let close: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var targets: [OrderTarget: CGRect] = [:]
    @State private var screen = CGSize.zero
    @State private var paused = false
    @State private var thumbHold = HoldDetector(duration: 1)
    @State private var palmHold = HoldDetector(duration: 1.5)

    var body: some View {
        VStack(spacing: 28) {
            HStack {
                Text("🍔 Burger Stand").font(.system(size: 40, weight: .bold))
                Spacer()
                button("Exit", .exit, tint: .gray, height: 64).frame(width: 130)
            }
            if order.isPlaced { receipt } else { menu }
            Spacer(minLength: 0)
            footer
        }
        .padding(32)
        .frame(maxWidth: 1000, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .background { CameraBackdrop(camera: camera, paused: paused).ignoresSafeArea() }
        .overlay { PointerLayer(camera: camera, paused: paused, screen: $screen).ignoresSafeArea() }
        .overlay { HoldRing(thumb: thumbHold.progress, palm: palmHold.progress) }
        .onPreferenceChange(AirTargetFrames<OrderTarget>.self) { targets = $0 }
        .onTick(every: 0.05) { checkHolds() }
        .onChange(of: camera.click) { click in
            guard let click, !paused, let target = target(at: click.point) else { return }
            press(target)
        }
    }

    private var menu: some View {
        VStack(spacing: 28) {
            HStack(spacing: 28) {
                button("Undo", .undo, tint: .gray).opacity(order.items.isEmpty ? 0.4 : 1)
                Text(order.total)
                    .font(.system(size: 72, weight: .heavy).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .frame(maxWidth: .infinity)
                button("👍 Order", .place, tint: .green).opacity(order.items.isEmpty ? 0.4 : 1)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: 3), spacing: 28) {
                ForEach(MenuItem.all) { card($0) }
            }
        }
    }

    private func card(_ item: MenuItem) -> some View {
        let count = order.count(item)
        return Button { press(.item(item.id)) } label: {
            VStack(spacing: 6) {
                Text(item.emoji).font(.system(size: 80))
                Text(item.name).font(.title2.bold())
                Text(MenuItem.price(item.cents)).font(.title3).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 210)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .overlay(alignment: .topTrailing) {
                if count > 0 {
                    Text("×\(count)")
                        .font(.title.bold().monospacedDigit())
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(.green, in: Capsule())
                        .padding(12)
                }
            }
        }
        .buttonStyle(.plain)
        .overlay { outline(.item(item.id)) }
        .airTarget(OrderTarget.item(item.id))
    }

    private var receipt: some View {
        VStack(spacing: 28) {
            Text("Thank you!").font(.system(size: 60, weight: .bold))
            VStack(spacing: 14) {
                ForEach(MenuItem.all.filter { order.count($0) > 0 }) { item in
                    HStack {
                        Text("\(item.emoji) \(item.name) ×\(order.count(item))")
                        Spacer()
                        Text(MenuItem.price(item.cents * order.count(item)))
                    }
                }
                Divider()
                HStack { Text("Total"); Spacer(); Text(order.total) }.font(.largeTitle.bold())
            }
            .font(.title)
            .padding(28)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
            button("New order", .restart, tint: .green)
        }
        .frame(maxWidth: 560)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let problem = camera.permissionDenied ? "Camera access is off. Turn it on in Settings, or use touch." : camera.message {
                Text(problem).foregroundColor(.orange)
            }
            Text(paused ? "Gestures paused. Hold ✋ to resume."
                 : order.isPlaced ? "Point ☝️ and pinch 🤏 to press    Hold ✋ to pause"
                 : "Point ☝️ and pinch 🤏 to add    Hold 👍 to order    Hold ✋ to pause")
                .foregroundColor(paused ? .yellow : .secondary)
        }
        .font(.headline)
    }

    // MARK: Input

    private func checkHolds() {
        let now = ProcessInfo.processInfo.systemUptime
        let active = scenePhase == .active
        if palmHold.update(isHeld: active && camera.gesture == .paper, now: now) {
            paused.toggle()
            AudioServicesPlaySystemSound(1057)
        }
        let canOrder = !paused && !order.isPlaced && !order.items.isEmpty
        if thumbHold.update(isHeld: active && canOrder && camera.gesture == .thumbsUp, now: now) { press(.place) }
    }

    private func press(_ target: OrderTarget) {
        switch target {
        case .item(let id): if let item = MenuItem.all.first(where: { $0.id == id }) { order.add(item) }
        case .undo: order.undo()
        case .place: order.place()
        case .restart: order = Order()
        case .exit: close()
        }
        AudioServicesPlaySystemSound(1104)
    }

    private func target(at point: CGPoint) -> OrderTarget? {
        AirTarget.hit(Pointing.viewPoint(point, frameSize: camera.frameSize, in: screen), in: targets)
    }

    // MARK: Parts

    private func button(_ text: String, _ target: OrderTarget, tint: Color, height: CGFloat = 110) -> some View {
        Button { press(target) } label: {
            Text(text)
                .font(.system(size: 32, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(tint.opacity(0.55), in: RoundedRectangle(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .overlay { outline(target) }
        .airTarget(target)
    }

    private func outline(_ target: OrderTarget) -> some View {
        let hovered = paused ? nil : camera.pointer.flatMap { self.target(at: $0) }
        return RoundedRectangle(cornerRadius: 24)
            .strokeBorder(.yellow, lineWidth: hovered == target ? 6 : 0)
            .allowsHitTesting(false)
    }
}
