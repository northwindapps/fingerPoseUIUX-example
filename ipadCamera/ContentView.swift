import SwiftUI

/// Free play with every gesture.
struct ContentView: View {
    @ObservedObject var camera: CameraModel
    let close: () -> Void
    @AppStorage("gameMode") private var gameMode = true
    @State private var targets: [AirTarget: CGRect] = [:]
    @State private var screen = CGSize.zero
    @State private var board = CardBoard()

    var body: some View {
        ZStack {
            Color.black
            CameraPreview(camera: camera)
            HandOverlay(points: camera.landmarks, frameSize: camera.frameSize)
            CardsView(board: $board, hovered: hoveredCard, screen: screen)
            if let pointer = camera.pointer { PointerView(pointer: pointer, frameSize: camera.frameSize, isPinching: camera.isPinching) }
            GeometryReader { geo in
                Color.clear
                    .onAppear { screen = geo.size }
                    .onChange(of: geo.size) { screen = $0 }
            }
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) { controls }
        .overlay(alignment: .bottom) { result }
        .overlay { problem }
        .onPreferenceChange(AirTargetFrames<AirTarget>.self) { targets = $0 }
        .onChange(of: camera.click) { click in
            guard let click else { return }
            if let target = target(at: click.point) {
                press(target)
            } else {
                board.grab(at: screenPoint(click.point), in: screen)
            }
        }
        .onChange(of: camera.pointer) { pointer in
            if let pointer { board.drag(to: screenPoint(pointer), in: screen) }
        }
        .onChange(of: camera.isPinching) { if !$0 { board.drop() } }
    }

    private func target(at point: CGPoint) -> AirTarget? {
        AirTarget.hit(screenPoint(point), in: targets)
    }

    private func screenPoint(_ point: CGPoint) -> CGPoint {
        Pointing.viewPoint(point, frameSize: camera.frameSize, in: screen)
    }

    private var hoveredCard: Card? {
        guard let pointer = camera.pointer, target(at: pointer) == nil else { return nil }
        return board.card(at: screenPoint(pointer), in: screen)
    }

    private func press(_ target: AirTarget) {
        switch target {
        case .scissors: gameMode = true
        case .peace: gameMode = false
        case .switchCamera: camera.flipCamera()
        case .checklist: close()
        }
    }

    private func outline(_ target: AirTarget, hovered: AirTarget?) -> some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(.yellow, lineWidth: hovered == target ? 4 : 0)
            .padding(-6)
            .airTarget(target)
            .allowsHitTesting(false)
    }

    private var controls: some View {
        let hovered = camera.pointer.flatMap { target(at: $0) }
        return controlRow(hovered: hovered)
    }

    private func controlRow(hovered: AirTarget?) -> some View {
        HStack {
            Picker("✌️ means", selection: $gameMode) {
                Text("✌️ Scissors").tag(true)
                Text("✌️ Peace").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 280)
            .overlay {
                HStack(spacing: 0) {
                    outline(.scissors, hovered: hovered)
                    outline(.peace, hovered: hovered)
                }
            }
            Spacer()
            Button("Checklist", action: close)
                .padding(12)
                .background(.thinMaterial, in: Capsule())
                .overlay { outline(.checklist, hovered: hovered) }
                .padding(.trailing, 24)
            Button { camera.flipCamera() } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera").font(.title2).padding(12)
            }
            .background(.thinMaterial, in: Circle())
            .accessibilityLabel("Switch camera")
            .overlay { outline(.switchCamera, hovered: hovered) }
        }
        .padding()
    }

    private var result: some View {
        HStack(spacing: 16) {
            if let gesture = camera.gesture {
                Text(gesture.emoji).font(.system(size: 72))
                Text(gesture.title(gameMode: gameMode)).font(.largeTitle.bold())
            } else {
                Text("Show your hand").font(.title2)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
        .padding(.bottom, 32)
    }

    @ViewBuilder private var problem: some View {
        if camera.permissionDenied {
            VStack(spacing: 16) {
                Text("Camera access is off").font(.title2.bold())
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(32)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        } else if let message = camera.message {
            Text(message)
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                .padding()
        }
    }
}

/// Draws the 21 hand points, using the same aspect-fill crop as the preview.
struct HandOverlay: View {
    let points: [CGPoint]
    let frameSize: CGSize

    private static let bones = [(0, 1), (1, 2), (2, 3), (3, 4), (0, 5), (5, 6), (6, 7), (7, 8),
                                (5, 9), (9, 10), (10, 11), (11, 12), (9, 13), (13, 14), (14, 15), (15, 16),
                                (13, 17), (0, 17), (17, 18), (18, 19), (19, 20)]

    var body: some View {
        Canvas { context, size in
            guard points.count == 21, frameSize.width > 0, frameSize.height > 0 else { return }
            let placed = points.map { Pointing.viewPoint($0, frameSize: frameSize, in: size) }
            var lines = Path()
            for (a, b) in Self.bones {
                lines.move(to: placed[a])
                lines.addLine(to: placed[b])
            }
            context.stroke(lines, with: .color(.go), lineWidth: 4)
            for p in placed {
                context.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(.handDot))
            }
        }
        .allowsHitTesting(false)
    }
}

/// A cursor at the index fingertip with its position in screen points (0, 0 is top left).
struct PointerView: View {
    let pointer: CGPoint
    let frameSize: CGSize
    let isPinching: Bool
    var showsCoordinates = true

    var body: some View {
        GeometryReader { geo in
            let p = Pointing.viewPoint(pointer, frameSize: frameSize, in: geo.size)
            Circle()
                .strokeBorder(isPinching ? Color.go : .cursor, lineWidth: 5)
                .background(Circle().fill(.green.opacity(isPinching ? 0.6 : 0)))
                .frame(width: 48, height: 48)
                .scaleEffect(isPinching ? 0.7 : 1)
                .animation(.easeOut(duration: 0.12), value: isPinching)
                .position(p)
            if showsCoordinates { Text(verbatim: "x \(Int(p.x))  y \(Int(p.y))")
                .font(.title3.monospacedDigit().bold())
                .padding(8)
                .background(.thinMaterial, in: Capsule())
                // Keep the label on screen near the edges.
                .position(x: min(max(p.x, 80), max(80, geo.size.width - 80)),
                          y: p.y > 100 ? p.y - 52 : p.y + 52) }
        }
        .allowsHitTesting(false)
    }
}
