import SwiftUI

/// Owns the camera, so all screens share one session.
struct RootView: View {
    @StateObject private var camera = CameraModel()
    @Environment(\.scenePhase) private var scenePhase
    /// The app stays on `stand`. Change this to open one of the demos.
    @State private var page = Page.stand

    private enum Page { case checklist, order, stand, playground }

    var body: some View {
        Group {
            switch page {
            case .checklist:
                ChecklistView(camera: camera, openPlayground: { page = .playground }, openOrder: { page = .order },
                              openStand: { page = .stand })
            case .order: OrderView(camera: camera) { page = .checklist }
            case .stand: StandView(camera: camera)
            case .playground: ContentView(camera: camera) { page = .checklist }
            }
        }
        .preferredColorScheme(page == .stand ? .light : .dark)   // the demos were designed for dark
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
