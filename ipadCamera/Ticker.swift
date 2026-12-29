import Combine
import SwiftUI

/// Calls `action` at a steady rate, even when the view is rebuilt faster than that.
/// A timer stored directly in a view restarts on every rebuild, and camera frames rebuild
/// views so often that it would never fire.
private struct TickModifier: ViewModifier {
    @StateObject private var ticker: Ticker
    let action: () -> Void

    init(interval: TimeInterval, action: @escaping () -> Void) {
        _ticker = StateObject(wrappedValue: Ticker(interval: interval))
        self.action = action
    }

    func body(content: Content) -> some View {
        content.onReceive(ticker.ticks) { action() }
    }
}

private final class Ticker: ObservableObject {
    let ticks = PassthroughSubject<Void, Never>()
    private var timer: AnyCancellable?

    init(interval: TimeInterval) {
        timer = Timer.publish(every: interval, on: .main, in: .common).autoconnect()
            .sink { [ticks] _ in ticks.send() }
    }
}

extension View {
    func onTick(every interval: TimeInterval, perform action: @escaping () -> Void) -> some View {
        modifier(TickModifier(interval: interval, action: action))
    }
}
