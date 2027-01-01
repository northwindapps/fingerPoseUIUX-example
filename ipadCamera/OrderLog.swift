import Foundation

/// A confirmed order. Names and prices are copied, so changing the menu later does not change it.
struct SavedOrder: Codable, Equatable, Identifiable {
    struct Line: Codable, Equatable {
        let quantity: Int
        let item: String
        let added: [String]
        let removed: [String]
        let cents: Int
    }

    let number: Int
    let date: Date
    let language: OrderLanguage
    let lines: [Line]
    var isCancelled = false

    var id: Int { number }
    var cents: Int { lines.reduce(0) { $0 + $1.cents } }
}

/// The confirmed orders of one day, numbered from 1. Each change is written at once to Documents/Orders:
/// a JSON file that the app reads back, and a CSV for spreadsheets.
final class OrderLog: ObservableObject {
    @Published private(set) var orders: [SavedOrder] = []
    @Published private(set) var problem: String?
    @Published private(set) var day: String

    private let folder: URL
    private let now: () -> Date
    private let timeZone: TimeZone

    init(folder: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
         timeZone: TimeZone = .current, now: @escaping () -> Date = Date.init) {
        self.folder = folder.appendingPathComponent("Orders")
        self.timeZone = timeZone
        self.now = now
        day = ""
        openToday()
    }

    var csvFile: URL { folder.appendingPathComponent("orders-\(day).csv") }
    private var dataFile: URL { folder.appendingPathComponent("orders-\(day).json") }

    /// Starts a new list when the date has changed.
    func openToday() {
        let today = format("yyyy-MM-dd", now())
        guard today != day else { return }
        day = today
        orders = []
        problem = nil
        guard FileManager.default.fileExists(atPath: dataFile.path) else { return }
        do {
            orders = try JSONDecoder().decode([SavedOrder].self, from: Data(contentsOf: dataFile))
        } catch {
            // Keep the unreadable file, so that the next order does not write over it.
            let copy = folder.appendingPathComponent("orders-\(day)-damaged-\(Int(now().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: dataFile, to: copy)
            problem = "Earlier orders of today could not be read. The file was kept as \(copy.lastPathComponent)."
        }
    }

    @discardableResult
    func add(_ order: ParsedOrder, language: OrderLanguage) -> SavedOrder {
        openToday()
        let saved = SavedOrder(number: (orders.map(\.number).max() ?? 0) + 1, date: now(), language: language,
                               lines: order.lines.map {
                                   .init(quantity: $0.quantity, item: $0.item.name, added: $0.added.map(\.name),
                                         removed: $0.removed.map(\.name), cents: $0.cents)
                               })
        orders.append(saved)
        save()
        return saved
    }

    /// Takes back an order confirmed by mistake. Its number is used again.
    func takeBack(_ order: SavedOrder) {
        guard orders.last == order else { return }
        orders.removeLast()
        save()
    }

    /// A cancelled order stays in the list and the CSV, but is not counted as a sale.
    func setCancelled(_ isCancelled: Bool, number: Int) {
        guard let i = orders.firstIndex(where: { $0.number == number }) else { return }
        orders[i].isCancelled = isCancelled
        save()
    }

    /// Sales for each currency, without cancelled orders.
    var totals: [(language: OrderLanguage, count: Int, cents: Int)] {
        OrderLanguage.allCases.compactMap { language in
            let sold = orders.filter { $0.language == language && !$0.isCancelled }
            return sold.isEmpty ? nil : (language, sold.count, sold.reduce(0) { $0 + $1.cents })
        }
    }

    func time(_ order: SavedOrder) -> String { format("HH:mm", order.date) }

    /// One row for each item.
    var csv: String {
        func quote(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let rows = orders.flatMap { order in
            order.lines.map { line in
                ["\(order.number)", format("yyyy-MM-dd HH:mm:ss", order.date), order.isCancelled ? "cancelled" : "sold",
                 "\(line.quantity)", quote(line.item), quote(line.added.joined(separator: ", ")),
                 quote(line.removed.joined(separator: ", ")), order.language.amount(line.cents), order.language.currency]
                    .joined(separator: ",")
            }
        }
        // The mark at the start makes Excel read it as UTF-8.
        return "\u{FEFF}" + (["order,time,status,quantity,item,with,without,amount,currency"] + rows).joined(separator: "\r\n") + "\r\n"
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(orders).write(to: dataFile, options: .atomic)
            try Data(csv.utf8).write(to: csvFile, options: .atomic)
            problem = nil
        } catch {
            problem = "Orders could not be saved: \(error.localizedDescription)"
        }
    }

    /// Always the Western calendar, even when the device uses the Japanese one.
    private func format(_ pattern: String, _ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
