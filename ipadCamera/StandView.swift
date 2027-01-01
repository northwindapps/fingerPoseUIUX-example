import AudioToolbox
import SwiftUI

private enum StandButton: Hashable {
    case speak, undo, lastOrder, newOrder, confirm
    case delete(Int), minus(Int), plus(Int)           // rows of the order
}

/// The first screen. Staff say the order, close to the iPad, pick what they said from up to three
/// candidates, and only then see it as a table.
/// Poses start and stop the microphone; everything also works by touch.
struct StandView: View {
    let camera: CameraModel   // not observed here, or every frame would rebuild the table
    let openDemos: () -> Void

    @StateObject private var store: StandMenuStore
    @AppStorage("orderLanguage") private var language = Self.defaultLanguage
    @StateObject private var speech = SpeechModel()
    @StateObject private var buttons = AirButtons<StandButton>()
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing = false
    @State private var testing = false
    @State private var showsLog = false
    @State private var editsMenu = false
    @StateObject private var log = OrderLog()
    /// The picked or corrected text, which fills the table. One line for each time of speaking.
    @State private var orderText = ""
    /// The order before each pick or deletion, for Undo.
    @State private var history: [String] = []
    @State private var lastOrder = ""
    /// The confirmed order, while the thank you view is shown.
    @State private var confirmed: (order: ParsedOrder, saved: SavedOrder)?

    private static let defaultLanguage = Locale.current.languageCode == "ja" ? OrderLanguage.japanese : .english

    init(camera: CameraModel, openDemos: @escaping () -> Void) {
        self.openDemos = openDemos
        self.camera = camera
        if #unavailable(iOS 16) {
            UITableView.appearance().backgroundColor = .clear
            UITextView.appearance().backgroundColor = .clear
        }
        let saved = UserDefaults.standard.string(forKey: "orderLanguage").flatMap(OrderLanguage.init)
        _store = StateObject(wrappedValue: StandMenuStore(language: saved ?? Self.defaultLanguage))
    }

    var body: some View {
        let order = OrderParser(menu: store.menu).parseLines(orderText)
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    PosePanel(camera: camera, isListening: speech.isListening, isFinishing: speech.isFinishing,
                              isActive: isActive && speech.choices.isEmpty, canConfirm: canConfirm(order), missed: speech.missed) { action in
                        switch action {
                        case .start: listen()
                        case .stop: speech.stop()
                        case .confirm: press(.confirm)
                        }
                    }
                    Button { press(.confirm) } label: {
                        Text(language == .japanese ? "👍 確定" : "👍 Confirm")
                            .font(.title.bold())
                            .foregroundColor(.white)
                            .frame(width: 210, height: 92)
                            .background(canConfirm(order) ? Color.go : Color(.systemGray), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .opacity(canConfirm(order) ? 1 : 0.6)
                    .disabled(!canConfirm(order))
                    .airButton(.confirm, in: buttons)
                    .padding(.trailing, 20)
                }
                List {
                    Group {
                        heard(order)
                        lines(order)
                        menu
                    }
                    .listRowBackground(Color(.secondarySystemGroupedBackground).opacity(0.85))
                }
                .clearBackground()
            }
            .background { CameraBackdrop(camera: camera, paused: false).ignoresSafeArea() }
            .navigationTitle("Voice order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Language", selection: $language) { ForEach(OrderLanguage.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented)
                        .frame(width: 200)
                }
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Button("Orders") { speech.cancel(); log.openToday(); showsLog = true }
                    Button("Edit menu") { speech.cancel(); editsMenu = true }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button("Import menu") { speech.cancel(); importing = true }
                    Button("Accuracy test") { speech.cancel(); testing = true }
                    Button("Demos", action: openDemos)
                }
            }
            .fullScreenCover(isPresented: $editsMenu) { MenuEditorView(store: store) }
            .sheet(isPresented: $showsLog) { OrderLogView(log: log) }
            .sheet(isPresented: $testing) { SpeechTestView(menu: store.menu) }
            .fullScreenCover(isPresented: $importing) { MenuImportView(store: store) }
        }
        .navigationViewStyle(.stack)
        .overlay {
            PinchLayer(camera: camera, buttons: buttons, isActive: isActive && speech.choices.isEmpty, press: press)
        }
        .overlay {
            if !speech.choices.isEmpty {
                DidYouMean(camera: camera, language: language, isActive: isActive, heard: speech.text,
                           choices: speech.choices.map { choice in
                               let order = ParsedOrder(lines: choice.lines)
                               return .init(summary: order.summary, price: store.menu.price(order.cents))
                           },
                           pick: { pick(speech.choices[$0]) },
                           speakAgain: listen,
                           cancel: listen)
            }
        }
        .overlay {
            if let confirmed {
                ThankYouView(camera: camera, menu: store.menu, order: confirmed.order, number: confirmed.saved.number,
                             problem: log.problem, isActive: isOpen,
                             next: { self.confirmed = nil; lastOrder = ""; listen() },   // it is saved now
                             back: {
                                 log.takeBack(confirmed.saved)
                                 self.confirmed = nil
                                 setOrder(lastOrder)
                                 lastOrder = ""
                             })
            }
        }
        .onChange(of: language) { new in
            clear()
            lastOrder = ""
            confirmed = nil
            store.select(new)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { store.reload() }   // the file may have been edited in Files
            if phase == .background { speech.stop() }
        }
        .onDisappear { speech.cancel() }
    }

    private func heard(_ order: ParsedOrder) -> some View {
        Section {
            if speech.isListening {
                Text(speech.text.isEmpty ? example : speech.text)
                    .font(.title3)
                    .foregroundColor(speech.text.isEmpty ? .secondary : .primary)
            } else if speech.isFinishing {
                Text(speech.text).font(.title3).foregroundColor(.secondary)
            } else if speech.choices.isEmpty {
                TextEditor(text: $orderText)   // touch to correct a misheard word
                    .font(.title3)
                    .clearBackground()
                    .frame(minHeight: 80)
                    .accessibilityLabel("Order text")
            }
            if order.needsCheck, !isBusy {
                Label { Text(highlighted(order.words)) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .foregroundColor(.secondary)
            }
            HStack {
                Button(speech.isListening ? "■ Stop" : "🎤 Speak") { press(.speak) }
                    .tint(.red)
                    .airButton(.speak, in: buttons)
                if canUndo {
                    Button("↩︎ Undo") { press(.undo) }.tint(.gray).airButton(.undo, in: buttons)
                }
                Spacer()
                if canRestore {
                    Button("↩︎ Last order") { press(.lastOrder) }.tint(.gray).airButton(.lastOrder, in: buttons)
                }
                Button("New order") { press(.newOrder) }
                    .tint(.blue)
                    .disabled(!canClear)
                    .airButton(.newOrder, in: buttons)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        } header: {
            Text("Heard")
        } footer: {
            if let problem = speech.problem {
                Text(problem).foregroundColor(.warning)
            } else {
                Text(SpeechModel.isOnDevice(language.rawValue)
                     ? "Speech stays on this device." : "Speech is sent to Apple to be recognized.")
            }
        }
    }

    private var example: String {
        language == .japanese ? "例:「ホットドッグ、玉ねぎ抜きで2つ」「1番を2つ」"
            : "Say the order, like \"two hot dogs with onion\" or \"two number ones with 11\""
    }

    private var canEdit: Bool { !speech.isFinishing && speech.choices.isEmpty }
    private var canUndo: Bool { canEdit && !history.isEmpty }
    private var canClear: Bool { canEdit && !orderText.isEmpty }
    private func canConfirm(_ order: ParsedOrder) -> Bool { canEdit && !order.lines.isEmpty }
    private var canRestore: Bool { canEdit && orderText.isEmpty && !lastOrder.isEmpty }

    /// By touch or by pinch.
    private func press(_ button: StandButton) {
        switch button {
        case .speak:
            if speech.isListening { speech.stop() } else if canEdit { listen() } else { return }
        case .undo:
            guard canUndo else { return }
            undo()
        case .newOrder:
            guard canClear else { return }
            clear()
        case .confirm:
            let order = OrderParser(menu: store.menu).parseLines(orderText)
            guard confirmed == nil, canConfirm(order) else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            clear()   // also stops listening; Back brings the order back
            confirmed = (order, log.add(order, language: store.menu.language))
        case .lastOrder:
            guard canRestore else { return }
            setOrder(lastOrder)
            lastOrder = ""
        case .delete(let row):
            let parser = OrderParser(menu: store.menu)
            guard canEdit, parser.parseLines(orderText).lines.indices.contains(row) else { return }
            history.append(orderText)
            setOrder(parser.removing(row: row, from: orderText))
        case .minus(let row), .plus(let row):
            var change = 1
            if case .minus = button { change = -1 }
            guard canEdit, let new = OrderParser(menu: store.menu).changing(row: row, by: change, in: orderText) else { return }
            history.append(orderText)
            setOrder(new)
        }
        AudioServicesPlaySystemSound(1104)
    }

    /// Speech must know the current rows, because toppings said alone go onto one of them.
    private func setOrder(_ text: String) {
        orderText = text
        speech.order = OrderParser(menu: store.menu).parseLines(text).lines
    }

    private func listen() { listen(order: orderText) }

    private func listen(order: String) {
        speech.use("")   // also ignores late words from the last time
        let parser = OrderParser(menu: store.menu)
        speech.order = parser.parseLines(order).lines
        speech.start(language: language.rawValue, hints: store.menu.speechHints, parser: parser)
    }

    /// Adds to the order, or adds toppings to an item already there.
    private func pick(_ choice: OrderSuggestion) {
        history.append(orderText)
        let new = OrderParser(menu: store.menu).adding(choice, to: orderText)
        orderText = new
        listen(order: new)   // ready for the next item
    }

    /// Takes back the last pick or deletion.
    private func undo() {
        if let before = history.popLast() { setOrder(before) }
    }

    /// Ready for the next customer.
    private func clear() {
        if !orderText.isEmpty { lastOrder = orderText }
        setOrder("")
        history = []
        speech.use("")
    }

    private var isOpen: Bool { scenePhase == .active && !importing && !testing && !showsLog && !editsMenu }
    private var isActive: Bool { isOpen && confirmed == nil }

    /// Speaking, or not picked yet.
    private var isBusy: Bool { speech.isListening || speech.isFinishing || !speech.choices.isEmpty }

    private func lines(_ order: ParsedOrder) -> some View {
        Section("Order") {
            if order.lines.isEmpty, !speech.choices.isEmpty {
                Text("Waiting for your choice.").foregroundColor(.secondary)
            }
            ForEach(Array(order.lines.enumerated()), id: \.offset) { i, line in
                HStack(spacing: 20) {
                    rowButton("trash.fill", .delete(i), .red).accessibilityLabel("Delete \(line.item.name)")
                    rowButton("minus", .minus(i), .gray)
                        .opacity(line.quantity > 1 ? 1 : 0.35)
                        .disabled(line.quantity <= 1)
                        .accessibilityLabel("One less \(line.item.name)")
                    Text("\(line.quantity)").font(.title.bold().monospacedDigit()).frame(minWidth: 36)
                    rowButton("plus", .plus(i), .go)
                        .opacity(line.quantity < 99 ? 1 : 0.35)
                        .disabled(line.quantity >= 99)
                        .accessibilityLabel("One more \(line.item.name)")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(line.item.name).bold()
                        if !line.added.isEmpty { Text(names(line.added)).foregroundColor(.secondary) }
                        if !line.removed.isEmpty { Text(language == .japanese ? names(line.removed) + " 抜き" : "No " + names(line.removed)).foregroundColor(.red) }
                    }
                    Spacer()
                    Text(store.menu.price(line.cents))
                }
                .font(.title3.monospacedDigit())
            }
            HStack {
                Text("Total")
                Spacer()
                Text(store.menu.price(order.cents)).monospacedDigit()
            }
            .font(.largeTitle.bold())
        }
    }

    private func rowButton(_ symbol: String, _ key: StandButton, _ tint: Color) -> some View {
        Button { press(key) } label: {
            Image(systemName: symbol)
                .font(.title2.bold())
                .foregroundColor(.white)
                .frame(width: 60, height: 52)
                .background(tint.opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .airButton(key, in: buttons)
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
                    Text(store.menu.price(entry.cents)).monospacedDigit()
                }
            }
        } header: {
            Text("Menu")
        } footer: {
            if let problem = store.problem {
                Text("The menu file was not used. \(problem)").foregroundColor(.warning)
            } else {
                Text("Saved as \(language == .japanese ? "menu-ja.csv" : "menu.csv") in the Files app. You can also import another CSV.")
            }
        }
    }

    private func names(_ toppings: [StandMenu.Entry]) -> String { toppings.map(\.name).joined(separator: ", ") }

    /// Orange words were not understood, yellow ones were guessed.
    private func highlighted(_ words: [HeardWord]) -> AttributedString {
        words.reduce(into: AttributedString()) { result, word in
            var part = AttributedString(word.text)
            switch word.status {
            case .understood: break
            case .guessed: part.foregroundColor = .guess
            case .unclear: part.foregroundColor = .warning; part.underlineStyle = .single
            }
            result += part + AttributedString(" ")
        }
    }
}

private extension View {
    /// Lets the camera picture show through a list or text editor. Before iOS 16 `StandView.init` does this.
    @ViewBuilder func clearBackground() -> some View {
        if #available(iOS 16, *) { scrollContentBackground(.hidden) } else { self }
    }
}

enum PoseAction: Equatable {
    case start, stop, confirm

    static let startPose = HandGesture.rock, stopPose = HandGesture.paper, confirmPose = HandGesture.thumbsUp

    init?(gesture: HandGesture?, isListening: Bool, canConfirm: Bool = false) {
        switch gesture {
        case Self.startPose? where !isListening: self = .start
        case Self.stopPose? where isListening: self = .stop
        case Self.confirmPose? where canConfirm: self = .confirm
        default: return nil
        }
    }
}

/// Shown to the customer after the order is confirmed.
private struct ThankYouView: View {
    private enum Key: Hashable { case next, back }

    @ObservedObject var camera: CameraModel
    let menu: StandMenu
    let order: ParsedOrder
    let number: Int
    let problem: String?
    let isActive: Bool
    let next: () -> Void
    let back: () -> Void

    @StateObject private var buttons = AirButtons<Key>()
    @State private var fistHold = HoldDetector(duration: 1)

    private func say(_ english: String, _ japanese: String) -> String { menu.language == .japanese ? japanese : english }

    var body: some View {
        ZStack {
            Color(.systemBackground).opacity(0.93).ignoresSafeArea()
            VStack(spacing: 28) {
                Text(say("Thank you!", "ありがとうございます！"))
                    .font(.system(size: 60, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                VStack(spacing: 0) {
                    Text(say("Order number", "注文番号")).font(.title2).foregroundColor(.secondary)
                    Text("\(number)").font(.system(size: 120, weight: .heavy).monospacedDigit()).foregroundColor(.go)
                }
                if let problem { Text(problem).font(.headline).foregroundColor(.warning) }
                HStack(spacing: 24) {
                    button(say("Back", "戻る"), .back, .gray).frame(maxWidth: 180)
                    button(say("✊ Next order", "✊ 次の注文"), .next, .go)
                }
                ProgressView(value: fistHold.progress).tint(.go).opacity(fistHold.progress > 0 ? 1 : 0)
                HStack {
                    Text(say("Total", "合計"))
                    Spacer()
                    Text(menu.price(order.cents)).monospacedDigit()
                }
                .font(.system(size: 52, weight: .heavy))
                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(Array(order.lines.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline) {
                                Text(ParsedOrder(lines: [line]).summary)
                                Spacer()
                                Text(menu.price(line.cents)).monospacedDigit()
                            }
                        }
                    }
                    .font(.title2)
                }
            }
            .padding(32)
            .frame(maxWidth: 640)
        }
        .overlay { PinchLayer(camera: camera, buttons: buttons, isActive: isActive, press: press) }
        .accessibilityAddTraits(.isModal)
        .onTick(every: 0.05) {
            let isHeld = isActive && camera.gesture == PoseAction.startPose
            if fistHold.update(isHeld: isHeld, now: ProcessInfo.processInfo.systemUptime) { press(.next) }
        }
    }

    private func button(_ text: String, _ key: Key, _ tint: Color) -> some View {
        Button { press(key) } label: {
            Text(text)
                .font(.title.bold())
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 84)
                .background(tint.opacity(0.9), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .airButton(key, in: buttons)
    }

    private func press(_ key: Key) {
        AudioServicesPlaySystemSound(1104)
        if key == .next { next() } else { back() }
    }
}

/// Asks which order was meant. Answered with 1, 2 or 3 fingers, a fist to speak again, or touch.
private struct DidYouMean: View {
    struct Choice: Equatable {
        let summary: String
        let price: String
    }

    @ObservedObject var camera: CameraModel
    let language: OrderLanguage
    let isActive: Bool
    let heard: String
    let choices: [Choice]
    let pick: (Int) -> Void
    let speakAgain: () -> Void
    let cancel: () -> Void

    @State private var picker = FingerPicker(duration: 0.8)
    /// Fingers are often raised from a fist, so a fist takes longer here.
    @State private var fistHold = HoldDetector(duration: 1.2)

    private func say(_ english: String, _ japanese: String) -> String { language == .japanese ? japanese : english }

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                Text(say("Did you mean…", "もしかして…")).font(.largeTitle.bold())
                Text(say("Heard: “\(heard)”", "聞こえた言葉：「\(heard)」")).foregroundColor(.secondary)
                ForEach(Array(choices.enumerated()), id: \.offset) { i, choice in row(i, choice) }
                Text(say("Hold up \(["1 finger", "1 or 2 fingers", "1, 2 or 3 fingers"][min(choices.count, 3) - 1]), or hold ✊ to speak again.",
                         "指で\(["1", "1か2", "1・2・3"][min(choices.count, 3) - 1])を出すか、✊でもう一度話してください。"))
                    .font(.headline)
                ProgressView(value: fistHold.progress).tint(.red).opacity(fistHold.progress > 0 ? 1 : 0)
                HStack {
                    Button(say("🎤 Speak again", "🎤 もう一度話す"), action: speakAgain).tint(.red)
                    Spacer()
                    Button(say("None of these", "どれでもない"), action: cancel).tint(.gray)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(28)
            .frame(maxWidth: 640)
            .background(Color(.systemBackground).opacity(0.94), in: RoundedRectangle(cornerRadius: 28))
            .padding()
        }
        .accessibilityAddTraits(.isModal)
        .onTick(every: 0.05) { checkHand(now: ProcessInfo.processInfo.systemUptime) }
    }

    private func row(_ i: Int, _ choice: Choice) -> some View {
        let isHeld = picker.fingers == i + 1
        return Button { pick(i) } label: {
            HStack(spacing: 20) {
                Text("\(i + 1)").font(.system(size: 44, weight: .heavy)).foregroundColor(.go)
                Text(choice.summary).font(.title2.bold()).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(choice.price).font(.title3.monospacedDigit()).foregroundColor(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(alignment: .leading) {
                // Fills from the left while the fingers are held.
                GeometryReader { geo in
                    Color.go.opacity(0.4).frame(width: geo.size.width * (isHeld ? picker.progress : 0))
                }
            }
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(isHeld ? Color.go : .clear, lineWidth: 4) }
        }
        .buttonStyle(.plain)
    }

    private func checkHand(now: TimeInterval) {
        if fistHold.update(isHeld: isActive && camera.gesture == PoseAction.startPose, now: now) {
            AudioServicesPlaySystemSound(1057)
            return speakAgain()
        }
        let count = isActive ? Pointing.fingerCount(camera.landmarks, frameSize: camera.frameSize) : nil
        guard let picked = picker.update(count.flatMap { $0 <= choices.count ? $0 : nil }, now: now) else { return }
        AudioServicesPlaySystemSound(1057)
        pick(picked - 1)
    }
}

/// The pose that works now. A held pose fills the bar, then acts once.
private struct PosePanel: View {
    @ObservedObject var camera: CameraModel
    let isListening: Bool
    let isFinishing: Bool
    let isActive: Bool
    let canConfirm: Bool
    /// What was heard when it matched nothing.
    let missed: String?
    let perform: (PoseAction) -> Void

    @State private var hold = HoldDetector(duration: 0.6)
    @State private var confirmHold = HoldDetector(duration: 1)

    private var pose: HandGesture { isListening ? PoseAction.stopPose : PoseAction.startPose }

    var body: some View {
        control
            .padding()
            .onTick(every: 0.05) { checkPose(now: ProcessInfo.processInfo.systemUptime) }
    }

    private func checkPose(now: TimeInterval) {
        let action = isActive && !isFinishing
            ? PoseAction(gesture: camera.gesture, isListening: isListening, canConfirm: canConfirm) : nil
        let quick = hold.update(isHeld: action != nil && action != .confirm, now: now)
        let slow = confirmHold.update(isHeld: action == .confirm, now: now)
        guard quick || slow, let action else { return }
        AudioServicesPlaySystemSound(1057)
        perform(action)
    }

    private var control: some View {
        HStack {
            VStack(alignment: .leading, spacing: 12) {
                if let missed {
                    Text(missed.isEmpty ? "Nothing heard. Speak again." : "Not on the menu: “\(missed)”. Speak again.")
                        .font(.title3.bold()).foregroundColor(.warning)
                }
                if isListening { Text("● Listening").font(.title.bold()).foregroundColor(.red) }
                Text(isFinishing ? "Checking…" : "\(pose.emoji) \(isListening ? "Open hand to stop" : "Fist to speak")")
                    .font(.title2.bold())
                Text("☝️ Point and 🤏 pinch to press a button").foregroundColor(.secondary)
                ProgressView(value: max(hold.progress, confirmHold.progress)).tint(.go).scaleEffect(y: 3)
                if let problem = camera.permissionDenied ? "Allow Camera in Settings to use hand poses." : camera.message {
                    Text(problem).font(.footnote).foregroundColor(.warning)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
