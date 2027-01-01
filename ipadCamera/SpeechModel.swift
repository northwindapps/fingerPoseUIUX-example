import AVFoundation
import Speech

/// Joins partial results into one text. The recognizer can start over after a pause,
/// which would otherwise erase what was said before it.
struct TranscriptBuilder {
    private var committed: String
    private var current = ""
    private var segmentEnded = false

    init(existing: String = "") { committed = existing }

    var text: String { Self.join(committed, current) }

    mutating func update(_ new: String, endsSegment: Bool) {
        if !new.isEmpty {
            if segmentEnded, !Self.continues(new, from: current) {
                committed = text
            }
            current = new
            segmentEnded = false
        }
        if endsSegment { segmentEnded = true }
    }

    /// Whether the new text is the old one again, corrected or longer, and not the start of something else.
    /// The final result often differs slightly, such as "2 hot dogs" for "two hot dogs".
    private static func continues(_ new: String, from old: String) -> Bool {
        let old = plain(old), new = plain(new)
        guard !old.isEmpty, new.count * 10 >= old.count * 7 else { return old.isEmpty }
        return OrderParser.distance(old, Array(new.prefix(old.count))) * 4 <= old.count
    }

    private static func plain(_ text: String) -> [Character] {
        text.split(separator: " ").flatMap { word -> [Character] in
            let key = StandMenu.key(String(word))
            return Array(OrderParser.numbers[key].map(String.init) ?? key)
        }
    }

    private static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty || b.isEmpty { return a + b }
        return a + (a.last!.isWhitespace ? "" : " ") + b
    }
}

/// Apple returns several guesses. With a parser, the one that fits the menu best is used.
struct GuessPicker {
    private let parser: OrderParser?
    /// What is already ordered, which toppings said alone are added to.
    var order: [OrderLine]
    private var firstText: TranscriptBuilder
    private var bestText: TranscriptBuilder

    init(existing: String = "", parser: OrderParser?, order: [OrderLine] = []) {
        self.parser = parser
        self.order = order
        firstText = TranscriptBuilder(existing: existing)
        bestText = firstText
    }

    /// What Apple thought was most likely.
    var first: String { firstText.text }
    var best: String { bestText.text }
    /// Up to three different orders this could be, best first.
    var choices: [OrderSuggestion] { parser?.suggestions(heard, order: order) ?? [] }
    private var heard: [String] = []

    mutating func update(_ result: SFSpeechRecognitionResult) {
        let others = result.transcriptions.map(\.formattedString)
        let first = result.bestTranscription.formattedString
        update([first] + others.filter { $0 != first }, endsSegment: result.speechRecognitionMetadata != nil)
    }

    mutating func update(_ guesses: [String], endsSegment: Bool) {
        firstText.update(guesses.first ?? "", endsSegment: endsSegment)
        // Each guess is judged with the words before it: "with onion" means nothing alone.
        let options = (guesses.isEmpty ? [""] : guesses).map { guess -> TranscriptBuilder in
            var option = bestText
            option.update(guess, endsSegment: endsSegment)
            return option
        }
        let texts = options.map(\.text), before = best
        bestText = options[parser?.bestGuess(texts) ?? 0]
        // The same answer can arrive again without its other guesses.
        if best != before || texts.count > 1 || heard.isEmpty { heard = [best] + texts.filter { $0 != best } }
    }
}

/// Turns speech into text. All members are used on the main thread.
final class SpeechModel: ObservableObject {
    @Published var text = ""
    @Published private(set) var isListening = false
    @Published private(set) var problem: String?
    /// True after the microphone stops, until the last words have arrived.
    @Published private(set) var isFinishing = false
    /// What may have been meant, best first. Set once speech has ended.
    @Published private(set) var choices: [OrderSuggestion] = []
    /// What was heard when it matched nothing on the menu.
    @Published private(set) var missed: String?

    /// How long the speaker must be quiet before a good match ends the speech by itself.
    private static let quiet: TimeInterval = 1.5
    /// How long before speech that matches nothing is dropped, so talk nearby does not mix with the next order.
    private static let forget: TimeInterval = 3
    private var restart: (() -> Void)?

    /// What is already ordered. It can change while listening.
    var order: [OrderLine] = [] { didSet { guesses.order = order } }

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var guesses = GuessPicker(parser: nil)
    private var startText = ""
    private var session = 0   // results from an older session are ignored

    /// True when audio in this language never leaves the device.
    static func isOnDevice(_ language: String) -> Bool {
        SFSpeechRecognizer(locale: Locale(identifier: language))?.supportsOnDeviceRecognition ?? false
    }

    static func limited(_ hints: [String]) -> [String] { Array(hints.prefix(100)) }   // Apple's advised limit

    func start(language: String, hints: [String] = [], parser: OrderParser? = nil) {
        guard !isListening else { return }
        cancel()
        restart = { [weak self] in self?.start(language: language, hints: hints, parser: parser) }
        problem = nil
        choices = []
        missed = nil
        let id = session
        SFSpeechRecognizer.requestAuthorization { status in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async {
                    guard id == self.session else { return }
                    guard status == .authorized, granted else {
                        self.problem = "Allow Microphone and Speech Recognition in Settings to use voice."
                        return
                    }
                    self.begin(language: language, hints: hints, parser: parser)
                }
            }
        }
    }

    /// Stops the microphone. The last words may still arrive a moment later.
    func stop() {
        guard isListening else { return }
        stopAudio()
        request?.endAudio()
        isFinishing = true
        let id = session
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, id == self.session, self.isFinishing else { return }
            self.finish()
        }
    }

    /// Offers what was heard. Anything arriving later is ignored, so the choices cannot change while picking.
    private func finish() {
        cancel()
        choices = text == startText ? [] : guesses.choices
        missed = choices.isEmpty ? text : nil
    }

    /// Ends the speech once what was said matches the menu well enough and nothing more is being said.
    private func stopWhenQuiet() {
        let id = session, heard = text
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.quiet) { [weak self] in
            guard let self, id == self.session, self.isListening, self.text == heard,
                  heard != self.startText, !self.guesses.choices.isEmpty else { return }
            self.stop()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.forget) { [weak self] in
            guard let self, id == self.session, self.isListening, self.text == heard, heard != self.startText else { return }
            self.cancel()
            self.text = self.startText
            self.restart?()
            self.missed = heard
        }
    }

    /// Replaces the text with a picked or corrected one, which late results must not overwrite.
    func use(_ new: String) {
        cancel()
        choices = []
        missed = nil
        text = new
    }

    /// Stops and ignores anything still arriving.
    func cancel() {
        session += 1
        if isListening { stopAudio() }
        isFinishing = false
        task?.cancel()
        task = nil
        request = nil
    }

    private func begin(language: String, hints: [String], parser: OrderParser?) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.isAvailable else {
            problem = "Speech recognition is not available now. Check the internet connection."
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = Self.limited(hints)
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audio.setActive(true, options: .notifyOthersOnDeactivation)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                problem = "No microphone available."
                releaseAudio()
                return
            }
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
            engine.prepare()
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            releaseAudio()
            problem = "Could not start the microphone: \(error.localizedDescription)"
            return
        }

        self.request = request
        guesses = GuessPicker(existing: text, parser: parser, order: order)
        startText = text
        isListening = true
        let id = session
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, id == self.session else { return }
                if let result {
                    self.guesses.update(result)
                    let before = self.text
                    self.text = self.guesses.best
                    if parser != nil, self.isListening, self.text != before { self.stopWhenQuiet() }
                }
                if error != nil || result?.isFinal == true {
                    // An error after the user stopped only means nothing more was heard.
                    if let error, self.isListening { self.problem = "Stopped listening: \(error.localizedDescription)" }
                    self.finish()
                }
            }
        }
    }

    private func stopAudio() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        releaseAudio()
        isListening = false
    }

    private func releaseAudio() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        try? audio.setCategory(.ambient)
    }
}
