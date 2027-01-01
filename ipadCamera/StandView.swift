import AudioToolbox
import SwiftUI
import UniformTypeIdentifiers

/// The first screen. Staff say the order, close to the iPad, and see it as a table. 
/// Poses start and stop the microphone; everything also works by touch.
struct StandView: View {
    let camera: CameraModel   // not observed here, or every frame would rebuild the table
    let openDemos: () -> Void

    @StateObject private var store = StandMenuStore()
    @StateObject private var speech = SpeechModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing = false
    @State private var lastOrder = ""

    private static let language = "en-US"

    var body: some View {
        let order = OrderParser(menu: store.menu).parse(speech.text)
        NavigationView {
            VStack(spacing: 0) {
                PosePanel(camera: camera, isListening: speech.isListening,
                          isActive: scenePhase == .active && !importing) { action in
                    switch action {
                    case .start: listen(adding: false)
                    case .stop: speech.stop()
                    }
                }
                List {
                    heard(order)
                    lines(order)
                    menu
                }
            }
            .navigationTitle("Voice order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Demos", action: openDemos) }
                ToolbarItem(placement: .navigationBarTrailing) { Button("Import menu") { importing = true } }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
                switch result {
                case .success(let url): store.importMenu(from: url)
                case .failure(let error): store.report(error)
                }
            }
        }
        .navigationViewStyle(.stack)
        .onChange(of: scenePhase) { phase in
            if phase == .active { store.reload() }   // the file may have been edited in Files
            if phase == .background { speech.stop() }
        }
        .onDisappear { speech.cancel() }
    }

    private func heard(_ order: ParsedOrder) -> some View {
        Section {
            if speech.isListening {
                Text(speech.text.isEmpty ? "Say the order, like \"two hot dogs with onion\" or \"two number ones with 11\"" : speech.text)
                    .font(.title3)
                    .foregroundColor(speech.text.isEmpty ? .secondary : .primary)
            } else {
                TextEditor(text: $speech.text)   // touch to correct a misheard word
                    .font(.title3)
                    .frame(minHeight: 80)
                    .accessibilityLabel("Order text")
            }
            if order.needsCheck {
                Label { Text(highlighted(order.words)) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .foregroundColor(.secondary)
            }
            HStack {
                Button(speech.isListening ? "■ Stop" : "🎤 New order") {
                    if speech.isListening { speech.stop() } else { listen(adding: false) }
                }
                .tint(.red)
                if !speech.isListening, !speech.text.isEmpty {
                    Button("+ Add to order") { listen(adding: true) }.tint(.blue)
                }
                Spacer()
                if !lastOrder.isEmpty {
                    // A fist made by accident must not lose an order.
                    Button("↩︎ Last order") { speech.cancel(); speech.text = lastOrder; lastOrder = "" }.tint(.gray)
                }
                Button("Clear") { speech.cancel(); clear() }
                    .tint(.gray)
                    .disabled(speech.text.isEmpty && !speech.isListening)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        } header: {
            Text("Heard")
        } footer: {
            if let problem = speech.problem {
                Text(problem).foregroundColor(.orange)
            } else {
                Text(SpeechModel.isOnDevice(Self.language)
                     ? "Speech stays on this device." : "Speech is sent to Apple to be recognized.")
            }
        }
    }

    private func listen(adding: Bool) {
        speech.cancel()   // late words from the last order must not land in this one
        if !adding { clear() }
        speech.start(language: Self.language, hints: hints)
    }

    private func clear() {
        if !speech.text.isEmpty { lastOrder = speech.text }
        speech.text = ""
    }

    private func lines(_ order: ParsedOrder) -> some View {
        Section("Order") {
            ForEach(Array(order.lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text("\(line.quantity) ×").bold()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(line.item.name).bold()
                        if !line.added.isEmpty { Text(names(line.added)).foregroundColor(.secondary) }
                        if !line.removed.isEmpty { Text("No " + names(line.removed)).foregroundColor(.red) }
                    }
                    Spacer()
                    Text(MenuItem.price(line.cents))
                }
                .font(.title3.monospacedDigit())
            }
            HStack {
                Text("Total")
                Spacer()
                Text(MenuItem.price(order.cents)).monospacedDigit()
            }
            .font(.largeTitle.bold())
        }
    }

    private var menu: some View {
        Section {
            ForEach(store.menu.entries) { entry in
                HStack {
                    Text(entry.number.map(String.init) ?? "–")
                        .bold().monospacedDigit().frame(minWidth: 36, alignment: .leading)
                    Text(entry.name)
                    if entry.kind == .topping { Text("topping").foregroundColor(.secondary) }
                    Spacer()
                    Text(MenuItem.price(entry.cents)).monospacedDigit()
                }
            }
        } header: {
            Text("Menu")
        } footer: {
            if let problem = store.problem {
                Text("The menu file was not used. \(problem)").foregroundColor(.orange)
            } else {
                Text("Edit menu.csv in the Files app, or import another CSV.")
            }
        }
    }

    private var hints: [String] {
        store.menu.items.flatMap(\.phrases) + store.menu.toppings.flatMap(\.phrases)
            + store.menu.entries.compactMap { $0.number.map { "number \($0)" } }
    }

    private func names(_ toppings: [StandMenu.Entry]) -> String { toppings.map(\.name).joined(separator: ", ") }

    /// Orange words were not understood, yellow ones were guessed.
    private func highlighted(_ words: [HeardWord]) -> AttributedString {
        words.reduce(into: AttributedString()) { result, word in
            var part = AttributedString(word.text)
            switch word.status {
            case .understood: break
            case .guessed: part.foregroundColor = .yellow
            case .unclear: part.foregroundColor = .orange; part.underlineStyle = .single
            }
            result += part + AttributedString(" ")
        }
    }
}

enum PoseAction: Equatable {
    case start, stop

    static let startPose = HandGesture.rock, stopPose = HandGesture.paper

    init?(gesture: HandGesture?, isListening: Bool) {
        switch gesture {
        case Self.startPose? where !isListening: self = .start
        case Self.stopPose? where isListening: self = .stop
        default: return nil
        }
    }
}

/// The mirrored camera picture, with the pose that works now. A held pose fills the bar, then acts once.
private struct PosePanel: View {
    @ObservedObject var camera: CameraModel
    let isListening: Bool
    let isActive: Bool
    let perform: (PoseAction) -> Void

    @State private var hold = HoldDetector(duration: 0.6)

    private var pose: HandGesture { isListening ? PoseAction.stopPose : PoseAction.startPose }

    var body: some View {
        HStack(spacing: 24) {
            ZStack {
                Color.black
                CameraPreview(camera: camera)
                HandOverlay(points: camera.landmarks, frameSize: camera.frameSize)
            }
            .frame(width: 240, height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(isListening ? .red : .gray, lineWidth: isListening ? 5 : 1)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                if isListening { Text("● Listening").font(.title.bold()).foregroundColor(.red) }
                Text("\(pose.emoji) \(isListening ? "Open hand to stop" : "Fist to start a new order")")
                    .font(.title2.bold())
                ProgressView(value: hold.progress).tint(.green).scaleEffect(y: 3)
                if let problem = camera.permissionDenied ? "Allow Camera in Settings to use hand poses." : camera.message {
                    Text(problem).font(.footnote).foregroundColor(.orange)
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .onTick(every: 0.05) {
            let action = PoseAction(gesture: camera.gesture, isListening: isListening)
            guard hold.update(isHeld: isActive && action != nil, now: ProcessInfo.processInfo.systemUptime),
                  let action else { return }
            AudioServicesPlaySystemSound(1057)
            perform(action)
        }
    }
}
