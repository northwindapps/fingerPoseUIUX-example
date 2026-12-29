import AudioToolbox
import SwiftUI

enum ChecklistTarget: Hashable {
    case begin, ok, notOK, notApplicable, reason(String)
    case minus, plus, dial, confirm
    case mic, language, clearNote, saveNote
    case back, edit(Int), editNote, finish, restart
}

struct ChecklistView: View {
    @ObservedObject var camera: CameraModel
    let openPlayground: () -> Void

    @StateObject private var store = InspectionStore()
    @StateObject private var speech = SpeechModel()
    @AppStorage("speechLanguage") private var language = Locale.current.languageCode == "ja" ? "ja-JP" : "en-US"
    @Environment(\.scenePhase) private var scenePhase
    @State private var targets: [ChecklistTarget: CGRect] = [:]
    @State private var screen = CGSize.zero
    @State private var paused = false
    @State private var thumbHold = HoldDetector(duration: 1)
    @State private var palmHold = HoldDetector(duration: 1.5)
    @State private var scrub: Scrub?
    @State private var sharing = false

    private struct Scrub { let x: CGFloat; let value: Double }
    private static let pointsPerStep: CGFloat = 8

    var body: some View {
        VStack(spacing: 24) {
            header
            Spacer(minLength: 0)
            content
            Spacer(minLength: 0)
            footer
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { cameraLayer.ignoresSafeArea() }
        .overlay { pointerLayer.ignoresSafeArea() }
        .overlay { holdRing }
        .onPreferenceChange(AirTargetFrames<ChecklistTarget>.self) { targets = $0 }
        .onTick(every: 0.05) { checkHolds() }
        .onChange(of: camera.click) { click in
            guard let click, !paused else { return }
            let point = screenPoint(click.point)
            guard let target = AirTarget.hit(point, in: targets) else { return }
            if target == .dial { startScrub(at: point.x) } else { press(target) }
        }
        .onChange(of: camera.pointer) { pointer in
            if let pointer { moveScrub(to: screenPoint(pointer).x) }
        }
        .onChange(of: camera.isPinching) { if !$0 { scrub = nil } }
        .onChange(of: speech.text) { if store.inspection.step == .note { store.inspection.note = $0 } }
        .onChange(of: store.inspection.step) { if $0 != .note { speech.cancel() } }
        .onChange(of: scenePhase) { if $0 == .background { speech.stop() } }
        .onDisappear { speech.cancel() }
        .sheet(isPresented: $sharing) {
            if let url = store.exported { ShareSheet(url: url) }
        }
    }

    // MARK: Input

    private func checkHolds() {
        let now = ProcessInfo.processInfo.systemUptime
        let active = scenePhase == .active && !sharing
        if palmHold.update(isHeld: active && camera.gesture == .paper, now: now) {
            paused.toggle()
            scrub = nil
            AudioServicesPlaySystemSound(1057)
        }
        if thumbHold.update(isHeld: active && !paused && thumbTarget != nil && camera.gesture == .thumbsUp, now: now),
           let target = thumbTarget {
            press(target)
        }
    }

    /// What holding a thumb up does on this screen.
    private var thumbTarget: ChecklistTarget? {
        if store.inspection.step == .note { return .saveNote }
        guard case .question = store.inspection.step, let item = store.item else { return nil }
        if item.number == nil { return .ok }
        return store.draft == nil ? nil : .confirm
    }

    private func press(_ target: ChecklistTarget) {
        switch target {
        case .begin: store.update { $0.begin() }
        case .ok: store.update { $0.answer(.ok) }
        case .notOK: store.update { $0.askReason() }
        case .notApplicable: store.update { $0.answer(.notApplicable) }
        case .reason(let reason): store.update { $0.answer(.notOK(reason: reason)) }
        case .minus: adjust(-1)
        case .plus: adjust(1)
        case .dial: return
        case .confirm:
            guard let value = store.draft else { return }
            store.update { $0.answer(.number(value)) }
        case .mic: if speech.isListening { speech.stop() } else { speech.start(language: language) }
        case .language:
            speech.cancel()
            language = language == "ja-JP" ? "en-US" : "ja-JP"
        case .clearNote:
            speech.cancel()
            speech.text = ""
        case .saveNote: store.update { $0.finishNote() }
        case .editNote: store.update { $0.editNote() }
        case .back: store.update { $0.back() }
        case .edit(let i): store.update { $0.edit(i) }
        case .finish: store.finish()
        case .restart: store.restart()
        }
        // Lets the user keep their eyes on the work.
        AudioServicesPlaySystemSound(1104)
    }

    private func adjust(_ steps: Int) {
        guard let spec = store.item?.number else { return }
        store.draft = spec.adjust(store.draft, bySteps: steps)
    }

    private func startScrub(at x: CGFloat) {
        guard let spec = store.item?.number else { return }
        scrub = Scrub(x: x, value: store.draft ?? spec.start)
    }

    private func moveScrub(to x: CGFloat) {
        guard let scrub, let spec = store.item?.number else { return }
        let value = spec.adjust(scrub.value, bySteps: Int((x - scrub.x) / Self.pointsPerStep))
        if store.draft != value { store.draft = value }
    }

    private func screenPoint(_ point: CGPoint) -> CGPoint {
        Pointing.viewPoint(point, frameSize: camera.frameSize, in: screen)
    }

    private var hovered: ChecklistTarget? {
        guard !paused, let pointer = camera.pointer else { return nil }
        return AirTarget.hit(screenPoint(pointer), in: targets)
    }

    // MARK: Screens

    @ViewBuilder private var content: some View {
        switch store.inspection.step {
        case .start: startScreen
        case .question: if let item = store.item { question(item) }
        case .reason: if let item = store.item { reasons(item) }
        case .note: note
        case .review: review
        case .done: done
        }
    }

    private var startScreen: some View {
        VStack(spacing: 32) {
            Text("Vehicle inspection").font(.system(size: 52, weight: .bold))
            Text("\(ChecklistItem.all.count) checks, one at a time").font(.title2).foregroundStyle(.secondary)
            TextField("Vehicle or job number (optional)", text: $store.inspection.vehicle)
                .font(.title2)
                .padding(20)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: 520)
            button("Start", .begin, tint: .green).frame(maxWidth: 520)
        }
    }

    private func question(_ item: ChecklistItem) -> some View {
        VStack(spacing: 40) {
            title(item.title, item.hint)
            if let spec = item.number {
                numberInput(spec)
                HStack(spacing: 32) {
                    button("N/A", .notApplicable, tint: .gray)
                    button("👍 Save", .confirm, tint: .green).disabled(store.draft == nil)
                        .opacity(store.draft == nil ? 0.4 : 1)
                }
            } else {
                HStack(spacing: 32) {
                    button("Not OK", .notOK, tint: .red, height: 180)
                    button("👍 OK", .ok, tint: .green, height: 180)
                }
                button("N/A", .notApplicable, tint: .gray)
            }
        }
        .frame(maxWidth: 800)
    }

    private func numberInput(_ spec: ChecklistItem.NumberSpec) -> some View {
        HStack(spacing: 32) {
            button("−", .minus, tint: .blue, height: 160).frame(width: 130)
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(store.draft.map(spec.format) ?? "– –").font(.system(size: 72, weight: .bold).monospacedDigit())
                    Text(spec.unit).font(.title)
                }
                Label("Pinch and slide", systemImage: "arrow.left.and.right").font(.headline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, minHeight: 160)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .overlay { outline(.dial, active: scrub != nil) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { if scrub == nil { startScrub(at: $0.startLocation.x) }; moveScrub(to: $0.location.x) }
                .onEnded { _ in scrub = nil })
            .airTarget(ChecklistTarget.dial)
            button("+", .plus, tint: .blue, height: 160).frame(width: 130)
        }
    }

    private func reasons(_ item: ChecklistItem) -> some View {
        VStack(spacing: 40) {
            title(item.title, "What is wrong?")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 32), count: 2), spacing: 32) {
                ForEach(ChecklistItem.reasons, id: \.self) { button($0, .reason($0), tint: .orange) }
            }
        }
        .frame(maxWidth: 800)
    }

    private var note: some View {
        VStack(spacing: 28) {
            title("Notes", speech.isListening ? "Listening…" : "Press the microphone and speak")
            Group {
                if speech.isListening {
                    ScrollView {
                        Text(speech.text.isEmpty ? "…" : speech.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                } else {
                    TextEditor(text: $speech.text)   // touch to correct a misheard word
                }
            }
            .font(.title)
            .padding(16)
            .frame(height: 220)
            .overlay {
                RoundedRectangle(cornerRadius: 24)
                    .strokeBorder(speech.isListening ? Color.red : .gray, lineWidth: speech.isListening ? 5 : 1)
            }
            button(speech.isListening ? "■ Stop" : "🎤 Speak", .mic, tint: .red, height: 150)
            HStack(spacing: 32) {
                button(language == "ja-JP" ? "日本語" : "English", .language, tint: .blue)
                button("Clear", .clearNote, tint: .gray)
                button("👍 Next", .saveNote, tint: .green)
            }
            Text(speech.problem ?? (SpeechModel.isOnDevice(language)
                 ? "Speech is recognized on this device."
                 : "Speech is sent to Apple to be recognized. Avoid private details."))
                .font(.headline)
                .foregroundColor(speech.problem == nil ? .secondary : .orange)
        }
        .frame(maxWidth: 800)
        .onAppear { speech.text = store.inspection.note ?? "" }
    }

    private var review: some View {
        VStack(spacing: 16) {
            title("Check your answers", "Press a row to change it")
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(ChecklistItem.all.enumerated()), id: \.element.id) { index, item in
                        let s = store.inspection.summary(item)
                        let value = s.value.isEmpty ? "" : "\(s.value) \(item.number?.unit ?? "")"
                        reviewRow(item.title, [value, s.note].filter { !$0.isEmpty }.joined(separator: " · "),
                                  s.result, .edit(index))
                    }
                    reviewRow("Notes", store.inspection.note ?? "", "", .editNote)
                }
                .padding(4)
            }
            .frame(maxHeight: 548)
            button("Finish and save", .finish, tint: .green, height: 90)
        }
        .frame(maxWidth: 800)
    }

    private func reviewRow(_ name: String, _ detail: String, _ result: String, _ target: ChecklistTarget) -> some View {
        Button { press(target) } label: {
            HStack {
                Text(name)
                Spacer()
                Text(detail).foregroundStyle(.secondary)
                Text(result).bold().foregroundColor(result == "Not OK" ? .red : result == "OK" ? .green : .primary)
                    .frame(width: 110, alignment: .trailing)
            }
            .font(.title3)
            .lineLimit(1)
            .padding(.horizontal, 20)
            .frame(height: 52)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .overlay { outline(target) }
        .airTarget(target)
    }

    private var done: some View {
        VStack(spacing: 32) {
            Text("Saved").font(.system(size: 52, weight: .bold))
            Text(store.exported?.lastPathComponent ?? "").font(.title3).foregroundStyle(.secondary)
            Button { sharing = true } label: {
                Label("Share CSV", systemImage: "square.and.arrow.up").font(.title2).padding(12)
            }
            button("New inspection", .restart, tint: .green).frame(maxWidth: 520)
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 24) {
            switch store.inspection.step {
            case .start:
                Spacer()
                Button("Gesture playground", action: openPlayground).font(.headline)
            case .done:
                Spacer()
            case .question(let i), .reason(let i):
                button("Back", .back, tint: .gray, height: 72).frame(width: 150)
                ProgressView(value: Double(i), total: Double(ChecklistItem.all.count)).tint(.green).scaleEffect(y: 3)
                Text("\(i + 1) of \(ChecklistItem.all.count)").font(.title2.monospacedDigit().bold())
            case .note, .review:
                button("Back", .back, tint: .gray, height: 72).frame(width: 150)
                Spacer()
                Text(store.inspection.vehicle).font(.title2).lineLimit(1)
            }
        }
        .frame(minHeight: 72)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let problem = store.error ?? (camera.permissionDenied ? "Camera access is off. Turn it on in Settings, or use touch." : camera.message) {
                Text(problem).foregroundColor(.orange)
            }
            if paused {
                Text("Gestures paused. Hold ✋ to resume.").font(.title2.bold()).foregroundColor(.yellow)
            } else {
                Text((thumbTarget == nil ? "" : "Hold 👍 to accept    ") + "Point ☝️ and pinch 🤏 to press    Hold ✋ to pause")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.headline)
        .multilineTextAlignment(.center)
    }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(spacing: 12) {
            Text(text).font(.system(size: 48, weight: .bold)).minimumScaleFactor(0.6)
            Text(detail).font(.title2).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
    }

    /// A large button that works by touch and by pinch.
    private func button(_ text: String, _ target: ChecklistTarget, tint: Color, height: CGFloat = 110) -> some View {
        Button { press(target) } label: {
            Text(text)
                .font(.system(size: 34, weight: .bold))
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

    private func outline(_ target: ChecklistTarget, active: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: 24)
            .strokeBorder(active ? .green : .yellow, lineWidth: active || hovered == target ? 6 : 0)
            .allowsHitTesting(false)
    }

    private var cameraLayer: some View {
        ZStack {
            Color.black
            CameraPreview(camera: camera)
            Color.black.opacity(0.7)
            HandOverlay(points: camera.landmarks, frameSize: camera.frameSize).opacity(paused ? 0.15 : 0.5)
        }
    }

    private var pointerLayer: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear
                if !paused, let pointer = camera.pointer {
                    PointerView(pointer: pointer, frameSize: camera.frameSize,
                                isPinching: camera.isPinching, showsCoordinates: false)
                }
            }
            .onAppear { screen = geo.size }
            .onChange(of: geo.size) { screen = $0 }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var holdRing: some View {
        let progress = max(thumbHold.progress, palmHold.progress)
        if progress > 0 {
            Text(thumbHold.progress > 0 ? "👍" : "✋")
                .font(.system(size: 80))
                .frame(width: 180, height: 180)
                .background(.regularMaterial, in: Circle())
                .overlay {
                    Circle().trim(from: 0, to: progress)
                        .stroke(.green, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .allowsHitTesting(false)
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
