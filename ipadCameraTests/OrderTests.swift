import XCTest
@testable import ipadCamera

final class OrderTests: XCTestCase {
    private let burger = MenuItem.all[0], hotdog = MenuItem.all[1]

    func testTotalAddsUp() {
        var order = Order()
        XCTAssertEqual(order.total, "$0.00")
        order.add(burger); order.add(burger); order.add(hotdog)
        XCTAssertEqual(order.count(burger), 2)
        XCTAssertEqual(order.total, "$12.50")
    }

    func testUndoRemovesLatest() {
        var order = Order()
        order.undo()
        order.add(burger); order.add(hotdog); order.undo()
        XCTAssertEqual(order.items, [burger])
    }

    func testPlacingLocksTheOrder() {
        var order = Order()
        order.place()
        XCTAssertFalse(order.isPlaced, "an empty order cannot be placed")
        order.add(burger); order.place(); order.add(hotdog); order.undo()
        XCTAssertTrue(order.isPlaced)
        XCTAssertEqual(order.total, "$4.50")
    }

}
