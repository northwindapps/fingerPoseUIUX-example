import Foundation

struct OrderLine: Equatable {
    let item: StandMenu.Entry
    var quantity: Int
    var added: [StandMenu.Entry] = []
    var removed: [StandMenu.Entry] = []

    var cents: Int { (item.cents + added.reduce(0) { $0 + $1.cents }) * quantity }

    mutating func add(_ topping: StandMenu.Entry) {
        removed.removeAll { $0 == topping }
        if !added.contains(topping) { added.append(topping) }
    }

    mutating func remove(_ topping: StandMenu.Entry) {
        added.removeAll { $0 == topping }
        if !removed.contains(topping) { removed.append(topping) }
    }
}

struct HeardWord: Equatable {
    enum Status: Int { case understood, guessed, unclear }
    let text: String
    var status = Status.understood
    /// A comma or similar comes before it, which matters in Japanese.
    var followsPause = false
}

/// Something that may have been meant.
struct OrderSuggestion: Equatable {
    let text: String
    /// The row of the order that this changes, or nil for something new.
    let row: Int?
    let lines: [OrderLine]
}

struct ParsedOrder: Equatable {
    var lines: [OrderLine] = []
    /// Everything that was said, so nothing is dropped without being shown.
    var words: [HeardWord] = []

    var cents: Int { lines.reduce(0) { $0 + $1.cents } }
    var needsCheck: Bool { words.contains { $0.status != .understood } }
    /// Such as "Hot dog ×2  +Onion −Pickles", one line for each.
    var summary: String {
        lines.map { line in
            ["\(line.item.name) ×\(line.quantity)", (line.added.map { "+" + $0.name } + line.removed.map { "−" + $0.name }).joined(separator: " ")]
                .filter { !$0.isEmpty }.joined(separator: "  ")
        }.joined(separator: "\n")
    }
    func words(_ status: HeardWord.Status) -> [String] { words.filter { $0.status == status }.map(\.text) }
}

/// Turns an order into lines by looking only for words on the menu.
/// The rules here are for English; a Japanese menu uses `JapaneseOrderParser`.
struct OrderParser {
    private typealias Entry = StandMenu.Entry

    private enum Token {
        case entry(Entry, plural: Bool)
        case number(Int), dozen, article, to
        case wrongCode   // "number 99" when there is no 99
        case with, no, without, and, or, everything
        case filler, unknown
    }
    private struct Piece { var token: Token; let words: Range<Int> }

    private let menu: StandMenu
    private let japanese: JapaneseOrderParser?
    private let phrases: [String: Entry]
    private let longestPhrase: Int
    private let codes: [Int: Entry]

    init(menu: StandMenu) {
        self.menu = menu
        japanese = menu.language == .japanese ? JapaneseOrderParser(menu: menu) : nil
        codes = Dictionary(menu.entries.compactMap { entry in entry.number.map { ($0, entry) } }) { first, _ in first }
        var exact: [String: Entry] = [:], variants: [String: Entry] = [:], shared = Set<String>()
        for entry in menu.entries {
            for phrase in entry.phrases { exact[StandMenu.key(phrase)] = entry }
        }
        for (key, entry) in exact {
            for variant in Self.variants(key) where exact[variant] == nil {
                if let other = variants[variant], other != entry { shared.insert(variant) }
                variants[variant] = entry
            }
        }
        for key in shared { variants[key] = nil }
        phrases = exact.merging(variants) { exact, _ in exact }
        // One extra, because "ketchup" can be heard as "catch up".
        longestPhrase = 1 + (menu.entries.flatMap(\.phrases).map { Self.split($0).count }.max() ?? 1)
    }

    /// Singular and plural forms.
    private static func variants(_ key: String) -> [String] {
        guard key.count > 2 else { return [] }
        var all = [key + "s", key + "es"]
        if key.hasSuffix("y") { all.append(key.dropLast() + "ies") }
        if key.hasSuffix("ies") { all.append(key.dropLast(3) + "y") }
        if key.hasSuffix("s"), !key.hasSuffix("ss") { all.append(String(key.dropLast())) }
        return all
    }

    private static func split(_ text: String) -> [String] {
        // "No. 1" and "# 1" become "#1", so that "No." is not taken as "without".
        text.replacingOccurrences(of: "\\bno\\.\\s*(?=\\d)|#\\s*", with: " #", options: [.regularExpression, .caseInsensitive])
            .split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" || $0 == "#") }
            .map(String.init)
            .filter { !StandMenu.key($0).isEmpty }
    }

    // MARK: - Words

    static let numbers: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "couple": 2, "another": 1,
    ]
    private static let fillers: Set<String> = [
        "i", "id", "ill", "im", "we", "wed", "well", "you", "me", "my", "can", "could", "may", "would", "will", "want",
        "get", "have", "like", "take", "give", "gimme", "need", "order", "please", "thanks", "thank", "hi", "hello", "hey",
        "the", "of", "some", "more", "just", "also", "then", "that", "thats", "is", "it", "its", "on", "in", "for", "here",
        "go", "um", "uh", "er", "ok", "okay", "yes", "yeah", "plain", "nothing", "all", "be",
    ]

    private static func control(_ key: String) -> Token {
        if let number = numbers[key] { return .number(number) }
        let digits = key.hasSuffix("x") ? String(key.dropLast()) : key
        if let number = Int(digits), (1...99).contains(number) { return .number(number) }
        switch key {
        case "a", "an": return .article
        case "dozen": return .dozen
        case "to", "too": return .to
        case "with", "add": return .with
        case "no", "hold", "dont": return .no
        case "without", "except", "but", "minus": return .without
        case "and", "plus": return .and
        case "or": return .or
        case "everything": return .everything
        default: return fillers.contains(key) ? .filler : .unknown
        }
    }

    /// Exact menu phrases first, then small spelling differences among the words left over.
    private func pieces(_ raw: [String], guessed: (Range<Int>) -> Void) -> [Piece] {
        let keys = raw.map(StandMenu.key)
        var exact: [Piece] = []
        var i = 0
        while i < keys.count {
            let match = longestMatch(keys, at: i) { phrases[$0] }
            if let code = code(raw, keys, at: i) {
                if code.isGuess { guessed(code.piece.words) }
                exact.append(code.piece)
                i = code.piece.words.upperBound
            } else if let (entry, range) = match {
                exact.append(Piece(token: token(entry, heard: keys[range].joined()), words: range))
                i = range.upperBound
            } else {
                exact.append(Piece(token: Self.control(keys[i]), words: i..<i + 1))
                i += 1
            }
        }

        var result: [Piece] = []
        i = 0
        while i < exact.count {
            guard case .unknown = exact[i].token else { result.append(exact[i]); i += 1; continue }
            var end = i
            while end < exact.count, case .unknown = exact[end].token { end += 1 }
            let start = exact[i].words.lowerBound
            let run = Array(keys[start..<exact[end - 1].words.upperBound])
            if let (entry, range) = longestMatch(run, at: 0, find: similar) {
                let words = start + range.lowerBound..<start + range.upperBound
                guessed(words)
                result.append(Piece(token: token(entry, heard: run[range].joined()), words: words))
                i += range.count
            } else {
                result.append(exact[i])
                i += 1
            }
        }
        return result
    }

    /// "number 12", "number ones" or "#12".
    private func code(_ raw: [String], _ keys: [String], at start: Int) -> (piece: Piece, isGuess: Bool)? {
        var i = start
        if ["number", "numbers", "num"].contains(keys[i]) { i += 1 } else if !raw[i].hasPrefix("#") { return nil }
        guard i < keys.count else { return nil }

        func value(_ key: String) -> Int? { Self.numbers[key] ?? Int(key) }
        let soundsLike = ["won": 1, "to": 2, "too": 2, "for": 4, "ate": 8]
        var number = value(keys[i]), plural = false
        if number == nil {
            for ending in ["s", "es"] where number == nil && keys[i].hasSuffix(ending) {
                number = value(String(keys[i].dropLast(ending.count)))
                plural = number != nil
            }
        }
        let isGuess = number == nil
        guard var found = number ?? soundsLike[keys[i]] else { return nil }
        // "twenty one" is two words.
        if Self.numbers[keys[i]] != nil, found >= 20, i + 1 < keys.count {
            let isPlural = keys[i + 1].hasSuffix("s") && Self.numbers[keys[i + 1]] == nil
            if let unit = Self.numbers[isPlural ? String(keys[i + 1].dropLast()) : keys[i + 1]], unit < 10 {
                found += unit
                plural = isPlural
                i += 1
            }
        }
        let token = codes[found].map { Token.entry($0, plural: plural) } ?? .wrongCode
        return (Piece(token: token, words: start..<i + 1), isGuess)
    }

    /// Toppings can be said as plain numbers, as in "with 12 and 13". Items cannot, because "2" is a quantity.
    private func readToppingNumbers(_ pieces: [Piece], guessed: (Range<Int>) -> Void) -> [Piece] {
        var pieces = pieces
        for i in pieces.indices.dropFirst() {
            guard case .number(let value) = pieces[i].token, let entry = codes[value], entry.kind == .topping else { continue }
            var isList = false
            switch pieces[i - 1].token {
            case .with, .no, .without: isList = true
            case .entry(let last, _): isList = last.kind == .topping && !leadsToItem(pieces, i + 1)
            case .and, .or:
                if i > 1, case .entry(let last, _) = pieces[i - 2].token {
                    isList = last.kind == .topping && !leadsToItem(pieces, i + 1)
                }
            default: break
            }
            guard isList else { continue }
            if leadsToItem(pieces, i + 1) { guessed(pieces[i].words) }   // "with 12 fries"
            pieces[i].token = .entry(entry, plural: false)
        }
        return pieces
    }

    /// Whether the toppings starting here run straight into an item.
    private func leadsToItem(_ pieces: [Piece], _ start: Int) -> Bool {
        for piece in pieces[start...] {
            guard case .entry(let entry, _) = piece.token else { return false }
            if entry.kind == .item { return true }
        }
        return false
    }

    private func longestMatch(_ keys: [String], at start: Int, find: (String) -> Entry?) -> (Entry, Range<Int>)? {
        for length in stride(from: min(longestPhrase, keys.count - start), to: 0, by: -1) {
            let range = start..<start + length
            if let entry = find(keys[range].joined()) { return (entry, range) }
        }
        return nil
    }

    private func token(_ entry: Entry, heard: String) -> Token {
        .entry(entry, plural: heard.hasSuffix("s") && !StandMenu.key(entry.name).hasSuffix("s"))
    }

    /// The one menu entry that is nearly spelled this way, if there is exactly one.
    private func similar(_ key: String) -> Entry? {
        guard key.count >= 5 else { return nil }
        let allowed = key.count >= 8 ? 2 : 1
        var best = allowed + 1
        var found: [Entry] = []
        for (phrase, entry) in phrases where phrase.count >= 5 && phrase.first == key.first
            && abs(phrase.count - key.count) <= allowed {
            let distance = Self.distance(Array(phrase), Array(key))
            if distance < best { best = distance; found = [entry] }
            else if distance == best, best <= allowed, !found.contains(entry) { found.append(entry) }
        }
        return found.count == 1 ? found[0] : nil
    }

    static func distance<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        var row = Array(0...b.count)
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let change = diagonal + (a[i - 1] == b[j - 1] ? 0 : 1)
                diagonal = row[j]
                row[j] = min(change, row[j] + 1, row[j - 1] + 1)
            }
        }
        return row[b.count]
    }

    /// Which guess fits the menu best. Guesses come most likely first, and that one wins a tie.
    func bestGuess(_ guesses: [String]) -> Int { ranked(guesses.map(parse)).first ?? 0 }

    /// Missing words count against a guess, so an unclear word is not hidden by leaving it out.
    private func ranked(_ orders: [ParsedOrder]) -> [Int] {
        let length = orders.first?.words.count ?? 0
        let penalties = orders.map { order in
            order.words.reduce(0) { $0 + $1.status.rawValue } + 2 * max(0, length - order.words.count)
        }
        return orders.indices.sorted { (penalties[$0], $0) < (penalties[$1], $1) }
    }

    // MARK: - Did you mean

    /// How much of what was said must match the menu before it is offered, from 0 to 1.
    static let threshold = 0.6
    /// How alike a word and a menu name must be for one to replace the other.
    private static let likeness = 0.55

    /// Up to three different orders this could be, best first. Words that are not on the menu are
    /// replaced by the menu names most like them. Empty when nothing passes the threshold.
    /// Toppings said alone, such as "ketchup and mustard", go onto an item of `order`, the latest first.
    func suggestions(_ guesses: [String], order: [OrderLine] = []) -> [OrderSuggestion] {
        let length = guesses.first.map { Self.length(parse($0).words) } ?? 0
        guard length > 0 else { return [] }
        let names = soundsOfMenu()
        // With nothing ordered yet, ask which item the toppings are for.
        let bases: [(row: Int?, line: OrderLine)] = order.isEmpty
            ? menu.items.prefix(3).map { (nil, OrderLine(item: $0, quantity: 1)) }
            : order.indices.reversed().prefix(3).map { ($0, order[$0]) }

        var found: [(suggestion: OrderSuggestion, score: Double)] = []
        for (rank, guess) in guesses.prefix(5).enumerated() {
            let penalty = Double(rank) * 0.01
            for (text, lines, score) in readings(guess, after: "", length: length, names) where score - penalty >= Self.threshold {
                found.append((OrderSuggestion(text: text, row: nil, lines: lines), score - penalty))
            }
            for (i, base) in bases.enumerated() {
                let start = write(base.line) + (japanese == nil ? " with " : "、")
                for (text, lines, score) in readings(guess, after: start, length: length, names) {
                    let score = score - penalty - Double(i) * 0.02
                    guard score >= Self.threshold, lines != [base.line], lines.allSatisfy({ $0.item == base.line.item }),
                          parse(text).lines.isEmpty else { continue }
                    found.append((OrderSuggestion(text: lines.map(write).joined(separator: "\n"), row: base.row, lines: lines), score))
                }
            }
        }
        var picked: [OrderSuggestion] = []
        for one in found.enumerated().sorted(by: { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }).map(\.element.suggestion)
        where picked.count < 3 && !picked.contains(where: { $0.lines == one.lines && $0.row == one.row }) {
            picked.append(one)
        }
        return picked
    }

    /// Ways to read a text that follows `start`, with how well each matches the menu, from 0 to 1.
    private func readings(_ text: String, after start: String, length: Int,
                          _ names: [(entry: Entry, sounds: [[[Character]]])]) -> [(text: String, lines: [OrderLine], score: Double)] {
        let skipped = start.isEmpty ? 0 : parse(start).words.count
        let words = Array(parse(start + text).words.dropFirst(skipped))
        let own = Self.length(words)
        guard own > 0 else { return [] }
        // Words missing from a guess count against it, so an unclear word is not hidden by leaving it out.
        let missing = Double(max(0, length - own)) / Double(length)
        return variations(text, words, names).compactMap { text, loss in
            let order = parse(start + text)
            guard !order.lines.isEmpty else { return nil }
            let unsure = order.words.dropFirst(skipped).reduce(0.0) { sum, word in
                sum + Double(Self.length([word])) * (word.status == .unclear ? 1 : word.status == .guessed ? 0.3 : 0)
            }
            return (text, order.lines, 1 - (unsure + loss) / Double(own) - missing)
        }
    }

    /// An order line as it could be said, which reads back as the same line.
    func write(_ line: OrderLine) -> String {
        let added = line.added.map(\.name), removed = line.removed.map(\.name)
        if japanese != nil {
            return line.item.name + (added.isEmpty ? "" : "、" + added.joined(separator: "と") + "入り")
                + (removed.isEmpty ? "" : "、" + removed.joined(separator: "と") + "抜き") + "、\(line.quantity)つ"
        }
        return "\(line.quantity) \(line.item.name)" + (added.isEmpty ? "" : " with " + added.joined(separator: " and "))
            + (removed.isEmpty ? "" : " without " + removed.joined(separator: " or "))
    }

    /// The order text with a picked suggestion added, or put in place of the row it changes.
    func adding(_ suggestion: OrderSuggestion, to text: String) -> String {
        if let row = suggestion.row { return replacing(row: row, with: suggestion.text, in: text) }
        return (text.split(whereSeparator: \.isNewline).map(String.init) + [suggestion.text]).joined(separator: "\n")
    }

    func removing(row: Int, from text: String) -> String { replacing(row: row, with: nil, in: text) }

    /// Nil when the quantity would leave 1 to 99; deleting is a separate button.
    func changing(row: Int, by change: Int, in text: String) -> String? {
        let rows = parseLines(text).lines
        guard rows.indices.contains(row) else { return nil }
        var line = rows[row]
        line.quantity += change
        guard (1...99).contains(line.quantity) else { return nil }
        return replacing(row: row, with: write(line), in: text)
    }

    /// Only the line of text that holds the row is rewritten, one item on each line.
    private func replacing(row: Int, with new: String?, in text: String) -> String {
        var result: [String] = [], first = 0
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            let rows = parse(line).lines
            if (first..<first + rows.count).contains(row) {
                result += rows.enumerated().compactMap { first + $0.offset == row ? new : write($0.element) }
            } else {
                result.append(line)
            }
            first += rows.count
        }
        return result.joined(separator: "\n")
    }

    private struct Swap { let words: Range<Int>; let name: String; let alike: Double; let length: Int }

    /// The text itself, and with unsure words replaced. `loss` is how much of the replaced words did not match.
    private func variations(_ text: String, _ words: [HeardWord],
                            _ names: [(entry: Entry, sounds: [[[Character]]])]) -> [(text: String, loss: Double)] {
        var swaps: [Swap] = []
        for start in words.indices where words[start].status != .understood {
            for end in start + 1...min(start + 3, words.count) {
                guard words[start..<end].allSatisfy({ $0.status != .understood }) else { break }
                let heard = sounds(words[start..<end].map(\.text).joined())
                for (entry, sounds) in names {
                    let alike = heard.indices.flatMap { way in sounds.map { Self.alike(heard[way], $0[way]) } }.max() ?? 0
                    if alike >= Self.likeness {
                        swaps.append(Swap(words: start..<end, name: entry.name, alike: alike, length: Self.length(words[start..<end])))
                    }
                }
            }
        }
        swaps.sort { $0.alike > $1.alike }
        /// Adds the best swaps that do not touch the ones already there.
        func fill(_ first: [Swap]) -> [Swap] {
            swaps.reduce(into: first) { chosen, swap in
                if !chosen.contains(where: { $0.words.overlaps(swap.words) }) { chosen.append(swap) }
            }
        }
        let plans = [[], fill([])] + swaps.prefix(12).map { fill([$0]) }
        return plans.map { plan in
            guard !plan.isEmpty else { return (text, 0) }
            var result = "", i = 0
            while i < words.count {
                let swap = plan.first { $0.words.lowerBound == i }
                let gap = japanese == nil ? " " : words[i].followsPause ? "、" : ""
                result += (result.isEmpty ? "" : gap) + (swap?.name ?? words[i].text)
                i = swap?.words.upperBound ?? i + 1
            }
            return (result, plan.reduce(0) { $0 + (1 - $1.alike) * Double($1.length) })
        }
    }

    private static func length<S: Sequence>(_ words: S) -> Int where S.Element == HeardWord {
        words.reduce(0) { $0 + StandMenu.key($1.text).count }
    }

    private static func alike(_ a: [Character], _ b: [Character]) -> Double {
        let longest = max(a.count, b.count)
        guard min(a.count, b.count) > 2 else { return a == b ? 1 : 0 }
        return 1 - Double(distance(a, b)) / Double(longest)
    }

    private func soundsOfMenu() -> [(entry: Entry, sounds: [[[Character]]])] {
        menu.entries.map { entry in
            let keys = japanese == nil ? phrases.filter { $0.value == entry }.map(\.key) : entry.phrases
            return (entry, keys.map(sounds))
        }
    }

    /// How a word is written and, in Japanese, also how it is read, because 玉木 and 玉ねぎ sound more alike than they look.
    private func sounds(_ text: String) -> [[Character]] {
        let written = Array(StandMenu.key(text))
        return japanese == nil ? [written] : [written, Array(Self.reading(text))]
    }

    private static func reading(_ text: String) -> String {
        let string = text as CFString
        let tokenizer = CFStringTokenizerCreate(nil, string, CFRangeMake(0, CFStringGetLength(string)),
                                                kCFStringTokenizerUnitWord, Locale(identifier: "ja_JP") as CFLocale)
        var result = ""
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
                result += latin.lowercased()
            }
        }
        return result
    }

    // MARK: - Meaning

    /// An order built up over several times of speaking, one on each line. Lines are read separately,
    /// so a number at the start of one cannot change the item at the end of another.
    func parseLines(_ text: String) -> ParsedOrder {
        text.split(whereSeparator: \.isNewline).map { parse(String($0)) }.reduce(into: ParsedOrder()) { all, one in
            all.lines += one.lines
            all.words += one.words
        }
    }

    func parse(_ text: String) -> ParsedOrder {
        if let japanese { return japanese.parse(text) }
        let raw = Self.split(text)
        var order = ParsedOrder(words: raw.map { HeardWord(text: $0) })
        func mark(_ words: Range<Int>, _ status: HeardWord.Status) {
            for i in words where order.words[i].status.rawValue < status.rawValue { order.words[i].status = status }
        }
        let all = pieces(raw) { mark($0, .guessed) }
        // Fillers mean nothing, so they must not separate words that belong together.
        let spoken = all.filter { if case .filler = $0.token { return false } else { return true } }
        let pieces = readToppingNumbers(spoken) { mark($0, .guessed) }

        var count: (value: Int, words: Range<Int>, isArticle: Bool)?
        var negation: (piece: Piece, strong: Bool, used: Bool)?
        var joined = false, joinedByOr = false
        var waiting: [(topping: Entry, words: Range<Int>)] = []   // "two chili hot dogs"

        func dropCount() {
            if let count, !count.isArticle { mark(count.words, .unclear) }
            count = nil
        }
        func endNegation() {
            if let negation, !negation.used { mark(negation.piece.words, .unclear) }
            negation = nil
        }
        /// "one with onion": one more of the last item, or one of several just ordered without toppings.
        func repeatItem() {
            guard let number = count, !number.isArticle else { count = nil; return }
            guard let last = order.lines.last else { return dropCount() }
            count = nil
            mark(number.words, .guessed)
            // Plain ones are kept just before those already taken out of them.
            let plain = order.lines.lastIndex { $0.item == last.item && $0.added.isEmpty && $0.removed.isEmpty }
            if let plain, order.lines[plain...].allSatisfy({ $0.item == last.item }), order.lines[plain].quantity >= number.value,
               splitting || order.lines[plain].quantity > 1 {
                splitting = true
                order.lines[plain].quantity -= number.value
                if order.lines[plain].quantity == 0 { order.lines.remove(at: plain); splitting = false }
            }
            order.lines.append(OrderLine(item: last.item, quantity: number.value))
        }
        var splitting = false

        for (i, piece) in pieces.enumerated() {
            let next = i + 1 < pieces.count ? pieces[i + 1].token : nil
            switch piece.token {
            case .article:
                if count == nil { count = (1, piece.words, true) }
                endNegation()
            case .number(let value):
                endNegation()
                if let old = count, !old.isArticle, old.value >= 20, old.value % 10 == 0, value < 10 {
                    count = (old.value + value, old.words.lowerBound..<piece.words.upperBound, false)
                } else {
                    // "another one" and "one couple" say the same thing twice; "two three" does not.
                    if count?.value != value { dropCount() }
                    count = (value, piece.words, false)
                }
            case .dozen:
                endNegation()
                count = ((count?.value ?? 1) * 12, piece.words, false)
            case .to:
                // "two" is often heard as "to".
                if case .entry(let entry, let plural)? = next, entry.kind == .item, count == nil {
                    if plural { count = (2, piece.words, false) }
                    mark(piece.words, plural ? .guessed : .unclear)
                }
            case .with:
                endNegation()
                repeatItem()
            case .no, .without:
                endNegation()
                repeatItem()
                if case .without = piece.token { negation = (piece, true, false) } else { negation = (piece, false, false) }
            case .and, .or:
                joined = true
                if case .or = piece.token { joinedByOr = true }
                continue
            case .everything:
                endNegation()
                dropCount()
                if order.lines.isEmpty { mark(piece.words, .unclear) }
                else { for topping in menu.toppings { order.lines[order.lines.count - 1].add(topping) } }
            case .entry(let entry, let plural) where entry.kind == .item:
                if let active = negation, !active.used, count == nil {
                    // "no fries" is not an order for fries.
                    mark(active.piece.words.lowerBound..<piece.words.upperBound, .unclear)
                    negation = nil
                    waiting = []
                    break
                }
                endNegation()
                if count == nil, plural { mark(piece.words, .guessed) }   // "hot dogs", but how many?
                var line = OrderLine(item: entry, quantity: count?.value ?? 1)
                waiting.forEach { line.add($0.topping) }
                order.lines.append(line)
                waiting = []
                count = nil
                splitting = false
            case .entry(let topping, _):
                if negation == nil, !waiting.isEmpty || ((count != nil || order.lines.isEmpty) && leadsToItem(pieces, i)) {
                    waiting.append((topping, piece.words))
                    break
                }
                dropCount()
                guard !order.lines.isEmpty else {
                    mark(piece.words, .unclear)
                    endNegation()
                    break
                }
                let last = order.lines.count - 1
                if let active = negation, !active.used || active.strong || joined {
                    // "no onion and ketchup" could mean either.
                    if active.used, !active.strong, !joinedByOr { mark(piece.words, .guessed) }
                    order.lines[last].remove(topping)
                    negation?.used = true
                } else {
                    if negation != nil { mark(piece.words, .guessed) }
                    negation = nil
                    order.lines[last].add(topping)
                }
            case .unknown, .wrongCode:
                mark(piece.words, .unclear)
            case .filler:
                break
            }
            joined = false
            joinedByOr = false
        }
        dropCount()
        endNegation()
        return order
    }
}
