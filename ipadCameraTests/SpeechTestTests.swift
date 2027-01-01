import XCTest
@testable import ipadCamera

final class SpeechTestTests: XCTestCase {
    private let parser = OrderParser(menu: .sample)

    private func best(_ guesses: [String]) -> String { guesses[parser.bestGuess(guesses)] }

    func testBestGuessFitsTheMenu() {
        XCTAssertEqual(best(["to hot dogs", "two hot dogs"]), "two hot dogs")
        XCTAssertEqual(best(["two hot docks with union", "two hot dogs with onion"]), "two hot dogs with onion")
        XCTAssertEqual(best(["burger with catch up", "burger with ketchup"]), "burger with ketchup")
    }

    func testFirstGuessIsKeptWhenOthersAreNoBetter() {
        XCTAssertEqual(best(["two burgers", "three burgers"]), "two burgers")
        XCTAssertEqual(best(["two big burgers", "two burgers"]), "two big burgers", "a word must not disappear to look better")
        XCTAssertEqual(best(["two big burgers", ""]), "two big burgers")
        XCTAssertEqual(best([""]), "")
    }

    private func meant(_ guesses: String..., menu: StandMenu = .sample) -> [String] {
        let parser = OrderParser(menu: menu)
        return parser.suggestions(guesses).map { ParsedOrder(lines: $0.lines).summary }
    }

    func testUpToThreeDifferentOrdersAreOffered() {
        XCTAssertEqual(meant("two burgers", "2 burgers", "ten burgers", "three burgers", "four burgers"),
                       ["Burger ×2", "Burger ×10", "Burger ×3"], "the same order is offered once")
        XCTAssertEqual(meant("two burgers", "hello there"), ["Burger ×2"], "a clear order is still asked")
    }

    func testWordsLikeTheMenuAreOffered() {
        XCTAssertEqual(meant("two hot docks with union").first, "Hot dog ×2  +Onion")
        XCTAssertEqual(meant("friends").first, "Fries ×1")
        XCTAssertEqual(meant("ほっとどく2つ", menu: .japaneseSample).first, "ホットドッグ ×2")
        XCTAssertEqual(meant("ハンバーグ、玉ねぎ抜きで2つ", menu: .japaneseSample).first, "ハンバーガー ×2  −玉ねぎ")
    }

    /// Says each text in turn, always picking the first suggestion.
    private func order(_ texts: String..., menu: StandMenu = .sample) -> String {
        let parser = OrderParser(menu: menu)
        var all = ""
        for text in texts {
            guard let best = parser.suggestions([text], order: parser.parseLines(all).lines).first else { return "nothing for \(text)" }
            all = parser.adding(best, to: all)
        }
        return parser.parseLines(all).summary
    }

    func testToppingsAloneGoOntoTheLatestItem() {
        XCTAssertEqual(order("two hot dogs", "Ketchup and mustard."), "Hot dog ×2  +Ketchup +Mustard")
        XCTAssertEqual(order("two hot dogs with onion and a burger", "ketchup", "no pickles", "a coke"),
                       "Hot dog ×2  +Onion\nBurger ×1  +Ketchup −Pickles\nDrink ×1")
        XCTAssertEqual(order("a hot dog", "catch up and mustered"), "Hot dog ×1  +Ketchup +Mustard")
        XCTAssertEqual(order("two hot dogs", "one with onion"), "Hot dog ×1\nHot dog ×1  +Onion")
        XCTAssertEqual(order("a hot dog", "13 and 14", menu: .sample), "Hot dog ×1  +Ketchup +Mustard")
        XCTAssertEqual(order("ホットドッグ2つ", "ケチャップとマスタード", "玉ねぎ抜きで", menu: .japaneseSample),
                       "ホットドッグ ×2  +ケチャップ +マスタード −玉ねぎ")
        XCTAssertEqual(order("ホットドッグ2つ", "1つは玉ねぎ抜きで", menu: .japaneseSample), "ホットドッグ ×1\nホットドッグ ×1  −玉ねぎ")
    }

    func testToppingsAloneOfferOtherItemsToo() {
        XCTAssertEqual(meant("ketchup and mustard"),
                       ["Hot dog ×1  +Ketchup +Mustard", "Burger ×1  +Ketchup +Mustard", "Fries ×1  +Ketchup +Mustard"])
        let rows = parser.parseLines("two hot dogs and a burger\na coke").lines
        let offered = parser.suggestions(["ketchup"], order: rows)
        XCTAssertEqual(offered.map(\.row), [2, 1, 0], "the latest item first")
        XCTAssertEqual(parser.parseLines(parser.adding(offered[2], to: "two hot dogs and a burger\na coke")).summary,
                       "Hot dog ×2  +Ketchup\nBurger ×1\nDrink ×1")
    }

    func testDeletingARow() {
        let text = "two hot dogs with onion and a burger no pickles\na coke"
        func left(_ row: Int) -> String { parser.parseLines(parser.removing(row: row, from: text)).summary }
        XCTAssertEqual(left(0), "Burger ×1  −Pickles\nDrink ×1")
        XCTAssertEqual(left(1), "Hot dog ×2  +Onion\nDrink ×1")
        XCTAssertEqual(left(2), "Hot dog ×2  +Onion\nBurger ×1  −Pickles")
        XCTAssertEqual(parser.removing(row: 9, from: text), text)
        XCTAssertEqual(parser.removing(row: 0, from: "a coke"), "")
    }

    func testChangingAQuantity() {
        let text = "two hot dogs with onion and a burger no pickles\na coke"
        func changed(_ row: Int, _ by: Int) -> String? {
            parser.changing(row: row, by: by, in: text).map { parser.parseLines($0).summary }
        }
        XCTAssertEqual(changed(0, 1), "Hot dog ×3  +Onion\nBurger ×1  −Pickles\nDrink ×1")
        XCTAssertEqual(changed(0, -1), "Hot dog ×1  +Onion\nBurger ×1  −Pickles\nDrink ×1")
        XCTAssertNil(changed(1, -1), "the last one is removed with delete")
        XCTAssertNil(changed(9, 1))
        XCTAssertNil(parser.changing(row: 0, by: 1, in: "99 burgers"))
        let japanese = OrderParser(menu: .japaneseSample)
        XCTAssertEqual(japanese.changing(row: 0, by: 1, in: "ホットドッグ、玉ねぎ抜きで2つ").map { japanese.parseLines($0).summary },
                       "ホットドッグ ×3  −玉ねぎ")
    }

    func testToppingsFollowADeletionWhileListening() {
        var guesses = GuessPicker(parser: parser, order: parser.parseLines("a hot dog\na burger").lines)
        guesses.update(["ketchup"], endsSegment: true)
        XCTAssertEqual(guesses.choices.first?.row, 1)
        guesses.order = parser.parseLines("a hot dog").lines
        XCTAssertEqual(guesses.choices.first?.row, 0)
    }

    func testWrittenLinesReadBackTheSame() {
        for menu in [StandMenu.sample, .japaneseSample] {
            let parser = OrderParser(menu: menu), t = menu.toppings
            for item in menu.items {
                for (added, removed) in [([], []), ([t[0]], []), ([], [t[1]]), ([t[0], t[2], t[4]], [t[1], t[3]])] {
                    let line = OrderLine(item: item, quantity: 12, added: added, removed: removed)
                    XCTAssertEqual(parser.parse(parser.write(line)).lines, [line])
                    XCTAssertFalse(parser.parse(parser.write(line)).needsCheck, parser.write(line))
                }
            }
        }
    }

    func testNothingIsOfferedBelowTheThreshold() {
        XCTAssertEqual(meant("nice weather today"), [])
        XCTAssertEqual(meant("so he told me about the burger yesterday evening"), [], "one menu word in a conversation")
        XCTAssertEqual(meant("今日はいい天気ですね", menu: .japaneseSample), [])
        XCTAssertEqual(meant(""), [])
        XCTAssertEqual(meant(), [])
    }

    func testChoicesStayWhenTheSameAnswerComesAgain() {
        var guesses = GuessPicker(parser: parser)
        guesses.update(["two burgers", "ten burgers"], endsSegment: true)
        guesses.update(["two burgers"], endsSegment: true)
        XCTAssertEqual(guesses.choices.map(\.text), ["two burgers", "ten burgers"])
        guesses.update(["two burgers and a coke"], endsSegment: true)
        XCTAssertEqual(guesses.choices.map(\.text), ["two burgers and a coke"])
    }

    func testGuessesKeepWhatWasSaidBeforeAPause() {
        var guesses = GuessPicker(parser: parser)
        guesses.update(["a hot dog"], endsSegment: true)
        guesses.update(["with union", "with onion"], endsSegment: true)
        XCTAssertEqual(guesses.best, "a hot dog with onion")
        XCTAssertEqual(guesses.first, "a hot dog with union")
        guesses.update([], endsSegment: true)
        XCTAssertEqual(guesses.best, "a hot dog with onion")
    }

    func testWithoutAMenuTheFirstGuessIsUsed() {
        var guesses = GuessPicker(existing: "Note.", parser: nil)
        guesses.update(["to hot dogs", "two hot dogs"], endsSegment: true)
        XCTAssertEqual(guesses.best, "Note. to hot dogs")
    }

    func testPhrasesAreClearOrders() throws {
        let phrases = SpeechTest.phrases(for: .sample)
        XCTAssertEqual(phrases.count, 20)
        for phrase in phrases {
            XCTAssertFalse(parser.parse(phrase).needsCheck, phrase)
            XCTAssertFalse(parser.parse(phrase).lines.isEmpty, phrase)
        }
        let small = try StandMenu(csv: "type,name,price\nitem,Taco,3")
        XCTAssertFalse(SpeechTest.phrases(for: small).isEmpty)
    }

    func testScoresAndCSV() {
        func result(_ heard: SpeechTest.Heard) -> SpeechTest.Result {
            .init(phrase: "two hot dogs", mic: .raw, engine: .device, heard: heard, parser: parser)
        }
        let results = [result(.text(first: "to burgers", best: "2 hotdogs", choices: [])), result(.text(first: "", best: "", choices: ["a coke", "two hot dogs"])),
                       result(.failed("offline, \"again\""))]
        XCTAssertEqual(SpeechTest.scores(results),
                       [.init(mic: .raw, engine: .device, count: 2, firstRight: 0, bestRight: 1, choiceRight: 2, failed: 1)])
        let lines = SpeechTest.csv(results, speaker: 3).split(separator: "\n")
        XCTAssertEqual(lines[1], "3,raw,device,\"two hot dogs\",\"to burgers\",\"2 hotdogs\",\"\",false,true,true,\"\"")
        XCTAssertEqual(lines[3], "3,raw,device,\"two hot dogs\",\"\",\"\",\"\",,,,\"offline, \"\"again\"\"\"")
    }
}
