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
}

struct ParsedOrder: Equatable {
    var lines: [OrderLine] = []
    /// Everything that was said, so nothing is dropped without being shown.
    var words: [HeardWord] = []

    var cents: Int { lines.reduce(0) { $0 + $1.cents } }
    var needsCheck: Bool { words.contains { $0.status != .understood } }
    func words(_ status: HeardWord.Status) -> [String] { words.filter { $0.status == status }.map(\.text) }
}

/// Turns an English order into lines by looking only for words on the menu.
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
    private let phrases: [String: Entry]
    private let longestPhrase: Int
    private let codes: [Int: Entry]

    init(menu: StandMenu) {
        self.menu = menu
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

    static func distance(_ a: [Character], _ b: [Character]) -> Int {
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

    // MARK: - Meaning

    func parse(_ text: String) -> ParsedOrder {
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
