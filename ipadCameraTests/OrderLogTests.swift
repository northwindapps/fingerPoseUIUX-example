import XCTest
@testable import ipadCamera

final class OrderLogTests: XCTestCase {
    private var folder: URL!
    private var date = Date(timeIntervalSince1970: 1_798_790_400)   // 2027-01-01 08:00 UTC
    private let parser = OrderParser(menu: .sample)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func open() -> OrderLog { OrderLog(folder: folder, timeZone: TimeZone(identifier: "UTC")!, now: { self.date }) }

    func testNumbersContinueAfterRestartAndStartAgainNextDay() {
        let log = open()
        XCTAssertEqual(log.add(parser.parse("a hot dog"), language: .english).number, 1)
        XCTAssertEqual(log.add(parser.parse("a coke"), language: .english).number, 2)

        let reopened = open()
        XCTAssertEqual(reopened.orders, log.orders)
        XCTAssertEqual(reopened.add(parser.parse("fries"), language: .english).number, 3)

        date += 24 * 60 * 60
        XCTAssertEqual(reopened.add(parser.parse("fries"), language: .english).number, 1)
        XCTAssertEqual(reopened.orders.count, 1)
        date -= 24 * 60 * 60
        XCTAssertEqual(open().orders.count, 3, "the day before is kept")
    }

    func testTakingBackReusesTheNumberButCancellingDoesNot() {
        let log = open()
        log.add(parser.parse("a hot dog"), language: .english)
        log.takeBack(log.add(parser.parse("a coke"), language: .english))
        XCTAssertEqual(log.add(parser.parse("two cokes"), language: .english).number, 2)
        log.setCancelled(true, number: 2)
        XCTAssertEqual(log.add(parser.parse("fries"), language: .english).number, 3)
        XCTAssertEqual(log.totals.map(\.cents), [350 + 250])
        XCTAssertEqual(open().orders.map(\.isCancelled), [false, true, false])
        log.setCancelled(false, number: 2)
        XCTAssertEqual(log.totals.map(\.cents), [350 + 400 + 250])
    }

    func testCSVFile() throws {
        let log = open()
        log.add(parser.parse("two hot dogs with onion and chili no pickles and a coke"), language: .english)
        let japanese = OrderParser(menu: .japaneseSample)
        log.add(japanese.parse("ホットドッグ、玉ねぎ抜きで2つ"), language: .japanese)
        log.setCancelled(true, number: 1)
        XCTAssertNil(log.problem)
        XCTAssertEqual(log.csvFile.lastPathComponent, "orders-2027-01-01.csv")
        let expected = "\u{FEFF}" + [
            "order,time,status,quantity,item,with,without,amount,currency",
            "1,2027-01-01 08:00:00,cancelled,2,\"Hot dog\",\"Onion, Chili sauce\",\"Pickles\",8.00,USD",
            "1,2027-01-01 08:00:00,cancelled,1,\"Drink\",\"\",\"\",2.00,USD",
            "2,2027-01-01 08:00:00,sold,2,\"ホットドッグ\",\"\",\"玉ねぎ\",700,JPY", "",
        ].joined(separator: "\r\n")
        XCTAssertEqual(try Data(contentsOf: log.csvFile), Data(expected.utf8), log.csv)
    }

    func testDamagedFileIsKept() throws {
        let orders = folder.appendingPathComponent("Orders")
        try FileManager.default.createDirectory(at: orders, withIntermediateDirectories: true)
        try Data("oops".utf8).write(to: orders.appendingPathComponent("orders-2027-01-01.json"))
        let log = open()
        XCTAssertNotNil(log.problem)
        log.add(parser.parse("fries"), language: .english)
        let damaged = try FileManager.default.contentsOfDirectory(atPath: orders.path).filter { $0.contains("damaged") }
        XCTAssertEqual(damaged.count, 1)
    }

    func testFailedSaveIsReported() throws {
        try Data().write(to: folder.appendingPathComponent("Orders"))   // a file where the folder should be
        let log = open()
        log.add(parser.parse("fries"), language: .english)
        XCTAssertNotNil(log.problem)
        XCTAssertEqual(log.orders.count, 1)
    }
}
