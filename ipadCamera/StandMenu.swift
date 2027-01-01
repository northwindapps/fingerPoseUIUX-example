import Foundation

/// What a stand sells, loaded from the owner's CSV.
struct StandMenu: Equatable {
    struct Entry: Identifiable, Equatable {
        enum Kind: String { case item, topping }
        let kind: Kind
        let name: String
        let cents: Int
        /// Other ways the name is said, or misheard.
        var aliases: [String] = []
        /// Said as "number 12". Missing only if all 99 are taken.
        var number: Int?

        var id: String { name }
        var phrases: [String] { [name] + aliases }
    }

    struct Problem: LocalizedError, Equatable {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    let entries: [Entry]
    var items: [Entry] { entries.filter { $0.kind == .item } }
    var toppings: [Entry] { entries.filter { $0.kind == .topping } }

    /// Lowercase letters and digits only, so "Hot dog", "hot-dog" and "hotdog" are the same.
    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    init(csv: String) throws {
        var rows = Self.rows(csv)
        guard !rows.isEmpty else { throw Problem("The menu file is empty.") }
        let header = rows.removeFirst().fields.map { $0.lowercased() }
        func column(_ name: String) throws -> Int {
            guard let index = header.firstIndex(of: name) else {
                throw Problem("The first line needs a \"\(name)\" column.")
            }
            return index
        }
        let type = try column("type"), name = try column("name"), price = try column("price")
        let aliases = header.firstIndex(of: "also_heard_as"), number = header.firstIndex(of: "number")

        var entries: [Entry] = []
        var owners: [String: String] = [:], numbers: [Int: String] = [:]
        for row in rows {
            func field(_ index: Int) -> String { index < row.fields.count ? row.fields[index] : "" }
            guard let kind = Entry.Kind(rawValue: field(type).lowercased()) else {
                throw Problem("Line \(row.line): type must be item or topping.")
            }
            guard !Self.key(field(name)).isEmpty else { throw Problem("Line \(row.line): the name is missing.") }
            guard let cents = Self.cents(field(price)) else {
                throw Problem("Line \(row.line): \"\(field(price))\" is not a price like 3.50.")
            }
            let others = aliases.map { field($0).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } } ?? []
            var entry = Entry(kind: kind, name: field(name), cents: cents, aliases: others.filter { !Self.key($0).isEmpty })
            if let text = number.map(field), !text.isEmpty {
                guard let value = Int(text), (1...99).contains(value) else {
                    throw Problem("Line \(row.line): number must be from 1 to 99.")
                }
                if let owner = numbers[value] {
                    throw Problem("Line \(row.line): \(entry.name) and \(owner) are both number \(value).")
                }
                numbers[value] = entry.name
                entry.number = value
            }
            for key in Set(entry.phrases.map(Self.key)) {
                if let owner = owners[key] {
                    throw Problem("Line \(row.line): \(entry.name) and \(owner) share the word \"\(key)\".")
                }
                owners[key] = entry.name
            }
            entries.append(entry)
        }
        guard entries.contains(where: { $0.kind == .item }) else { throw Problem("The menu has no items.") }
        // Number the rest. Toppings start at 11, so they are rarely mistaken for a quantity.
        for (kind, first) in [(Entry.Kind.item, 1), (.topping, 11)] {
            for i in entries.indices where entries[i].kind == kind && entries[i].number == nil {
                guard let free = (first...99).first(where: { numbers[$0] == nil }) else { break }
                numbers[free] = entries[i].name
                entries[i].number = free
            }
        }
        self.entries = entries
    }

    /// Exact, without going through floating point. Accepts "3.50", "$3.5" and "3".
    static func cents(_ text: String) -> Int? {
        let number = text.hasPrefix("$") ? String(text.dropFirst()) : text
        let parts = number.split(separator: ".", omittingEmptySubsequences: false)
        func digits(_ part: Substring) -> Bool { !part.isEmpty && part.allSatisfy { ("0"..."9").contains($0) } }
        guard (1...2).contains(parts.count), parts.allSatisfy(digits), parts[0].count <= 6,
              let whole = Int(parts[0]) else { return nil }
        guard parts.count == 2 else { return whole * 100 }
        guard parts[1].count <= 2, let fraction = Int(parts[1]) else { return nil }
        return whole * 100 + (parts[1].count == 1 ? fraction * 10 : fraction)
    }

    /// Splits CSV, including quoted fields. Blank lines are skipped but still counted.
    private static func rows(_ csv: String) -> [(line: Int, fields: [String])] {
        var rows: [(line: Int, fields: [String])] = []
        var fields: [String] = [], field = "", quoted = false, line = 1, start = 1
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        func endRow() {
            fields.append(trimmed(field))
            if fields.contains(where: { !$0.isEmpty }) { rows.append((start, fields)) }
            fields = []; field = ""
        }
        // Swift treats CRLF as a single character, so all line endings look alike here.
        let text = Array(csv.hasPrefix("\u{FEFF}") ? String(csv.dropFirst()) : csv)
        var i = 0
        while i < text.count {
            let c = text[i]
            if c.isNewline { line += 1 }
            if quoted {
                if c != "\"" { field.append(c) }
                else if i + 1 < text.count, text[i + 1] == "\"" { field.append(c); i += 1 }
                else { quoted = false }
            } else if c == "\"", trimmed(field).isEmpty { quoted = true; field = "" }
            else if c == "," { fields.append(trimmed(field)); field = "" }
            else if c.isNewline { endRow(); start = line }
            else { field.append(c) }
            i += 1
        }
        endRow()
        return rows
    }

    static let sampleCSV = """
    number,type,name,price,also_heard_as
    1,item,Hot dog,3.50,dog
    2,item,Burger,4.50,hamburger
    3,item,Fries,2.50,french fries|chips
    4,item,Drink,2.00,soda|coke|cola
    11,topping,Onion,0.00,
    12,topping,Pickles,0.25,
    13,topping,Ketchup,0.00,ketchap|catsup
    14,topping,Mustard,0.00,
    15,topping,Chili sauce,0.50,chili|chilli|chilli sauce|chili source

    """
    static let sample = try! StandMenu(csv: sampleCSV)
}

/// Keeps the menu as menu.csv in Documents, where the owner can also edit it with the Files app.
final class StandMenuStore: ObservableObject {
    @Published private(set) var menu = StandMenu.sample
    @Published private(set) var problem: String?

    private let file: URL

    init(folder: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) {
        file = folder.appendingPathComponent("menu.csv")
        reload()
    }

    func reload() {
        if !FileManager.default.fileExists(atPath: file.path) {
            try? StandMenu.sampleCSV.write(to: file, atomically: true, encoding: .utf8)
        }
        load(file, save: false)
    }

    /// A file with a mistake is refused, and the current menu stays.
    func importMenu(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        load(url, save: true)
    }

    func report(_ error: Error) { problem = error.localizedDescription }

    private func load(_ url: URL, save: Bool) {
        do {
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) else {
                throw StandMenu.Problem("Save the menu as \"CSV UTF-8\" and try again.")
            }
            let new = try StandMenu(csv: text)
            if save { try data.write(to: file, options: .atomic) }
            menu = new
            problem = nil
        } catch {
            report(error)
        }
    }
}
