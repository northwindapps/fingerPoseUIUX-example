import Foundation

enum OrderLanguage: String, CaseIterable, Identifiable, Codable {
    case english = "en-US", japanese = "ja-JP"
    var id: String { rawValue }
    var title: String { self == .english ? "English" : "日本語" }
    var currency: String { self == .japanese ? "JPY" : "USD" }
    func price(_ cents: Int) -> String { self == .japanese ? "¥\(cents / 100)" : MenuItem.price(cents) }
    /// The price as a plain number, for spreadsheets.
    func amount(_ cents: Int) -> String {
        self == .japanese ? "\(cents / 100)" : String(format: "%d.%02d", cents / 100, cents % 100)
    }
    fileprivate var fileName: String { self == .english ? "menu.csv" : "menu-ja.csv" }
}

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
        let line: Int?
        init(_ message: String, line: Int? = nil) {
            self.message = message
            self.line = line
        }
        var errorDescription: String? { line.map { "Line \($0): " + message } ?? message }
    }

    let entries: [Entry]
    let language: OrderLanguage
    var items: [Entry] { entries.filter { $0.kind == .item } }
    var toppings: [Entry] { entries.filter { $0.kind == .topping } }

    /// Words for the recognizer to expect.
    var speechHints: [String] {
        items.flatMap(\.phrases) + toppings.flatMap(\.phrases)
            + entries.compactMap { $0.number.map { language == .japanese ? "\($0)番" : "number \($0)" } }
    }

    func price(_ cents: Int) -> String { language.price(cents) }

    /// Lowercase letters and digits only, so "Hot dog", "hot-dog" and "hotdog" are the same.
    static func key(_ text: String) -> String {
        var options: String.CompareOptions = [.caseInsensitive, .widthInsensitive]
        // In Japanese this would turn ガ into カ.
        if !text.unicodeScalars.contains(where: { $0.value >= 0x3000 }) { options.insert(.diacriticInsensitive) }
        let plain = text.folding(options: options, locale: Locale(identifier: "en_US")).precomposedStringWithCanonicalMapping
        return String(plain.lowercased().filter { $0.isLetter || $0.isNumber }.map(JapaneseOrderParser.katakana))
    }

    init(csv: String, language: OrderLanguage = .english) throws {
        self.language = language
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
                throw Problem("type must be item or topping.", line: row.line)
            }
            guard !Self.key(field(name)).isEmpty else { throw Problem("the name is missing.", line: row.line) }
            guard let cents = Self.cents(field(price)), language == .english || cents % 100 == 0 else {
                throw Problem("\"\(field(price))\" is not a price like \(language == .japanese ? "350" : "3.50").", line: row.line)
            }
            let others = aliases.map { field($0).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } } ?? []
            var entry = Entry(kind: kind, name: field(name), cents: cents, aliases: others.filter { !Self.key($0).isEmpty })
            if let text = number.map(field), !text.isEmpty {
                guard let value = Int(text), (1...99).contains(value) else {
                    throw Problem("number must be from 1 to 99.", line: row.line)
                }
                if let owner = numbers[value] {
                    throw Problem("\(entry.name) and \(owner) are both number \(value).", line: row.line)
                }
                numbers[value] = entry.name
                entry.number = value
            }
            for key in Set(entry.phrases.map(Self.key)) {
                if let owner = owners[key] {
                    throw Problem("\(entry.name) and \(owner) share the word \"\(key)\".", line: row.line)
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

    /// Exact, without going through floating point. Accepts "3.50", "$3.5", "3", "¥350" and "350円".
    static func cents(_ text: String) -> Int? {
        var number = text
        if let sign = number.first, "$¥￥".contains(sign) { number.removeFirst() }
        if number.hasSuffix("円") { number.removeLast() }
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

    static let japaneseSampleCSV = """
    number,type,name,price,also_heard_as
    1,item,ホットドッグ,350,ドッグ|ホットドック
    2,item,ハンバーガー,450,バーガー
    3,item,ポテト,250,フライドポテト|フライポテト
    4,item,ドリンク,200,コーラ|ソーダ|ジュース|飲み物
    11,topping,玉ねぎ,0,たまねぎ|玉葱|オニオン
    12,topping,ピクルス,30,
    13,topping,ケチャップ,0,
    14,topping,マスタード,0,からし
    15,topping,チリソース,50,チリ

    """
    static let japaneseSample = try! StandMenu(csv: japaneseSampleCSV, language: .japanese)
}

/// Keeps one menu for each language, menu.csv and menu-ja.csv, in Documents, where the owner can also edit it with the Files app.
final class StandMenuStore: ObservableObject {
    @Published private(set) var menu = StandMenu.sample
    @Published private(set) var problem: String?

    private let folder: URL
    private var language: OrderLanguage
    private var file: URL { folder.appendingPathComponent(language.fileName) }

    init(language: OrderLanguage = .english, folder: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) {
        self.folder = folder
        self.language = language
        reload()
    }

    func select(_ new: OrderLanguage) {
        language = new
        reload()
    }

    func reload() {
        let sample = language == .japanese ? StandMenu.japaneseSampleCSV : StandMenu.sampleCSV
        // Never show the other language's menu, even if this file has a mistake.
        if menu.language != language { menu = language == .japanese ? .japaneseSample : .sample }
        if !FileManager.default.fileExists(atPath: file.path) {
            try? sample.write(to: file, atomically: true, encoding: .utf8)
        }
        do {
            menu = try read(file).menu
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    /// Reads a file without using it yet.
    func read(_ url: URL) throws -> (csv: String, menu: StandMenu) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        // Excel in Japan saves CSV as Shift JIS.
        let shiftJIS = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosJapanese.rawValue)))
        guard let csv = String(data: data, encoding: .utf8)
                ?? (language == .japanese ? String(data: data, encoding: shiftJIS) : nil) else {
            throw StandMenu.Problem("Save the menu as \"CSV UTF-8\" and try again.")
        }
        return (csv, try StandMenu(csv: csv, language: language))
    }

    /// A sample menu to fill in. The mark at the start makes Excel read it as UTF-8.
    func writeTemplate(to folder: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let url = folder.appendingPathComponent(language.fileName.replacingOccurrences(of: "menu", with: "menu-template"))
        let sample = language == .japanese ? StandMenu.japaneseSampleCSV : StandMenu.sampleCSV
        let rows = sample.split(whereSeparator: \.isNewline).joined(separator: "\r\n") + "\r\n"
        try Data(("\u{FEFF}" + rows).utf8).write(to: url, options: .atomic)
        return url
    }

    /// Saves an edited or imported menu. A mistake is refused, and the current menu stays. A file that could not be read is kept under another name first.
    func save(_ csv: String) throws {
        let new = try StandMenu(csv: csv, language: language)
        if problem != nil, let old = try? Data(contentsOf: file) {
            try old.write(to: folder.appendingPathComponent(language.fileName.replacingOccurrences(of: ".csv", with: "-unread.csv")),
                          options: .atomic)
        }
        try Data(csv.utf8).write(to: file, options: .atomic)
        menu = new
        problem = nil
    }
}
