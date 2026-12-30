import SwiftUI

/// Owns the camera, so all screens share one session.
struct RootView: View {
    @StateObject private var camera = CameraModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var page = Page.checklist

    private enum Page { case checklist, order, playground }

    var body: some View {
        Group {
            switch page {
            case .checklist:
                ChecklistView(camera: camera, openPlayground: { page = .playground }, openOrder: { page = .order })
            case .order: OrderView(camera: camera) { page = .checklist }
            case .playground: ContentView(camera: camera) { page = .checklist }
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            camera.start()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { camera.start() }
            if phase == .background { camera.stop() }
        }
    }
}
