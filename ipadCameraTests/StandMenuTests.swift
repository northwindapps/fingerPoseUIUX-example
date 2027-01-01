import XCTest
@testable import ipadCamera

final class StandMenuTests: XCTestCase {
    func testReadsSpreadsheetExports() throws {
        let menu = try StandMenu(csv: "\u{FEFF}Name,Type,Price,also_heard_as\r\n\"Dog, \"\"big\"\"\",item,$3.5,hot dog|frank\r\n\r\nOnion,topping,0\r\n")
        XCTAssertEqual(menu.entries, [
            .init(kind: .item, name: "Dog, \"big\"", cents: 350, aliases: ["hot dog", "frank"], number: 1),
            .init(kind: .topping, name: "Onion", cents: 0, number: 11),
        ])
    }

    func testPrices() {
        XCTAssertEqual(StandMenu.cents("19.99"), 1999)
        XCTAssertEqual(StandMenu.cents("0.05"), 5)
        for bad in ["", "abc", "-1", "1.234", "1.", "1,50", "1.2.3", "99999999999999999999"] {
            XCTAssertNil(StandMenu.cents(bad), bad)
        }
    }

    func testNumbersFillTheGaps() throws {
        let menu = try StandMenu(csv: "type,name,price,number\ntopping,Onion,0,\nitem,Taco,3,\nitem,Nachos,4,1\ntopping,Salsa,0,11")
        XCTAssertEqual(menu.entries.map(\.number), [12, 2, 1, 11])
        for bad in ["item,A,1,0", "item,A,1,100", "item,A,1,x", "item,A,1,5\nitem,B,1,5"] {
            XCTAssertThrowsError(try StandMenu(csv: "type,name,price,number\n" + bad), bad)
        }
    }

    func testMistakesNameTheLine() {
        func message(_ rows: String) -> String? {
            do { _ = try StandMenu(csv: "type,name,price,also_heard_as\n" + rows); return nil }
            catch { return error.localizedDescription }
        }
        XCTAssertEqual(message("item,Burger,4\n\nitem,Fries,free"), "Line 4: \"free\" is not a price like 3.50.")
        XCTAssertEqual(message("food,Burger,4"), "Line 2: type must be item or topping.")
        XCTAssertEqual(message("item,,4"), "Line 2: the name is missing.")
        XCTAssertEqual(message("item,Burger,4\nitem,Hamburger,5,burger"),
                       "Line 3: Hamburger and Burger share the word \"burger\".")
        XCTAssertEqual(message("topping,Onion,0"), "The menu has no items.")
        XCTAssertThrowsError(try StandMenu(csv: ""))
        XCTAssertThrowsError(try StandMenu(csv: "type,name\nitem,Burger"))
    }

    func testStoreKeepsTheMenuWhenAnImportIsBad() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StandMenuStore(folder: folder)
        XCTAssertEqual(store.menu, .sample)

        let file = folder.appendingPathComponent("new.csv")
        try "type,name,price\nitem,Taco,3".write(to: file, atomically: true, encoding: .utf8)
        try store.save(store.read(file).csv)
        XCTAssertNil(store.problem)
        try "nonsense".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try store.read(file))
        XCTAssertThrowsError(try store.save("nonsense"))
        XCTAssertEqual(store.menu.entries.map(\.name), ["Taco"])
        XCTAssertEqual(StandMenuStore(folder: folder).menu.entries.map(\.name), ["Taco"], "the import is saved")
    }

    func testTemplateCanBeImported() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (language, name, sample) in [(OrderLanguage.english, "menu-template.csv", StandMenu.sample),
                                         (.japanese, "menu-template-ja.csv", .japaneseSample)] {
            let store = StandMenuStore(language: language, folder: folder)
            let file = try store.writeTemplate(to: folder)
            XCTAssertEqual(file.lastPathComponent, name)
            XCTAssertEqual(Array(try Data(contentsOf: file).prefix(3)), [0xEF, 0xBB, 0xBF])
            XCTAssertEqual(try store.read(file).menu, sample)
        }
    }
}
