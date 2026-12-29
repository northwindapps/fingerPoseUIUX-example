import SwiftUI
import XCTest
@testable import ipadCamera

final class TickerTests: XCTestCase {
    private final class Frames: ObservableObject { @Published var count = 0 }
    private final class Counter { var ticks = 0 }

    private struct Parent: View {
        @StateObject var frames: Frames
        let counter: Counter
        var body: some View { Child(frame: frames.count, counter: counter) }
    }

    private struct Child: View {
        let frame: Int
        let counter: Counter
        var body: some View {
            Text("\(frame)")
                .onTick(every: 0.05) { counter.ticks += 1 }
        }
    }

    /// Holding a gesture relies on this: camera frames rebuild the view about 30 times a second.
    func testTicksWhileViewIsRebuiltEveryFrame() throws {
        let frames = Frames(), counter = Counter()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Parent(frames: frames, counter: counter))
        window.isHidden = false
        let camera = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in frames.count += 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        camera.invalidate()
        window.isHidden = true
        XCTAssertGreaterThan(frames.count, 30)
        XCTAssertGreaterThan(counter.ticks, 20)
    }
}
