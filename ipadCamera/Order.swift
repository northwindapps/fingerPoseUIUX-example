import Foundation

struct MenuItem: Identifiable, Equatable {
    let id: String
    let emoji: String
    let name: String
    let cents: Int

    /// A made-up menu. Edit it to use your own.
    static let all: [MenuItem] = [
        .init(id: "burger", emoji: "🍔", name: "Burger", cents: 450),
        .init(id: "hotdog", emoji: "🌭", name: "Hot dog", cents: 350),
        .init(id: "fries", emoji: "🍟", name: "Fries", cents: 250),
        .init(id: "drink", emoji: "🥤", name: "Drink", cents: 200),
        .init(id: "icecream", emoji: "🍦", name: "Ice cream", cents: 300),
        .init(id: "donut", emoji: "🍩", name: "Donut", cents: 275),
    ]

    static func price(_ cents: Int) -> String { String(format: "$%d.%02d", cents / 100, cents % 100) }
}

struct Order: Equatable {
    /// Items in the order they were added, so Undo removes the latest one.
    private(set) var items: [MenuItem] = []
    private(set) var isPlaced = false

    var cents: Int { items.reduce(0) { $0 + $1.cents } }
    var total: String { MenuItem.price(cents) }

    func count(_ item: MenuItem) -> Int { items.filter { $0 == item }.count }

    mutating func add(_ item: MenuItem) { if !isPlaced { items.append(item) } }
    mutating func undo() { if !isPlaced, !items.isEmpty { items.removeLast() } }
    mutating func place() { if !items.isEmpty { isPlaced = true } }
}
