import SwiftUI

/// Today's confirmed orders, the latest first.
struct OrderLogView: View {
    @ObservedObject var log: OrderLog
    @Environment(\.dismiss) private var dismiss
    @State private var sharing = false
    @State private var cancelling: SavedOrder?

    var body: some View {
        NavigationView {
            List {
                Section {
                    if let problem = log.problem { Text(problem).foregroundColor(.warning) }
                    if log.totals.isEmpty { Text("No orders yet today.").foregroundColor(.secondary) }
                    ForEach(log.totals, id: \.language) { total in
                        HStack {
                            Text("\(total.count) order\(total.count == 1 ? "" : "s")")
                            Spacer()
                            Text(total.language.price(total.cents))
                        }
                        .font(.title.bold().monospacedDigit())
                    }
                } header: {
                    Text("Sales \(log.day)")
                } footer: {
                    Text("Each day is saved as a CSV in the Orders folder in the Files app.")
                }
                Section("Orders") { ForEach(log.orders.reversed()) { row($0) } }
            }
            .navigationTitle("Today's orders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { sharing = true } label: { Label("Share CSV", systemImage: "square.and.arrow.up") }
                        .disabled(!FileManager.default.fileExists(atPath: log.csvFile.path))
                }
            }
            .sheet(isPresented: $sharing) { ShareSheet(url: log.csvFile) }
            .alert("Cancel order \(cancelling?.number ?? 0)?", isPresented: Binding(get: { cancelling != nil },
                                                                                   set: { if !$0 { cancelling = nil } })) {
                Button("Cancel order", role: .destructive) {
                    if let order = cancelling { log.setCancelled(true, number: order.number) }
                }
                Button("Keep", role: .cancel) {}
            } message: {
                Text("It stays in the list but is not counted as a sale.")
            }
        }
        .navigationViewStyle(.stack)
    }

    private func row(_ order: SavedOrder) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text("\(order.number)").font(.title.bold().monospacedDigit()).frame(minWidth: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(order.lines.enumerated()), id: \.offset) { _, line in
                    Text((["\(line.quantity) × \(line.item)"] + line.added.map { "+" + $0 } + line.removed.map { "−" + $0 })
                        .joined(separator: " "))
                }
                Text(log.time(order) + (order.isCancelled ? " · Cancelled" : "")).font(.footnote).foregroundColor(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                Text(order.language.price(order.cents)).bold().monospacedDigit()
                Button(order.isCancelled ? "Restore" : "Cancel") {
                    if order.isCancelled { log.setCancelled(false, number: order.number) } else { cancelling = order }
                }
                .buttonStyle(.bordered)
                .tint(order.isCancelled ? .blue : .red)
            }
        }
        .foregroundColor(order.isCancelled ? .secondary : .primary)
    }
}
