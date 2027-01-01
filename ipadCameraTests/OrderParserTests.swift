import XCTest
@testable import ipadCamera

final class OrderParserTests: XCTestCase {
    private let parser = OrderParser(menu: .sample)

    /// Writes lines like "2 Hot dog +Onion -Pickles" and compares them, with the words to check.
    private func check(_ text: String, _ lines: [String], guessed: [String] = [], unclear: [String] = [],
                       file: StaticString = #filePath, line: UInt = #line) {
        let order = parser.parse(text)
        let result = order.lines.map { line in
            (["\(line.quantity) \(line.item.name)"] + line.added.map { "+" + $0.name } + line.removed.map { "-" + $0.name })
                .joined(separator: " ")
        }
        XCTAssertEqual(result, lines, text, file: file, line: line)
        XCTAssertEqual(order.words(.guessed), guessed, "guessed: \(text)", file: file, line: line)
        XCTAssertEqual(order.words(.unclear), unclear, "unclear: \(text)", file: file, line: line)
    }

    func testQuantities() {
        check("a hot dog", ["1 Hot dog"])
        check("Hotdog please", ["1 Hot dog"])
        check("2 hot dogs and 3 Cokes", ["2 Hot dog", "3 Drink"])
        check("can I get three burgers, two fries and a soda", ["3 Burger", "2 Fries", "1 Drink"])
        check("I'd like a couple of hot dogs to go", ["2 Hot dog"])
        check("twenty one burgers", ["21 Burger"])
        check("two dozen hot dogs", ["24 Hot dog"])
        check("2x burger", ["2 Burger"])
        check("another hot dog", ["1 Hot dog"])
        check("two of the burgers", ["2 Burger"])
    }

    func testToppings() {
        check("hot dog with onion and ketchup", ["1 Hot dog +Onion +Ketchup"])
        check("hot dog with onion ketchup pickles and a drink", ["1 Hot dog +Onion +Ketchup +Pickles", "1 Drink"])
        check("two hot dogs with chili sauce", ["2 Hot dog +Chili sauce"])
        check("two chili dogs", ["2 Hot dog +Chili sauce"])
        check("chili onion dog", ["1 Hot dog +Chili sauce +Onion"])
        check("hot dog with a pickle", ["1 Hot dog +Pickles"])
        check("hot dog with onion fries", ["1 Hot dog +Onion", "1 Fries"])
        check("hot dog with everything but onions", ["1 Hot dog +Pickles +Ketchup +Mustard +Chili sauce -Onion"])
    }

    func testWithout() {
        check("burger no pickles", ["1 Burger -Pickles"])
        check("burger without onion and pickles", ["1 Burger -Onion -Pickles"])
        check("burger no onion or pickles with ketchup", ["1 Burger +Ketchup -Onion -Pickles"])
        check("burger hold the onions", ["1 Burger -Onion"])
        check("burger no onion and a coke", ["1 Burger -Onion", "1 Drink"])
        check("burger no onion ketchup", ["1 Burger +Ketchup -Onion"], guessed: ["ketchup"])
        check("burger no onion and ketchup", ["1 Burger -Onion -Ketchup"], guessed: ["ketchup"])
    }

    func testOneWith() {
        check("two hot dogs with onion and ketchup, one with no pickles, and a coke",
              ["2 Hot dog +Onion +Ketchup", "1 Hot dog -Pickles", "1 Drink"], guessed: ["one"])
        check("two hot dogs one with onion and one with ketchup",
              ["1 Hot dog +Onion", "1 Hot dog +Ketchup"], guessed: ["one", "one"])
        check("three hot dogs one with onion", ["2 Hot dog", "1 Hot dog +Onion"], guessed: ["one"])
        check("a hot dog and another one with onion", ["1 Hot dog", "1 Hot dog +Onion"], guessed: ["one"])
    }

    func testMisheardWordsAreMarked() {
        check("to hot dogs", ["2 Hot dog"], guessed: ["to"])
        check("hot dogs with onion", ["1 Hot dog +Onion"], guessed: ["hot", "dogs"])
        check("a hamburgar with musterd", ["1 Burger +Mustard"], guessed: ["hamburgar", "musterd"])
        check("two big burgers", ["2 Burger"], unclear: ["big"])
        check("two pizzas", [], unclear: ["two", "pizzas"])
        check("two three hot dogs", ["3 Hot dog"], unclear: ["two"])
        check("burger with extra onion", ["1 Burger +Onion"], unclear: ["extra"])
    }

    func testDoesNotOrderWhatWasNotAsked() {
        check("", [])
        check("onion", [], unclear: ["onion"])
        check("no fries", [], unclear: ["no", "fries"])
        check("a coke no two cokes", ["1 Drink", "2 Drink"], unclear: ["no"])
        check("one with onion", [], unclear: ["one", "onion"])
    }

    func testItemNumbers() {
        check("number one", ["1 Hot dog"])
        check("two number ones with 12 and 13", ["2 Hot dog +Pickles +Ketchup"])
        check("2 #1s with number 12, and a number 4", ["2 Hot dog +Pickles", "1 Drink"])
        check("3 number 2 no 12", ["3 Burger -Pickles"])
        check("No. 1 with 11", ["1 Hot dog +Onion"])
        check("# 2 without 11 or 12", ["1 Burger -Onion -Pickles"])
        check("number one with 11 12 and two number fours", ["1 Hot dog +Onion +Pickles", "2 Drink"])
        check("hot dog with onion and 12 fries", ["1 Hot dog +Onion", "12 Fries"])
        check("two number ones one with 12", ["1 Hot dog", "1 Hot dog +Pickles"], guessed: ["one"])
        check("12 hot dogs", ["12 Hot dog"])
    }

    func testUnclearNumbers() {
        check("number to", ["1 Burger"], guessed: ["number", "to"])
        check("number 99", [], unclear: ["number", "99"])
        check("number twenty one", [], unclear: ["number", "twenty", "one"])
        check("number ones", ["1 Hot dog"], guessed: ["number", "ones"])
        check("hot dog with 12 fries", ["1 Hot dog +Pickles", "1 Fries"], guessed: ["12"])
        check("hot dog with 3", ["1 Hot dog"], unclear: ["3"])
        check("one", [], unclear: ["one"])
    }

    func testSpeakingAgainAppends() {
        XCTAssertEqual(parser.parseLines("two hot dogs with onion\na coke\n\none burger").summary,
                       "Hot dog ×2  +Onion\nDrink ×1\nBurger ×1")
        XCTAssertEqual(parser.parseLines("").lines, [])
        let japanese = OrderParser(menu: .japaneseSample)
        XCTAssertEqual(japanese.parseLines("ホットドッグ\n2つのコーラ").summary, "ホットドッグ ×1\nドリンク ×2",
                       "the new quantity does not change the earlier item")
    }

    func testTotal() {
        XCTAssertEqual(parser.parse("two hot dogs with chili and pickles and a coke").cents, 2 * (350 + 50 + 25) + 200)
    }
}
