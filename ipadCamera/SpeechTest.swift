import AVFoundation
import Speech

/// Microphone processing. The setting shapes the recording itself, so each one needs its own recordings.
enum MicSetting: String, CaseIterable, Identifiable {
    case raw, processed
    var id: String { rawValue }
    var title: String { self == .raw ? "Raw (used now)" : "Apple processing" }
    var mode: AVAudioSession.Mode { self == .raw ? .measurement : .default }
}

enum SpeechEngine: String, CaseIterable {
    case device, server
    var title: String { self == .device ? "On device" : "Server" }
}

enum SpeechTest {
    /// Orders to read aloud, made from the owner's menu. Ones the parser is unsure about are left out.
    static func phrases(for menu: StandMenu) -> [String] {
        let parser = OrderParser(menu: menu)
        var seen = Set<String>()
        return (menu.language == .japanese ? japanese(menu) : english(menu))
            .filter { seen.insert($0).inserted && !parser.parse($0).needsCheck }
    }

    private static func japanese(_ menu: StandMenu) -> [String] {
        let items = menu.items, toppings = menu.toppings
        func item(_ i: Int) -> String { items[i % items.count].name }
        var all = ["\(item(0))を1つ", "\(item(0))を2つ", "\(item(1))を3つと\(item(2))を2つ", "\(item(3))を4つ",
                   "\(item(0))を5つ、\(item(2))を3つ、\(item(3))を6つ"]
        if !toppings.isEmpty {
            func top(_ i: Int) -> String { toppings[i % toppings.count].name }
            all += ["\(item(0))、\(top(0))入りで1つ", "\(item(0))、\(top(0))と\(top(1))入りで2つ", "\(item(1))、\(top(1))抜きで1つ",
                    "\(item(1))、\(top(0))と\(top(2))抜きで1つ", "\(top(4))入りの\(item(0))を1つと\(item(3))を1つ",
                    "\(item(0))、\(top(2))入りで2つと\(item(1))、\(top(3))入りで1つ", "\(item(0))、全部のせで1つ",
                    "\(item(1))、\(top(0))以外全部のせで1つ", "\(item(0))を2つ、1つは\(top(0))抜きで"]
        }
        let codes = items.compactMap(\.number), extras = toppings.compactMap(\.number)
        if !codes.isEmpty {
            func code(_ i: Int) -> String { "\(codes[i % codes.count])番" }
            all += ["\(code(0))を1つ", "\(code(1))を2つ", "\(code(2))と\(code(3))を1つずつ"]
            if !extras.isEmpty {
                func extra(_ i: Int) -> String { "\(extras[i % extras.count])番" }
                all += ["\(code(0))、\(extra(1))入りで1つ", "\(code(0))、\(extra(0))と\(extra(2))入りで2つ",
                        "\(code(1))、\(extra(1))抜きで1つ"]
            }
        }
        return all
    }

    private static func english(_ menu: StandMenu) -> [String] {
        let items = menu.items, toppings = menu.toppings
        func one(_ i: Int) -> String { items[i % items.count].name.lowercased() }
        func many(_ i: Int) -> String { one(i).hasSuffix("s") ? one(i) : one(i) + "s" }
        var all = ["one \(one(0))", "two \(many(0))", "three \(many(1)) and two \(many(2))", "four \(many(3))",
                   "five \(many(0)), three \(many(2)) and six \(many(3))"]
        if !toppings.isEmpty {
            func top(_ i: Int) -> String { toppings[i % toppings.count].name.lowercased() }
            all += ["one \(one(0)) with \(top(0))", "two \(many(0)) with \(top(0)) and \(top(1))",
                    "one \(one(1)) no \(top(1))", "one \(one(1)) without \(top(0)) or \(top(2))",
                    "one \(one(0)) with \(top(4)) and one \(one(3))",
                    "two \(many(0)) with \(top(2)) and one \(one(1)) with \(top(3))",
                    "one \(one(0)) with everything", "one \(one(1)) with everything but \(top(0))",
                    "one \(one(0)) with \(top(0)), one \(one(1)) with \(top(1)), and two \(many(3))"]
        }
        let codes = items.compactMap(\.number), extras = toppings.compactMap(\.number)
        if !codes.isEmpty {
            func code(_ i: Int) -> Int { codes[i % codes.count] }
            all += ["number \(code(0))", "two number \(code(1))s", "number \(code(2)) and number \(code(3))"]
            if !extras.isEmpty {
                func extra(_ i: Int) -> Int { extras[i % extras.count] }
                all += ["number \(code(0)) with \(extra(1))", "two number \(code(0))s with \(extra(0)) and \(extra(2))",
                        "number \(code(1)) no \(extra(1))"]
            }
        }
        return all
    }

    struct Result: Identifiable {
        let phrase: String
        let mic: MicSetting
        let engine: SpeechEngine
        var first = ""
        var best = ""
        var choices: [String] = []
        /// Set when recognition could not run. Such results are not counted as wrong.
        var problem: String?
        var firstIsRight = false
        var bestIsRight = false
        var choiceIsRight = false   // the best guess, or one of the choices
        var id: String { "\(mic.rawValue)/\(engine.rawValue)/\(phrase)" }

        init(phrase: String, mic: MicSetting, engine: SpeechEngine, heard: Heard, parser: OrderParser) {
            self.phrase = phrase
            self.mic = mic
            self.engine = engine
            switch heard {
            case .failed(let message): problem = message
            case .text(let first, let best, let choices):
                self.first = first
                self.best = best
                self.choices = choices
                let wanted = parser.parse(phrase).lines
                firstIsRight = parser.parse(first).lines == wanted
                bestIsRight = parser.parse(best).lines == wanted
                choiceIsRight = bestIsRight || choices.contains { parser.parse($0).lines == wanted }
            }
        }
    }

    enum Heard: Equatable { case text(first: String, best: String, choices: [String]), failed(String) }

    struct Score: Identifiable, Equatable {
        let mic: MicSetting, engine: SpeechEngine
        let count: Int, firstRight: Int, bestRight: Int, choiceRight: Int, failed: Int
        var id: String { mic.rawValue + engine.rawValue }
    }

    static func scores(_ results: [Result]) -> [Score] {
        MicSetting.allCases.flatMap { mic in
            SpeechEngine.allCases.compactMap { engine in
                let all = results.filter { $0.mic == mic && $0.engine == engine }
                guard !all.isEmpty else { return nil }
                let done = all.filter { $0.problem == nil }
                return Score(mic: mic, engine: engine, count: done.count, firstRight: done.filter(\.firstIsRight).count,
                             bestRight: done.filter(\.bestIsRight).count,
                             choiceRight: done.filter(\.choiceIsRight).count, failed: all.count - done.count)
            }
        }
    }

    static func csv(_ results: [Result], speaker: Int) -> String {
        func quote(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let rows = results.map { r in
            ["\(speaker)", r.mic.rawValue, r.engine.rawValue, quote(r.phrase), quote(r.first), quote(r.best), quote(r.choices.joined(separator: " | ")),
             r.problem == nil ? "\(r.firstIsRight)" : "", r.problem == nil ? "\(r.bestIsRight)" : "",
             r.problem == nil ? "\(r.choiceIsRight)" : "", quote(r.problem ?? "")]
                .joined(separator: ",")
        }
        return (["speaker,mic,engine,phrase,first_guess,best_guess,choices,first_right,best_right,choice_right,problem"] + rows)
            .joined(separator: "\n") + "\n"
    }
}

/// Records the phrases and runs every recording through each recognizer.
/// Files are kept in Documents/SpeechTest, where the Files app can show and delete them.
@MainActor
final class SpeechTestModel: ObservableObject {
    @Published var speaker = 1 { didSet { results = [] } }
    @Published var mic = MicSetting.raw
    @Published private(set) var recording: String?
    @Published private(set) var results: [SpeechTest.Result] = []
    @Published private(set) var progress: Double?
    @Published private(set) var problem: String?
    @Published private var changes = 0   // redraws the page when files change

    let menu: StandMenu
    let phrases: [String]
    private let parser: OrderParser
    private let root: URL
    private var recorder: AVAudioRecorder?
    private var run: Task<Void, Never>?

    init(menu: StandMenu, folder: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) {
        self.menu = menu
        parser = OrderParser(menu: menu)
        phrases = SpeechTest.phrases(for: menu)
        root = folder.appendingPathComponent("SpeechTest")
    }

    private var speakerFolder: URL { root.appendingPathComponent("speaker\(speaker)") }

    private func file(_ phrase: String, _ mic: MicSetting) -> URL {
        speakerFolder.appendingPathComponent(mic.rawValue)
            .appendingPathComponent(String(StandMenu.key(phrase).prefix(60)) + ".wav")
    }

    func isRecorded(_ phrase: String, _ mic: MicSetting) -> Bool {
        FileManager.default.fileExists(atPath: file(phrase, mic).path)
    }

    func recordedCount(_ mic: MicSetting) -> Int { phrases.filter { isRecorded($0, mic) }.count }

    // MARK: Recording

    func toggleRecording(_ phrase: String) {
        if recording == phrase { return stopRecording() }
        guard progress == nil else { return }
        stopRecording()
        problem = nil
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            Task { @MainActor in
                guard granted else { self.problem = "Allow Microphone in Settings."; return }
                self.record(phrase)
            }
        }
    }

    private func record(_ phrase: String) {
        let url = file(phrase, mic)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: mic.mode, options: .duckOthers)
            try audio.setActive(true, options: .notifyOthersOnDeactivation)
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            ])
            guard recorder.record() else { throw StandMenu.Problem("Could not start recording.") }
            self.recorder = recorder
            recording = phrase
            results.removeAll { $0.phrase == phrase && $0.mic == mic }
        } catch {
            problem = error.localizedDescription
            releaseAudio()
        }
    }

    func stopRecording() {
        guard let recorder else { return }
        recorder.stop()
        self.recorder = nil
        recording = nil
        changes += 1
        releaseAudio()
    }

    private func releaseAudio() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        try? audio.setCategory(.ambient)
    }

    func deleteRecordings() {
        stopRecording()
        results = []
        do {
            if FileManager.default.fileExists(atPath: speakerFolder.path) { try FileManager.default.removeItem(at: speakerFolder) }
        } catch { problem = error.localizedDescription }
        changes += 1
    }

    func leave() {
        stopRecording()
        run?.cancel()
    }

    // MARK: Comparing

    func compare(usingServer: Bool) {
        guard progress == nil else { return }
        stopRecording()
        problem = nil
        results = []
        progress = 0
        run = Task {
            await compareAll(usingServer: usingServer)
            progress = nil
        }
    }

    private func compareAll(usingServer: Bool) async {
        let status = await withCheckedContinuation { done in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) }
        }
        guard status == .authorized else { problem = "Allow Speech Recognition in Settings."; return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: menu.language.rawValue)) else {
            problem = "Speech recognition is not available."
            return
        }
        var engines: [SpeechEngine] = recognizer.supportsOnDeviceRecognition ? [.device] : []
        if usingServer { engines.append(.server) }
        guard !engines.isEmpty else { problem = "This device can only use the server."; return }

        let speaker = self.speaker
        var jobs: [(String, MicSetting, SpeechEngine)] = []
        for mic in MicSetting.allCases {
            for phrase in phrases where isRecorded(phrase, mic) { jobs += engines.map { (phrase, mic, $0) } }
        }
        for (i, (phrase, mic, engine)) in jobs.enumerated() {
            let heard = await FileRecognition().run(file(phrase, mic), with: recognizer, engine: engine,
                                                    hints: menu.speechHints, parser: parser)
            guard !Task.isCancelled, speaker == self.speaker else { return }
            results.append(.init(phrase: phrase, mic: mic, engine: engine, heard: heard, parser: parser))
            progress = Double(i + 1) / Double(jobs.count)
        }
        do {
            try SpeechTest.csv(results, speaker: speaker)
                .write(to: root.appendingPathComponent("results-speaker\(speaker)-\(menu.language.rawValue).csv"), atomically: true, encoding: .utf8)
        } catch { problem = "Could not save the results: \(error.localizedDescription)" }
    }
}

/// One recording through one recognizer. Results are collected the same way as live speech.
@MainActor
private final class FileRecognition {
    private var done: CheckedContinuation<SpeechTest.Heard, Never>?
    private var task: SFSpeechRecognitionTask?

    func run(_ url: URL, with recognizer: SFSpeechRecognizer, engine: SpeechEngine, hints: [String],
             parser: OrderParser) async -> SpeechTest.Heard {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.taskHint = .dictation
        request.contextualStrings = SpeechModel.limited(hints)
        request.requiresOnDeviceRecognition = engine == .device
        var guesses = GuessPicker(parser: parser)
        return await withCheckedContinuation { continuation in
            done = continuation
            task = recognizer.recognitionTask(with: request) { result, error in
                DispatchQueue.main.async {
                    if let result { guesses.update(result) }
                    if let error = error as NSError? {
                        // 1110 means no speech was heard, which is a wrong answer and not a failure.
                        let heardNothing = error.domain == "kAFAssistantErrorDomain" && error.code == 1110
                        self.finish(heardNothing ? .text(first: guesses.first, best: guesses.best, choices: guesses.choices.map(\.text))
                                    : .failed(error.localizedDescription))
                    } else if result?.isFinal == true {
                        self.finish(.text(first: guesses.first, best: guesses.best, choices: guesses.choices.map(\.text)))
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self.finish(.failed("No answer after 30 seconds.")) }
        }
    }

    private func finish(_ heard: SpeechTest.Heard) {
        guard let done else { return }
        self.done = nil
        done.resume(returning: heard)
        task?.cancel()
        task = nil
    }
}
