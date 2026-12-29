import Foundation

struct ChecklistItem: Identifiable {
    struct NumberSpec {
        let unit: String
        let range: ClosedRange<Double>
        let step: Double
        let start: Double          // where adjusting begins; never recorded by itself
        let minimum: Double?       // below this the result is "Not OK"; nil only records the value
        let decimals: Int

        func format(_ value: Double) -> String { String(format: "%.\(decimals)f", value) }

        func adjust(_ value: Double?, bySteps steps: Int) -> Double {
            let moved = (((value ?? start) / step).rounded() + Double(steps)) * step
            return min(max(moved, range.lowerBound), range.upperBound)
        }
    }

    let id: String
    let title: String
    let hint: String
    var number: NumberSpec?

    /// Sample content. Replace it with your own checklist.
    static let all: [ChecklistItem] = [
        .init(id: "oil", title: "Engine oil level", hint: "Between the MIN and MAX marks"),
        .init(id: "coolant", title: "Coolant level", hint: "Between the MIN and MAX marks"),
        .init(id: "brakeFluid", title: "Brake fluid level", hint: "Between the MIN and MAX marks"),
        .init(id: "belts", title: "Belts and hoses", hint: "No cracks, wear or leaks"),
        .init(id: "battery", title: "Battery terminals", hint: "Tight and free of corrosion"),
        .init(id: "tread", title: "Tire tread depth", hint: "Lowest reading of all tires",
              number: .init(unit: "mm", range: 0...12, step: 0.1, start: 5, minimum: 1.6, decimals: 1)),
        .init(id: "pressure", title: "Tire pressure", hint: "Lowest reading of all tires",
              number: .init(unit: "kPa", range: 0...500, step: 5, start: 220, minimum: nil, decimals: 0)),
        .init(id: "lights", title: "Lights and indicators", hint: "All working"),
    ]

    static let reasons = ["Worn", "Leaking", "Damaged", "Low", "Missing", "Other"]
}

enum Answer: Codable, Equatable {
    case ok, notOK(reason: String), notApplicable, number(Double)
}

/// One inspection and where the user is in it: one question per step, then a review of everything.
struct Inspection: Codable, Equatable {
    enum Step: Codable, Equatable { case start, question(Int), reason(Int), note, review, done }

    var vehicle = ""
    var note: String?   // optional, so inspections saved by older versions still open
    private(set) var startedAt = Date()
    private(set) var answers: [String: Answer] = [:]
    private(set) var step = Step.start
    private var editing = false

    private var items: [ChecklistItem] { ChecklistItem.all }

    var isComplete: Bool { items.allSatisfy { answers[$0.id] != nil } }

    var isValid: Bool {
        switch step {
        case .question(let i), .reason(let i): return items.indices.contains(i)
        default: return true
        }
    }

    mutating func begin() {
        startedAt = Date()
        step = .question(0)
    }

    /// Records an answer and moves on.
    mutating func answer(_ answer: Answer) {
        let index: Int
        switch step {
        case .question(let i), .reason(let i): index = i
        default: return
        }
        answers[items[index].id] = answer
        if editing {
            editing = false
            step = .review
        } else if index + 1 == items.count {
            step = .note
        } else {
            step = .question(index + 1)
        }
    }

    mutating func askReason() {
        if case .question(let i) = step { step = .reason(i) }
    }

    mutating func edit(_ index: Int) {
        guard step == .review, items.indices.contains(index) else { return }
        editing = true
        step = .question(index)
    }

    mutating func editNote() {
        guard step == .review else { return }
        editing = true
        step = .note
    }

    mutating func finishNote() {
        guard step == .note else { return }
        editing = false
        step = .review
    }

    mutating func back() {
        switch step {
        case .question(let i):
            if editing { editing = false; step = .review } else { step = i == 0 ? .start : .question(i - 1) }
        case .reason(let i): step = .question(i)
        case .note:
            if editing { editing = false; step = .review } else { step = .question(items.count - 1) }
        case .review: step = .note
        case .start, .done: break
        }
    }

    mutating func finish() {
        if step == .review, isComplete { step = .done }
    }

    /// The result, value and note shown in the review and written to the CSV.
    func summary(_ item: ChecklistItem) -> (result: String, value: String, note: String) {
        switch answers[item.id] {
        case .ok: return ("OK", "", "")
        case .notOK(let reason): return ("Not OK", "", reason)
        case .notApplicable: return ("N/A", "", "")
        case .number(let value):
            guard let spec = item.number else { return ("Recorded", "\(value)", "") }
            guard let minimum = spec.minimum else { return ("Recorded", spec.format(value), "") }
            return value < minimum
                ? ("Not OK", spec.format(value), "Below \(spec.format(minimum)) \(spec.unit)")
                : ("OK", spec.format(value), "")
        case nil: return ("", "", "")
        }
    }

    var csv: String {
        let date = ISO8601DateFormatter()
        date.timeZone = .current
        var rows = [["Vehicle", "Started", "Item", "Result", "Value", "Unit", "Note"]]
        for item in items {
            let s = summary(item)
            rows.append([vehicle, date.string(from: startedAt), item.title, s.result, s.value,
                         s.value.isEmpty ? "" : item.number?.unit ?? "", s.note])
        }
        if let note, !note.isEmpty {
            rows.append([vehicle, date.string(from: startedAt), "Notes", "", "", "", note])
        }
        let lines = rows.map { $0.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",") }
        // The byte order mark makes Excel read non-English text correctly.
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}

/// Keeps the current inspection on disk, so closing the app loses nothing.
final class InspectionStore: ObservableObject {
    @Published var inspection: Inspection { didSet { if inspection != oldValue { save() } } }
    /// The number being adjusted. Nil until the user sets one, so an unmeasured value is never recorded.
    @Published var draft: Double?
    @Published private(set) var exported: URL?
    @Published private(set) var error: String?

    private let folder: URL
    private let exportFolder: URL
    private var file: URL { folder.appendingPathComponent("inspection.json") }

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
         exportFolder: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) {
        self.folder = folder
        self.exportFolder = exportFolder
        let saved = (try? Data(contentsOf: folder.appendingPathComponent("inspection.json")))
            .flatMap { try? JSONDecoder().decode(Inspection.self, from: $0) }
        // A finished inspection is already exported, so start fresh.
        if let saved, saved.isValid, saved.step != .done { inspection = saved } else { inspection = Inspection() }
        loadDraft()
    }

    var item: ChecklistItem? {
        switch inspection.step {
        case .question(let i), .reason(let i): return ChecklistItem.all[i]
        default: return nil
        }
    }

    func update(_ change: (inout Inspection) -> Void) {
        change(&inspection)
        loadDraft()
    }

    func finish() {
        guard inspection.step == .review, inspection.isComplete else { return }
        let name = DateFormatter()
        name.locale = Locale(identifier: "en_US_POSIX")
        name.dateFormat = "yyyy-MM-dd-HHmmss"
        let url = exportFolder.appendingPathComponent("inspection-\(name.string(from: Date())).csv")
        do {
            try Data(inspection.csv.utf8).write(to: url, options: .atomic)
            exported = url
            error = nil
            update { $0.finish() }
        } catch {
            self.error = "Could not save the CSV: \(error.localizedDescription)"
        }
    }

    func restart() {
        exported = nil
        update { $0 = Inspection() }
    }

    private func loadDraft() {
        draft = nil
        if let item, case .number(let value) = inspection.answers[item.id] { draft = value }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(inspection).write(to: file, options: .atomic)
            if error != nil { error = nil }
        } catch {
            self.error = "Could not save progress: \(error.localizedDescription)"
        }
    }
}

/// Fires once after a gesture has been held long enough. It must be released before it can fire again.
struct HoldDetector {
    let duration: TimeInterval
    private(set) var progress = 0.0
    private var start: TimeInterval?
    private var fired = false

    init(duration: TimeInterval) { self.duration = duration }

    mutating func update(isHeld: Bool, now: TimeInterval) -> Bool {
        guard isHeld else {
            start = nil
            fired = false
            progress = 0
            return false
        }
        guard !fired else { return false }
        let began = start ?? now
        start = began
        progress = min(1, (now - began) / duration)
        guard progress >= 1 else { return false }
        fired = true
        progress = 0
        return true
    }
}
