import SwiftUI

/// Owns the camera, so both screens share one session.
struct RootView: View {
    @StateObject private var camera = CameraModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsPlayground = false

    var body: some View {
        Group {
            if showsPlayground {
                ContentView(camera: camera) { showsPlayground = false }
            } else {
                ChecklistView(camera: camera) { showsPlayground = true }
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
