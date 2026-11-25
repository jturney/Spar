// Ledger: a table of 10,000 transactions from the DataGrid plugin, with sorting, selection and
// keyboard navigation, that renders only the rows in view.

import SparDataGrid
import SparUI

struct Transaction: Identifiable {
    let id: Int
    let date: String
    let payee: String
    /// The amount in cents: money is never a `Double`.
    let cents: Int
}

/// 10,000 transactions, the same every time: dates through 2026, a few payees, and amounts
/// from a fixed sequence.
let transactions: [Transaction] = {
    let payees = ["Grocer", "Rent", "Utilities", "Coffee", "Books", "Transit", "Salary", "Gym"]
    var seed: UInt64 = 2026
    func next() -> UInt64 {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return seed >> 33
    }
    return (0..<10_000).map { index in
        let day = Int(next() % 365)
        let month = min(12, day / 31 + 1)
        let payee = payees[Int(next() % UInt64(payees.count))]
        let cents = (payee == "Salary" ? 1 : -1) * Int(next() % 250_000 + 100)
        return Transaction(
            id: index, date: "2026-\(pad(month))-\(pad(day % 28 + 1))", payee: payee, cents: cents)
    }
}()

private func pad(_ value: Int) -> String {
    value < 10 ? "0\(value)" : "\(value)"
}

/// A whole number with its thousands grouped: `10,000`.
func grouped(_ value: Int) -> String {
    var text = ""
    for (offset, digit) in String(abs(value)).reversed().enumerated() {
        if offset > 0, offset % 3 == 0 {
            text.append(",")
        }
        text.append(digit)
    }
    return (value < 0 ? "-" : "") + String(text.reversed())
}

/// Cents as dollars, with grouping and a true minus sign: `−$1,234.56`.
func dollars(_ cents: Int) -> String {
    "\(cents < 0 ? "\u{2212}" : "")$\(grouped(abs(cents) / 100)).\(pad(abs(cents) % 100))"
}

struct Ledger: View {
    @State private var selected = Set<Int>()
    @State private var sortOrder: [KeyPathComparator<Transaction>] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ledger").font(.title)
            Text(summary)
            Table(transactions, selection: $selected, sortOrder: $sortOrder) {
                TableColumn("Date", value: \.date).width(120)
                TableColumn("Payee", value: \.payee)
                TableColumn("Amount", value: \.cents) { Text(dollars($0.cents)) }
                    .numeric()
                    .width(min: 120, max: 160)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var summary: String {
        let total = transactions.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.cents }
        return selected.isEmpty
            ? "\(grouped(transactions.count)) transactions"
            : "\(grouped(selected.count)) selected, totaling \(dollars(total))"
    }
}

@main
struct LedgerApp: App {
    static var plugins: [any FrameworkPlugin.Type] { [DataGridPlugin.self] }

    var body: some Scene {
        WindowGroup("Ledger") { Ledger() }
    }
}
