import SwiftUI

/// Staff read orders aloud, then the same recordings go through each recognizer.
struct SpeechTestView: View {
    @StateObject private var model: SpeechTestModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var usesServer = true
    @State private var confirmsDelete = false

    init(menu: StandMenu) { _model = StateObject(wrappedValue: SpeechTestModel(menu: menu)) }

    private var isBusy: Bool { model.progress != nil || model.recording != nil }

    var body: some View {
        NavigationView {
            List {
                setup
                scores
                phrases
            }
            .navigationTitle("Accuracy test")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Delete recordings", role: .destructive) { confirmsDelete = true }.disabled(isBusy)
                }
            }
            .alert("Delete all recordings of speaker \(model.speaker)?", isPresented: $confirmsDelete) {
                Button("Delete", role: .destructive) { model.deleteRecordings() }
                Button("Cancel", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
        .onChange(of: scenePhase) { if $0 == .background { model.stopRecording() } }
        .onDisappear { model.leave() }
    }

    private var setup: some View {
        Section {
            Picker("Speaker", selection: $model.speaker) { ForEach(1..<7) { Text("\($0)").tag($0) } }
                .pickerStyle(.segmented)
            Picker("Microphone", selection: $model.mic) {
                ForEach(MicSetting.allCases) { Text("\($0.title) · \(model.recordedCount($0))/\(model.phrases.count)").tag($0) }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Speaker and microphone")
        } footer: {
            Text("One number per person. To compare the microphone settings, read the same orders once with each.")
        }
        .disabled(isBusy)
    }

    private var scores: some View {
        Section {
            Toggle("Also test the server (sends these recordings to Apple)", isOn: $usesServer).disabled(isBusy)
            if let progress = model.progress {
                ProgressView("Comparing…", value: progress)
            } else {
                Button("Compare") { model.compare(usingServer: usesServer) }
                    .font(.title3.bold())
                    .disabled(isBusy || MicSetting.allCases.allSatisfy { model.recordedCount($0) == 0 })
            }
            ForEach(SpeechTest.scores(model.results)) { score in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(score.engine.title) · \(score.mic.title)").bold()
                    Text("Apple's first guess: \(score.firstRight)/\(score.count)")
                    Text("Best guess for the menu: \(score.bestRight)/\(score.count)")
                    Text("Right after picking from up to 3: \(score.choiceRight)/\(score.count)")
                    if score.failed > 0 { Text("\(score.failed) could not be tested").foregroundColor(.orange) }
                }
                .monospacedDigit()
            }
            if let problem = model.problem { Text(problem).foregroundColor(.orange) }
        } header: {
            Text("Orders understood correctly")
        } footer: {
            Text("An order is correct when every item, quantity and topping is right. Recordings and results are in the SpeechTest folder in the Files app.")
        }
    }

    private var phrases: some View {
        Section("Read aloud, the way you would at the stand") {
            ForEach(model.phrases, id: \.self) { phrase in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: model.isRecorded(phrase, model.mic) ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(.green)
                            .accessibilityLabel(model.isRecorded(phrase, model.mic) ? "Recorded" : "Not recorded")
                        Text(phrase).font(.title3)
                        Spacer()
                        Button(model.recording == phrase ? "■ Stop" : "● Record") { model.toggleRecording(phrase) }
                            .buttonStyle(.borderedProminent)
                            .tint(model.recording == phrase ? .red : .gray)
                            .disabled(model.progress != nil || (model.recording != nil && model.recording != phrase))
                    }
                    ForEach(model.results.filter { $0.phrase == phrase && $0.mic == model.mic }) { result in
                        Text(summary(result)).font(.footnote).foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    private func summary(_ result: SpeechTest.Result) -> String {
        if let problem = result.problem { return "⚠️ \(result.engine.title): \(problem)" }
        let best = "\(result.bestIsRight ? "✅" : "❌") \(result.engine.title): \(result.best.isEmpty ? "nothing heard" : result.best)"
        return result.first == result.best ? best : best + " (first guess: \(result.first))"
    }
}
