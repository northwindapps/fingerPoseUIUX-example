import XCTest
@testable import ipadCamera

final class InspectionTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func makeStore() -> InspectionStore { InspectionStore(folder: folder, exportFolder: folder) }

    private func answerAll(_ store: InspectionStore) {
        store.update { $0.begin() }
        for item in ChecklistItem.all {
            store.update { $0.answer(item.number == nil ? .ok : .number(item.id == "tread" ? 1.5 : 220)) }
        }
        XCTAssertEqual(store.inspection.step, .note)
        store.update { $0.finishNote() }
    }

    func testAnsweringEverythingLeadsToReview() {
        let store = makeStore()
        answerAll(store)
        XCTAssertEqual(store.inspection.step, .review)
        XCTAssertTrue(store.inspection.isComplete)
    }

    func testEditingFromReviewReturnsToReview() {
        let store = makeStore()
        answerAll(store)
        store.update { $0.edit(1) }
        XCTAssertEqual(store.inspection.step, .question(1))
        store.update { $0.askReason() }
        store.update { $0.answer(.notOK(reason: "Leaking")) }
        XCTAssertEqual(store.inspection.step, .review)
        XCTAssertEqual(store.inspection.answers["coolant"], .notOK(reason: "Leaking"))
        store.update { $0.edit(2) }
        store.update { $0.back() }
        XCTAssertEqual(store.inspection.step, .review)
    }

    func testBackKeepsAnswers() {
        let store = makeStore()
        store.update { $0.begin() }
        store.update { $0.answer(.ok) }
        store.update { $0.back() }
        XCTAssertEqual(store.inspection.step, .question(0))
        XCTAssertEqual(store.inspection.answers["oil"], .ok)
    }

    func testProgressSurvivesRelaunch() {
        let store = makeStore()
        store.inspection.vehicle = "Van 7"
        store.update { $0.begin() }
        store.update { $0.answer(.ok) }
        let reopened = makeStore()
        XCTAssertEqual(reopened.inspection.step, .question(1))
        XCTAssertEqual(reopened.inspection.vehicle, "Van 7")
        XCTAssertEqual(reopened.inspection.answers["oil"], .ok)
    }

    func testNumberStartsUnsetAndStaysInRange() throws {
        let store = makeStore()
        store.update { $0.begin() }
        while store.item?.number == nil { store.update { $0.answer(.ok) } }
        XCTAssertNil(store.draft, "an unmeasured value must not look measured")
        let spec = try XCTUnwrap(store.item?.number)
        XCTAssertEqual(spec.adjust(nil, bySteps: 1), 5.1, accuracy: 0.001)
        XCTAssertEqual(spec.adjust(5, bySteps: -999), 0)
        XCTAssertEqual(spec.adjust(5, bySteps: 999), 12)
    }

    func testMinimumDecidesResult() throws {
        let store = makeStore()
        answerAll(store)
        let tread = try XCTUnwrap(ChecklistItem.all.first { $0.id == "tread" })
        XCTAssertEqual(store.inspection.summary(tread).result, "Not OK")
        store.update { $0.edit(ChecklistItem.all.firstIndex { $0.id == "tread" }!) }
        store.update { $0.answer(.number(tread.number!.adjust(1.5, bySteps: 1))) }
        XCTAssertEqual(store.inspection.summary(tread).result, "OK", "exactly 1.6 passes")
    }

    func testFinishWritesCSV() throws {
        let store = makeStore()
        store.inspection.vehicle = "軽トラ \"A\", 2"
        answerAll(store)
        store.inspection.note = "左前タイヤ, \"worn\""
        store.finish()
        XCTAssertEqual(store.inspection.step, .done)
        let text = try String(contentsOf: XCTUnwrap(store.exported), encoding: .utf8)
        XCTAssertTrue(text.contains("\"軽トラ \"\"A\"\", 2\""))
        XCTAssertTrue(text.contains("\"Tire tread depth\",\"Not OK\",\"1.5\",\"mm\",\"Below 1.6 mm\""))
        XCTAssertEqual(text.components(separatedBy: "\r\n").count, ChecklistItem.all.count + 3)
        XCTAssertTrue(text.contains("\"Notes\",\"\",\"\",\"\",\"左前タイヤ, \"\"worn\"\"\""))
        XCTAssertEqual(makeStore().inspection.step, .start, "a finished inspection is not reopened")
    }

    func testNoteCanBeEditedFromReview() {
        let store = makeStore()
        answerAll(store)
        store.update { $0.editNote() }
        XCTAssertEqual(store.inspection.step, .note)
        store.inspection.note = "Check again Friday"
        XCTAssertEqual(makeStore().inspection.note, "Check again Friday", "notes are saved while speaking")
        store.update { $0.back() }
        XCTAssertEqual(store.inspection.step, .review)
    }

    func testInspectionSavedBeforeNotesStillOpens() throws {
        let old = #"{"vehicle":"Van 7","startedAt":0,"editing":false,"answers":{"oil":{"ok":{}}},"step":{"question":{"_0":1}}}"#
        try Data(old.utf8).write(to: folder.appendingPathComponent("inspection.json"))
        XCTAssertEqual(makeStore().inspection.step, .question(1))
        XCTAssertEqual(makeStore().inspection.vehicle, "Van 7")
    }

    func testTranscriptKeepsTextAcrossPauses() {
        var t = TranscriptBuilder(existing: "First.")
        t.update("left", endsSegment: false)
        t.update("left tire worn", endsSegment: true)
        XCTAssertEqual(t.text, "First. left tire worn")
        t.update("order", endsSegment: false)          // started over after a pause
        t.update("order a new one", endsSegment: true)
        XCTAssertEqual(t.text, "First. left tire worn order a new one")
        t.update("order a new one today", endsSegment: true)   // continued instead
        t.update("", endsSegment: true)
        XCTAssertEqual(t.text, "First. left tire worn order a new one today")
    }

    func testFinalCorrectionReplacesInsteadOfRepeating() {
        var t = TranscriptBuilder()
        t.update("two hot dogs", endsSegment: true)
        t.update("2 hotdogs", endsSegment: true)
        XCTAssertEqual(t.text, "2 hotdogs")
        t.update("2 hotdogs with onion", endsSegment: true)
        XCTAssertEqual(t.text, "2 hotdogs with onion")
    }

    func testPauseKeepsWhatWasSaidBefore() {
        var t = TranscriptBuilder()
        t.update("two cokes", endsSegment: true)
        t.update("two", endsSegment: false)
        t.update("two hot dogs", endsSegment: true)
        XCTAssertEqual(t.text, "two cokes two hot dogs")
        var u = TranscriptBuilder()
        u.update("two cokes", endsSegment: true)
        u.update("two hot dogs", endsSegment: true)   // no partial result in between
        XCTAssertEqual(u.text, "two cokes two hot dogs")
    }

    func testHoldFiresOnceUntilReleased() {
        var hold = HoldDetector(duration: 1)
        XCTAssertFalse(hold.update(isHeld: true, now: 10))
        XCTAssertFalse(hold.update(isHeld: true, now: 10.9))
        XCTAssertTrue(hold.update(isHeld: true, now: 11))
        XCTAssertFalse(hold.update(isHeld: true, now: 15), "one thumb must not answer the next question too")
        XCTAssertFalse(hold.update(isHeld: false, now: 16))
        XCTAssertFalse(hold.update(isHeld: true, now: 17))
        XCTAssertTrue(hold.update(isHeld: true, now: 18))
    }
}
