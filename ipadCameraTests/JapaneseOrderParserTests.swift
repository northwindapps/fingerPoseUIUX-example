import XCTest
@testable import ipadCamera

final class JapaneseOrderParserTests: XCTestCase {
    private let parser = OrderParser(menu: .japaneseSample)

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
        check("ホットドッグください", ["1 ホットドッグ"])
        check("ホットドッグ2つとコーラ3つお願いします", ["2 ホットドッグ", "3 ドリンク"])
        check("ホットドッグを二つ、ポテトを一つ", ["2 ホットドッグ", "1 ポテト"])
        check("ほっとどっぐふたつ", ["2 ホットドッグ"])
        check("ハンバーガー十二個", ["12 ハンバーガー"])
        check("ﾎｯﾄﾄﾞｯｸﾞ２本", ["2 ホットドッグ"])
        check("2つのホットドッグ", ["2 ホットドッグ"])
        check("ホットドッグとコーラを1つずつ", ["1 ホットドッグ", "1 ドリンク"])
        check("ホットドッグとコーラ2つずつ", ["2 ホットドッグ", "2 ドリンク"])
        check("えっとバーガー3つです", ["3 ハンバーガー"])
    }

    func testToppings() {
        check("ホットドッグ、玉ねぎとケチャップ入りで2つ", ["2 ホットドッグ +玉ねぎ +ケチャップ"])
        check("ホットドッグ2つ玉ねぎ抜きで、コーラ1つ", ["2 ホットドッグ -玉ねぎ", "1 ドリンク"])
        check("玉ねぎ抜きのホットドッグ1つ", ["1 ホットドッグ -玉ねぎ"])
        check("コーラ1つと玉ねぎ抜きのバーガー2つ", ["1 ドリンク", "2 ハンバーガー -玉ねぎ"])
        check("チリドッグ2つ", ["2 ホットドッグ +チリソース"])
        check("バーガー玉ねぎとピクルス抜き", ["1 ハンバーガー -玉ねぎ -ピクルス"])
        check("バーガーケチャップ入りピクルス抜きで", ["1 ハンバーガー +ケチャップ -ピクルス"])
        check("バーガー、ピクルスはなしでお願いします", ["1 ハンバーガー -ピクルス"])
        check("ホットドッグ全部のせ1つ", ["1 ホットドッグ +玉ねぎ +ピクルス +ケチャップ +マスタード +チリソース"])
        check("ホットドッグ玉ねぎ以外全部のせで",
              ["1 ホットドッグ +ピクルス +ケチャップ +マスタード +チリソース -玉ねぎ"])
    }

    func testOneOfThem() {
        check("ホットドッグ2つ、1つは玉ねぎ抜きで", ["1 ホットドッグ", "1 ホットドッグ -玉ねぎ"])
        check("ケチャップ入りのホットドッグ3つ、1つはピクルス抜き、コーラ1つ",
              ["2 ホットドッグ +ケチャップ", "1 ホットドッグ +ケチャップ -ピクルス", "1 ドリンク"])
        check("ホットドッグ2つ、1つは玉ねぎ、もう1つはケチャップ", ["1 ホットドッグ +玉ねぎ", "1 ホットドッグ +ケチャップ"])
        check("ホットドッグ2つ、2つともケチャップで", ["2 ホットドッグ +ケチャップ"])
    }

    func testMenuNumbers() {
        check("1番を2つ", ["2 ホットドッグ"])
        check("一番2つと4番1つ", ["2 ホットドッグ", "1 ドリンク"])
        check("1番、11番と12番入りで2つ", ["2 ホットドッグ +玉ねぎ +ピクルス"])
        check("2番12番抜き", ["1 ハンバーガー -ピクルス"])
        check("99番2つ", [], unclear: ["99番", "2つ"])
    }

    func testUnsureWordsAreMarked() {
        check("ホットトッグ2つ", ["2 ホットドッグ"], guessed: ["ホットトッグ"])
        check("ホットドッグとコーラ2つ", ["1 ホットドッグ", "2 ドリンク"], guessed: ["ホットドッグ"])
        check("バーガー玉ねぎ、ピクルス抜き", ["1 ハンバーガー +玉ねぎ -ピクルス"], guessed: ["玉ねぎ"])
        check("ホットドッグとトマト2つ", ["2 ホットドッグ"], unclear: ["トマト"])
        check("大きいホットドッグ1つ", ["1 ホットドッグ"], unclear: ["大きい"])
        check("コーラはいらない", [], unclear: ["コーラ", "はいらない"])
        check("ホットドッグ2つ、ポテトなし", ["2 ホットドッグ"], unclear: ["ポテト", "なし"])
        check("玉ねぎ抜き", [], unclear: ["玉ねぎ"])
        check("2つ", [], unclear: ["2つ"])
        check("", [])
    }

    func testBestGuess() {
        XCTAssertEqual(parser.bestGuess(["ほっとく2つ", "ホットドッグ2つ"]), 1)
        XCTAssertEqual(parser.bestGuess(["コーラ2つ", "コーラ3つ"]), 0)
    }

    func testPhrasesAreClearOrders() {
        let phrases = SpeechTest.phrases(for: .japaneseSample)
        XCTAssertEqual(phrases.count, 20)
        for phrase in phrases {
            XCTAssertFalse(parser.parse(phrase).needsCheck, phrase)
            XCTAssertFalse(parser.parse(phrase).lines.isEmpty, phrase)
        }
    }

    func testMenuInYenFromExcel() throws {
        let csv = "type,name,price\r\nitem,カキ氷,￥300\r\nitem,ガム,50円\r\ntopping,カム,0\r\n"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("excel.csv")
        try XCTUnwrap(csv.data(using: .shiftJIS)).write(to: file)   // what Excel writes in Japan
        let store = StandMenuStore(language: .japanese, folder: folder)
        try store.save(store.read(file).csv)
        XCTAssertNil(store.problem)
        XCTAssertEqual(store.menu.entries.map(\.name), ["カキ氷", "ガム", "カム"], "ガム and カム are different words")
        XCTAssertEqual(store.menu.price(store.menu.entries[0].cents), "¥300")
        store.select(.english)
        XCTAssertEqual(store.menu, .sample, "each language has its own menu")
        store.select(.japanese)
        XCTAssertEqual(store.menu.entries.count, 3)
        XCTAssertThrowsError(try StandMenu(csv: "type,name,price\nitem,水,1.50", language: .japanese))
    }

    func testTotal() {
        let order = parser.parse("ホットドッグ、チリソース入りで2つとコーラ1つ")
        XCTAssertEqual(StandMenu.japaneseSample.price(order.cents), "¥1000")
    }
}
