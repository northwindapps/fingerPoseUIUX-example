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

/// Turns speech into text. All members are used on the main thread.
final class SpeechModel: ObservableObject {
    @Published var text = ""
    @Published private(set) var isListening = false
    @Published private(set) var problem: String?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var transcript = TranscriptBuilder()
    private var session = 0   // results from an older session are ignored

    /// True when audio in this language never leaves the device.
    static func isOnDevice(_ language: String) -> Bool {
        SFSpeechRecognizer(locale: Locale(identifier: language))?.supportsOnDeviceRecognition ?? false
    }

    /// Hints are words to expect, such as names on a menu.
    func start(language: String, hints: [String] = []) {
        guard !isListening else { return }
        cancel()
        problem = nil
        let id = session
        SFSpeechRecognizer.requestAuthorization { status in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async {
                    guard id == self.session else { return }
                    guard status == .authorized, granted else {
                        self.problem = "Allow Microphone and Speech Recognition in Settings to use voice."
                        return
                    }
                    self.begin(language: language, hints: hints)
                }
            }
        }
    }

    /// Stops the microphone. The last words may still arrive a moment later.
    func stop() {
        guard isListening else { return }
        stopAudio()
        request?.endAudio()
    }

    /// Stops and ignores anything still arriving.
    func cancel() {
        session += 1
        if isListening { stopAudio() }
        task?.cancel()
        task = nil
        request = nil
    }

    private func begin(language: String, hints: [String]) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.isAvailable else {
            problem = "Speech recognition is not available now. Check the internet connection."
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = Array(hints.prefix(100))   // Apple's advised limit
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
        transcript = TranscriptBuilder(existing: text)
        isListening = true
        let id = session
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, id == self.session else { return }
                if let result {
                    self.transcript.update(result.bestTranscription.formattedString,
                                           endsSegment: result.speechRecognitionMetadata != nil)
                    self.text = self.transcript.text
                }
                if error != nil || result?.isFinal == true {
                    // An error after the user stopped only means nothing more was heard.
                    if let error, self.isListening { self.problem = "Stopped listening: \(error.localizedDescription)" }
                    if self.isListening { self.stopAudio() }
                    self.task = nil
                    self.request = nil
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
