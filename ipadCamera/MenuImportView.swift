import SwiftUI
import UniformTypeIdentifiers

/// Gives owners a template to fill in, and shows what is in a chosen file before it replaces the menu.
struct MenuImportView: View {
    @ObservedObject var store: StandMenuStore
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var template: URL?
    @State private var sharing = false
    @State private var chosen: (name: String, csv: String, menu: StandMenu)?
    @State private var problem: String?

    private var language: OrderLanguage { store.menu.language }

    private static let columns: [(name: String, meaning: String)] = [
        ("number", "Can be said instead of the name. From 1 to 99, or blank for automatic."),
        ("type", "item or topping"),
        ("name", "What it is called"),
        ("price", "Only the number. 0 for free toppings."),
        ("also_heard_as", "Other names, separated by |. May be blank."),
    ]

    var body: some View {
        NavigationView {
            List {
                if let chosen { preview(chosen.name, chosen.csv, chosen.menu) } else { steps }
                if let problem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundColor(.orange) }
                }
            }
            .navigationTitle("Import menu · \(language.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(chosen == nil ? "Close" : "Back") { if chosen == nil { dismiss() } else { chosen = nil } }
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.commaSeparatedText, .plainText], onCompletion: read)
            .sheet(isPresented: $sharing) { if let template { ShareSheet(url: template) } }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder private var steps: some View {
        Section {
            bigButton("Get the template", "square.and.arrow.up", .blue) {
                do {
                    template = try store.writeTemplate()
                    problem = nil
                    sharing = true
                } catch { problem = "Could not make the template: \(error.localizedDescription)" }
            }
        } header: {
            Text("1. Get the template")
        } footer: {
            Text("Save it to Files, or send it to your computer.")
        }
        Section {
            ForEach(Self.columns, id: \.name) { column in
                HStack(alignment: .firstTextBaseline) {
                    Text(column.name).font(.body.monospaced().bold()).frame(width: 150, alignment: .leading)
                    Text(column.meaning).foregroundColor(.secondary)
                }
            }
        } header: {
            Text("2. Fill it in with Excel, Numbers or Google Sheets")
        } footer: {
            Text("Keep the first line as it is, and save as CSV. In Numbers, use Export To, then CSV.")
        }
        Section {
            bigButton("Import CSV", "square.and.arrow.down", .green) { choosing = true }
        } header: {
            Text("3. Import it")
        } footer: {
            Text("You can check the menu before it is used.")
        }
    }

    @ViewBuilder private func preview(_ name: String, _ csv: String, _ menu: StandMenu) -> some View {
        Section {
            bigButton("Use this menu", "checkmark", .green) {
                do {
                    try store.save(csv)
                    dismiss()
                } catch { problem = "Could not save the menu: \(error.localizedDescription)" }
            }
        } header: {
            Text(name)
        } footer: {
            Text("\(menu.items.count) items and \(menu.toppings.count) toppings. This replaces the current menu.")
        }
        entries("Items", menu.items, menu)
        if !menu.toppings.isEmpty { entries("Toppings", menu.toppings, menu) }
    }

    private func entries(_ title: String, _ list: [StandMenu.Entry], _ menu: StandMenu) -> some View {
        Section(title) {
            ForEach(list) { entry in
                HStack(spacing: 16) {
                    Text(entry.number.map(String.init) ?? "–").bold().monospacedDigit().frame(minWidth: 36, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name)
                        if !entry.aliases.isEmpty {
                            Text(entry.aliases.joined(separator: ", ")).font(.footnote).foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    Text(menu.price(entry.cents)).monospacedDigit()
                }
            }
        }
    }

    private func bigButton(_ text: String, _ symbol: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: symbol)
                Text(text)
            }
            .font(.title3.bold())
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
    }

    private func read(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let (csv, menu) = try store.read(url)
            chosen = (url.lastPathComponent, csv, menu)
            problem = nil
        } catch {
            problem = "This file cannot be used. \(error.localizedDescription)"
        }
    }
}
