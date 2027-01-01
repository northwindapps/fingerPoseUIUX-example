import Foundation

/// Turns a Japanese order into lines by looking only for words on the menu.
/// Quantities and "抜き" come after the word they belong to, and there are no spaces.
struct JapaneseOrderParser {
    private typealias Entry = StandMenu.Entry

    private enum Token: Equatable {
        case entry(Entry), wrongCode
        case number(Int), each, both      // 2つ, ずつ, とも
        case no, with, except, everything // 抜き, 入り, 以外, 全部
        case join, of, topic, de          // と, の, は, で
        case particle, filler, pause, unknown
    }
    private struct Piece { let token: Token; let word: Int? }
    private struct Change { let topping: Entry; let removes: Bool; let word: Int }

    private let menu: StandMenu
    private let phrases: [(key: [Character], entry: Entry)]   // longest first
    private let codes: [Int: Entry]

    init(menu: StandMenu) {
        self.menu = menu
        phrases = menu.entries.flatMap { entry in entry.phrases.map { (Array(StandMenu.key($0)), entry) } }
            .sorted { $0.key.count > $1.key.count }
        codes = Dictionary(menu.entries.compactMap { entry in entry.number.map { ($0, entry) } }) { first, _ in first }
    }

    // MARK: - Words

    /// Written in katakana, because the text is compared in katakana.
    private static let controls: [(key: [Character], token: Token)] = {
        let table: [(Token, String)] = [
            (.no, "抜キ ヌキ 抜イテ ヌイテ ナシ 無シ 除イテ イラナイ 要ラナイ ハイラナイ 入レナイデ イレナイデ ハイレナイデ"),
            (.with, "入リ イリ 付キ ツキ 載セ 乗セ ノセ 入レテ イレテ 付ケテ ツケテ 載セテ 乗セテ ノセテ カケテ アリ 有リ 追加 トッピング"),
            (.except, "以外 イガイ"),
            (.everything, "全部 ゼンブ 全テ スベテ"),
            (.each, "ズツ ヅツ"),
            (.filler, """
            クダサイ 下サイ オ願イシマス オネガイシマス オ願イ オネガイ デス チョウダイ 頂戴 ゴ注文 注文 エート エット アノー ウント \
            ジャア アト ソレト ソレカラ ソシテ モウ ハイ 以上 イジョウ 欲シイ ホシイ トリアエズ アリガトウゴザイマス アリガトウ
            """),
        ]
        return table.flatMap { token, words in words.split(separator: " ").map { (Array($0), token) } }
            .sorted { $0.key.count > $1.key.count }
    }()
    /// Accepted only in hiragana, so the ト in トマト is not "と".
    private static let particles: [Character: Token] = [
        "と": .join, "や": .join, "の": .of, "は": .topic, "で": .de,
        "を": .particle, "に": .particle, "が": .particle, "も": .particle, "ね": .particle, "お": .particle,
    ]
    private static let counters = ["人前", "セット", "ツ", "個", "コ", "本", "杯", "枚", "皿", "点", "缶", "丁"].map { Array($0) }
    private static let counted: [(key: [Character], value: Int)] = [
        ("ヒトツ", 1), ("フタツ", 2), ("ミッツ", 3), ("ヨッツ", 4), ("イツツ", 5), ("ムッツ", 6), ("ナナツ", 7), ("ヤッツ", 8), ("ココノツ", 9),
    ].map { (Array($0.0), $0.1) }
    private static let kanjiDigits: [Character: Int] = [
        "一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
    ]

    private static func kanjiNumber(_ text: ArraySlice<Character>) -> Int? {
        guard let ten = text.firstIndex(of: "十") else { return text.count == 1 ? kanjiDigits[text.first!] : nil }
        let before = text[..<ten], after = text[(ten + 1)...]
        guard before.count <= 1, after.count <= 1 else { return nil }
        guard let tens = before.isEmpty ? 1 : kanjiDigits[before.first!],
              let units = after.isEmpty ? 0 : kanjiDigits[after.first!] else { return nil }
        return tens * 10 + units
    }

    private static func has(_ text: [Character], _ word: [Character], at start: Int) -> Bool {
        start + word.count <= text.count && text[start..<start + word.count].elementsEqual(word)
    }

    /// 2つ, 二個, ふたつ, 2, or a menu number: 12番.
    private func number(_ text: [Character], at start: Int) -> (token: Token, end: Int)? {
        for (word, value) in Self.counted where Self.has(text, word, at: start) { return (.number(value), start + word.count) }
        var end = start
        while end < text.count, ("0"..."9").contains(text[end]) { end += 1 }
        let isDigits = end > start
        if !isDigits { while end < text.count, text[end] == "十" || Self.kanjiDigits[text[end]] != nil { end += 1 } }
        guard end > start else { return nil }
        let value = isDigits ? Int(String(text[start..<end])) : Self.kanjiNumber(text[start..<end])
        if end < text.count, text[end] == "番" {
            return (value.flatMap { codes[$0] }.map(Token.entry) ?? .wrongCode, end + 1)
        }
        let counter = Self.counters.first { Self.has(text, $0, at: end) }
        // 一 alone can be part of another word, such as 一緒.
        guard isDigits || counter != nil else { return nil }
        end += counter?.count ?? 0
        guard let value, (1...99).contains(value) else { return (.unknown, end) }
        return (.number(value), end)
    }

    private func pieces(_ text: String, words: inout [HeardWord]) -> [Piece] {
        let wide = text.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil).precomposedStringWithCanonicalMapping
        let source = Array(wide).filter { !$0.isWhitespace }
        let plain = source.map(Self.katakana)
        func isHiragana(_ c: Character) -> Bool { ("ぁ"..."ゖ").contains(c) }

        func known(at i: Int, after last: Token?) -> (Token, Int)? {
            for (key, entry) in phrases where !key.isEmpty && Self.has(plain, key, at: i) { return (.entry(entry), i + key.count) }
            if let number = number(plain, at: i) { return number }
            // "2つとも" but not "2つともう1つ".
            if case .number? = last, Self.has(plain, ["ト", "モ"], at: i), !Self.has(plain, ["ウ"], at: i + 2) { return (.both, i + 2) }
            for (key, token) in Self.controls where Self.has(plain, key, at: i) { return (token, i + key.count) }
            return nil
        }

        var result: [Piece] = []
        var paused = false
        var unknownStart: Int?
        func add(_ token: Token, _ range: Range<Int>, _ status: HeardWord.Status = .understood) {
            result.append(Piece(token: token, word: words.count))
            words.append(HeardWord(text: String(source[range]), status: status, followsPause: paused))
            paused = false
        }
        func endUnknown(_ end: Int) {
            guard let start = unknownStart else { return }
            unknownStart = nil
            if let entry = similar(Array(plain[start..<end])) { add(.entry(entry), start..<end, .guessed) }
            else { add(.unknown, start..<end, .unclear) }
        }

        var i = 0
        while i < source.count {
            if let (token, end) = known(at: i, after: unknownStart == nil ? result.last?.token : nil) {
                endUnknown(i)
                let isBad = token == .wrongCode || token == .unknown
                add(token, i..<end, isBad ? .unclear : .understood)
                i = end
            } else if !(source[i].isLetter || source[i].isNumber) {
                endUnknown(i)
                result.append(Piece(token: .pause, word: nil))
                paused = true
                i += 1
            } else if let token = Self.particles[source[i]], unknownStart == nil || !isHiragana(source[i - 1]) {
                endUnknown(i)
                add(token, i..<i + 1)
                i += 1
            } else {
                if unknownStart == nil { unknownStart = i }
                i += 1
            }
        }
        endUnknown(source.count)
        return result
    }

    static func katakana(_ c: Character) -> Character {
        guard c.unicodeScalars.count == 1, let scalar = c.unicodeScalars.first, (0x3041...0x3096).contains(scalar.value),
              let moved = Unicode.Scalar(scalar.value + 0x60) else { return c }
        return Character(moved)
    }

    /// The one menu entry that is nearly written this way, such as ホットドック.
    private func similar(_ key: [Character]) -> Entry? {
        guard key.count >= 4 else { return nil }
        let allowed = key.count >= 8 ? 2 : 1
        let near = phrases.filter { $0.key.count >= 4 && abs($0.key.count - key.count) <= allowed }
            .map { (distance: OrderParser.distance($0.key, key), entry: $0.entry) }
            .filter { $0.distance <= allowed }
        guard let best = near.map(\.distance).min() else { return nil }
        let found = near.filter { $0.distance == best }.map(\.entry)
        return found.allSatisfy { $0 == found[0] } ? found[0] : nil
    }

    // MARK: - Meaning

    func parse(_ text: String) -> ParsedOrder {
        var order = ParsedOrder()
        let pieces = pieces(text, words: &order.words)
        func mark(_ word: Int?, _ status: HeardWord.Status) {
            if let word, order.words[word].status.rawValue < status.rawValue { order.words[word].status = status }
        }

        var run: [(topping: Entry, word: Int, joined: Bool)] = []   // toppings still waiting for 入り or 抜き
        var changes: [Change] = []                                  // decided, but not yet given to an item
        var excluded: [(topping: Entry, word: Int)] = []            // before 以外全部
        var isCounted: [Bool] = []                                  // for each line
        var itemWords: [Int?] = []
        var joinedItems: [Bool] = []                                // "ホットドッグとコーラ"
        var base: Int?                                              // the line that "1つは" takes from
        var waitingCount: (value: Int, word: Int?)?
        var joined = false

        func apply(_ list: [Change], to line: Int) {
            for change in list {
                if change.removes { order.lines[line].remove(change.topping) } else { order.lines[line].add(change.topping) }
            }
        }
        func closeRun() {
            changes += run.map { Change(topping: $0.topping, removes: false, word: $0.word) }
            run = []
        }
        func giveToLastLine() {
            guard !order.lines.isEmpty else { return }
            apply(changes, to: order.lines.count - 1)
            changes = []
        }
        func addLine(_ line: OrderLine, counted: Bool, word: Int?, joined: Bool) {
            order.lines.append(line)
            isCounted.append(counted)
            itemWords.append(word)
            joinedItems.append(joined)
        }
        func removeLine(_ i: Int) {
            order.lines.remove(at: i)
            isCounted.remove(at: i)
            itemWords.remove(at: i)
            joinedItems.remove(at: i)
        }
        /// "2つ、1つは玉ねぎ抜き": one of those already ordered.
        func split(_ count: Int, word: Int?) {
            guard let last = order.lines.last else { return mark(word, .unclear) }
            if let from = base, order.lines[from].quantity >= count {
                var line = order.lines[from]
                line.quantity = count
                order.lines[from].quantity -= count
                addLine(line, counted: true, word: word, joined: false)
                if order.lines[from].quantity == 0 { removeLine(from); base = nil }
            } else {
                mark(word, .guessed)
                addLine(OrderLine(item: last.item, quantity: count), counted: true, word: word, joined: false)
            }
        }
        func token(_ i: Int) -> Token? { pieces.indices.contains(i) ? pieces[i].token : nil }
        func isItem(_ token: Token?) -> Bool { if case .entry(let e)? = token { return e.kind == .item } else { return false } }
        func isTopping(_ token: Token?) -> Bool { if case .entry(let e)? = token { return e.kind == .topping } else { return false } }

        for (i, piece) in pieces.enumerated() {
            let wasJoined = joined
            joined = false
            switch piece.token {
            case .entry(let entry) where entry.kind == .topping:
                run.append((entry, piece.word!, wasJoined))

            case .entry(let entry):
                let isOpen = !run.isEmpty
                closeRun()
                // "玉ねぎ抜きのバーガー" describes what follows; "玉ねぎ抜きで、コーラ" what came before.
                let touches = isOpen ? isTopping(token(i - 1)) : token(i - 1) == .with || token(i - 1) == .no
                let describesNext = order.lines.isEmpty || token(i - 1) == .of || (touches && isCounted.last == true)
                if !describesNext { giveToLastLine() }
                else if !order.lines.isEmpty, token(i - 1) != .of { changes.forEach { mark($0.word, .guessed) } }
                excluded.forEach { mark($0.word, .unclear) }
                excluded = []
                addLine(OrderLine(item: entry, quantity: waitingCount?.value ?? 1), counted: waitingCount != nil,
                        word: piece.word, joined: wasJoined)
                waitingCount = nil
                base = order.lines.count - 1
                apply(changes, to: order.lines.count - 1)
                changes = []

            case .number(let value):
                closeRun()
                giveToLastLine()
                if token(i + 1) == .both {
                    if order.lines.last?.quantity != value { mark(piece.word, .unclear) }
                } else if token(i + 1) == .topic {
                    split(value, word: piece.word)
                } else if token(i + 1) == .each {
                    if isCounted.last != false { mark(piece.word, .unclear) }
                    for line in order.lines.indices.reversed() {
                        if isCounted[line] { break }
                        order.lines[line].quantity = value
                        isCounted[line] = true
                    }
                } else if isCounted.last == false {
                    let line = order.lines.count - 1
                    order.lines[line].quantity = value
                    isCounted[line] = true
                    // "ホットドッグとコーラ2つ": two of each, or one hot dog?
                    if joinedItems[line], line > 0, !isCounted[line - 1] { mark(itemWords[line - 1], .guessed) }
                } else if isItem(token(i + 1)) || (token(i + 1) == .of && isItem(token(i + 2))) {
                    if let old = waitingCount { mark(old.word, .unclear) }
                    waitingCount = (value, piece.word)
                } else if !order.lines.isEmpty, isTopping(token(i + 1)) {
                    mark(piece.word, .guessed)
                    split(value, word: piece.word)
                } else {
                    mark(piece.word, .unclear)
                }

            case .no:
                if run.isEmpty {
                    mark(piece.word, .unclear)
                    // "ポテトなし" is not an order for fries.
                    var before = i - 1
                    while token(before) == .topic || token(before) == .particle { before -= 1 }
                    if isItem(token(before)), !order.lines.isEmpty {
                        mark(pieces[before].word, .unclear)
                        removeLine(order.lines.count - 1)
                        base = nil
                    }
                    break
                }
                // "玉ねぎとピクルス抜き" removes both. Without と the earlier ones are unclear.
                var first = run.count - 1
                while first > 0, run[first].joined { first -= 1 }
                for (j, one) in run.enumerated() {
                    if j < first { mark(one.word, .guessed) }
                    changes.append(Change(topping: one.topping, removes: j >= first, word: one.word))
                }
                run = []

            case .with:
                closeRun()

            case .except:
                if run.isEmpty { mark(piece.word, .unclear) }
                excluded = run.map { ($0.topping, $0.word) }
                run = []

            case .everything:
                if token(i + 1) == .de, case .number? = token(i + 2) { mark(piece.word, .unclear); break }   // "in total"
                closeRun()
                changes += excluded.map { Change(topping: $0.topping, removes: true, word: $0.word) }
                run = menu.toppings.filter { topping in !excluded.contains { $0.topping == topping } }
                    .map { ($0, piece.word!, true) }
                excluded = []

            case .join:
                joined = true
                if run.isEmpty { giveToLastLine() }
            case .de:
                closeRun()
                giveToLastLine()
            case .filler, .pause, .unknown, .wrongCode:
                if run.isEmpty { giveToLastLine() }
            case .each:
                if case .number? = token(i - 1) {} else { mark(piece.word, .unclear) }
            case .of, .topic, .both, .particle:
                break
            }
        }

        closeRun()
        giveToLastLine()
        changes.forEach { mark($0.word, .unclear) }   // toppings without any item
        excluded.forEach { mark($0.word, .unclear) }
        return order
    }
}
