import SwiftUI

/// A menu entry while it is being typed, so it may still be incomplete.
struct MenuDraft: Identifiable, Equatable {
    var id = UUID()
    var kind: StandMenu.Entry.Kind
    var name = ""
    var price = ""
    var number = ""       // blank: chosen when saving
    var aliases = ""      // separated by commas

    init(kind: StandMenu.Entry.Kind) { self.kind = kind }

    init(_ entry: StandMenu.Entry, language: OrderLanguage) {
        kind = entry.kind
        name = entry.name
        price = language.amount(entry.cents)
        number = entry.number.map(String.init) ?? ""
        aliases = entry.aliases.joined(separator: ", ")
    }

    /// The same file format that is imported and edited in Files. Each draft is exactly one line.
    static func csv(_ drafts: [MenuDraft]) -> String {
        func quote(_ text: String) -> String {
            let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            return "\"" + line.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let rows = drafts.map { draft in
            let aliases = draft.aliases.split { ",、，|".contains($0) }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return [draft.number, draft.kind.rawValue, draft.name, draft.price, aliases.joined(separator: "|")]
                .map(quote).joined(separator: ",")
        }
        return (["number,type,name,price,also_heard_as"] + rows).joined(separator: "\n") + "\n"
    }

    /// The first mistake, and the draft it is in.
    static func problem(in drafts: [MenuDraft], language: OrderLanguage) -> (message: String, id: UUID?)? {
        do {
            _ = try StandMenu(csv: csv(drafts), language: language)
            return nil
        } catch {
            let problem = error as? StandMenu.Problem
            let row = (problem?.line ?? 0) - 2   // after the header line
            return (problem?.message ?? error.localizedDescription, drafts.indices.contains(row) ? drafts[row].id : nil)
        }
    }
}

/// Adds, changes, reorders and deletes menu entries. Nothing is changed until Save.
struct MenuEditorView: View {
    @ObservedObject var store: StandMenuStore
    @Environment(\.dismiss) private var dismiss
    @State private var items: [MenuDraft]
    @State private var toppings: [MenuDraft]
    @State private var editing: MenuDraft?
    @State private var confirmsDiscard = false
    @State private var saveProblem: String?
    private let original: [MenuDraft]
    private let language: OrderLanguage

    init(store: StandMenuStore) {
        self.store = store
        language = store.menu.language
        let items = store.menu.items.map { MenuDraft($0, language: store.menu.language) }
        let toppings = store.menu.toppings.map { MenuDraft($0, language: store.menu.language) }
        _items = State(initialValue: items)
        _toppings = State(initialValue: toppings)
        original = items + toppings
    }

    private var drafts: [MenuDraft] { items + toppings }
    private var isChanged: Bool { drafts != original }

    var body: some View {
        let problem = MenuDraft.problem(in: drafts, language: language)
        NavigationView {
            List {
                if let text = saveProblem ?? (problem?.id == nil ? problem?.message : nil) {
                    Text(text).foregroundColor(.warning)
                }
                section("Items", $items, kind: .item, problem: problem)
                section("Toppings", $toppings, kind: .topping, problem: problem)
            }
            .navigationTitle("Edit menu · \(language.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { if isChanged { confirmsDiscard = true } else { dismiss() } }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    EditButton()
                    Button("Save") {
                        do {
                            try store.save(MenuDraft.csv(drafts))
                            dismiss()
                        } catch { saveProblem = "Could not save the menu: \(error.localizedDescription)" }
                    }
                    .font(.headline)
                    .disabled(!isChanged || problem != nil)
                }
            }
            .alert("Discard your changes?", isPresented: $confirmsDiscard) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
        .sheet(item: $editing) { draft in
            MenuDraftView(draft: draft, language: language, isNew: !drafts.contains { $0.id == draft.id }) { finish($0) }
        }
    }

    private func section(_ title: String, _ list: Binding<[MenuDraft]>, kind: StandMenu.Entry.Kind,
                         problem: (message: String, id: UUID?)?) -> some View {
        Section(title) {
            ForEach(list.wrappedValue) { draft in
                Button { editing = draft } label: { row(draft, problem: problem?.id == draft.id ? problem?.message : nil) }
                    .buttonStyle(.plain)
            }
            .onDelete { list.wrappedValue.remove(atOffsets: $0) }
            .onMove { list.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
            Button { editing = MenuDraft(kind: kind) } label: {
                Label(kind == .item ? "Add item" : "Add topping", systemImage: "plus.circle.fill").font(.title3)
            }
        }
    }

    private func row(_ draft: MenuDraft, problem: String?) -> some View {
        HStack(spacing: 16) {
            Text(draft.number.isEmpty ? "–" : draft.number).bold().monospacedDigit().frame(minWidth: 36, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.name)
                if !draft.aliases.isEmpty { Text(draft.aliases).font(.footnote).foregroundColor(.secondary) }
                if let problem { Text(problem).font(.footnote).foregroundColor(.warning) }
            }
            Spacer()
            Text(StandMenu.cents(draft.price).map(language.price) ?? draft.price).monospacedDigit()
            Image(systemName: "chevron.right").foregroundColor(.secondary)
        }
        .font(.title3)
        .contentShape(Rectangle())
    }

    private func finish(_ draft: MenuDraft) {
        saveProblem = nil
        func put(_ list: inout [MenuDraft]) {
            if let i = list.firstIndex(where: { $0.id == draft.id }) { list[i] = draft } else { list.append(draft) }
        }
        if draft.kind == .item { put(&items) } else { put(&toppings) }
    }
}

/// One entry of the menu.
private struct MenuDraftView: View {
    @State var draft: MenuDraft
    let language: OrderLanguage
    let isNew: Bool
    let done: (MenuDraft) -> Void

    @Environment(\.dismiss) private var dismiss

    /// Checked as a menu of its own; clashes with other entries are shown in the list.
    private var problem: String? {
        var item = draft
        item.kind = .item
        return MenuDraft.problem(in: [item], language: language)?.message
    }

    var body: some View {
        NavigationView {
            Form {
                Section("Name") { TextField(language == .japanese ? "ホットドッグ" : "Hot dog", text: $draft.name) }
                Section(language == .japanese ? "Price in yen" : "Price") {
                    TextField(language == .japanese ? "350" : "3.50", text: $draft.price)
                        .keyboardType(language == .japanese ? .numberPad : .decimalPad)
                }
                Section {
                    TextField("Automatic", text: $draft.number).keyboardType(.numberPad)
                } header: {
                    Text("Number")
                } footer: {
                    Text(language == .japanese ? "「1番を2つ」のように話せます。" : "Can be said instead of the name: \"two number ones\".")
                }
                Section {
                    TextField(language == .japanese ? "ドッグ、ホットドック" : "dog, hot dock", text: $draft.aliases)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                } header: {
                    Text("Also heard as")
                } footer: {
                    Text("Other names, and words the app hears by mistake. Separate them with commas.")
                }
                if let problem, !(draft.name.isEmpty && draft.price.isEmpty) { Text(problem).foregroundColor(.warning) }
            }
            .font(.title3)
            .navigationTitle((isNew ? "New " : "Edit ") + draft.kind.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(isNew ? "Add" : "OK") { done(draft); dismiss() }.font(.headline).disabled(problem != nil)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
