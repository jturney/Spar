// Ledger: a table of 10,000 transactions from the DataGrid plugin, with sorting, selection and
// keyboard navigation, that renders only the rows in view; above it, charts from the Charts
// plugin of each month's money in and out, and the balance.

import SparCharts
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
        // Pay comes in larger amounts than spending goes out, so the balance wanders.
        let cents =
            payee == "Salary" ? Int(next() % 1_500_000 + 500_000) : -Int(next() % 250_000 + 100)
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

/// One month's totals, in exact dollars.
struct MonthTotal {
    let month: String
    let kind: String
    let dollars: Decimal
}

let monthNames = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
]

/// Money in and out each month.
let monthlyFlows: [MonthTotal] = {
    var earned = Array(repeating: 0, count: 12)
    var spent = Array(repeating: 0, count: 12)
    for transaction in transactions {
        let month = (Int(transaction.date.dropFirst(5).prefix(2)) ?? 1) - 1
        if transaction.cents > 0 {
            earned[month] += transaction.cents
        } else {
            spent[month] -= transaction.cents
        }
    }
    return monthNames.indices.flatMap { month in
        [
            MonthTotal(
                month: monthNames[month], kind: "Earned", dollars: Decimal(earned[month]) / 100),
            MonthTotal(
                month: monthNames[month], kind: "Spent", dollars: Decimal(spent[month]) / 100),
        ]
    }
}()

/// The balance at the end of each month, from zero at the start of the year.
let monthlyBalance: [MonthTotal] = {
    var balance = Decimal(0)
    return monthNames.indices.map { month in
        for flow in monthlyFlows where flow.month == monthNames[month] {
            balance += flow.kind == "Earned" ? flow.dollars : -flow.dollars
        }
        return MonthTotal(month: monthNames[month], kind: "Balance", dollars: balance)
    }
}()

/// A quarter's money in and out, in cents.
struct Quarter: Identifiable {
    let id: String
    let earned: Int
    let spent: Int
    /// What went to each payee, the most first.
    let spentByPayee: [(payee: String, cents: Int)]
    /// The quarter's running balance at the end of each day it had transactions, from zero.
    let balance: [MonthTotal]
}

let quarters: [Quarter] = (0..<4).map { quarter in
    let months = (quarter * 3 + 1)...(quarter * 3 + 3)
    var earned = 0
    var spent = 0
    var byPayee: [String: Int] = [:]
    var byDay: [String: Int] = [:]
    for transaction in transactions
    where months.contains(Int(transaction.date.dropFirst(5).prefix(2)) ?? 0) {
        byDay[transaction.date, default: 0] += transaction.cents
        if transaction.cents > 0 {
            earned += transaction.cents
        } else {
            spent -= transaction.cents
            byPayee[transaction.payee, default: 0] -= transaction.cents
        }
    }
    var running = 0
    let balance = byDay.keys.sorted().map { day in
        running += byDay[day] ?? 0
        return MonthTotal(month: day, kind: "Balance", dollars: Decimal(running) / 100)
    }
    return Quarter(
        id: "Q\(quarter + 1)", earned: earned, spent: spent,
        spentByPayee: byPayee.sorted { $0.value > $1.value }.map { ($0.key, $0.value) },
        balance: balance)
}

/// How much the balance changed in the year's last month, in cents.
let lastMonthChange: Int = transactions.filter { $0.date.hasPrefix("2026-12") }.reduce(0) {
    $0 + $1.cents
}

struct Ledger: View {
    @State private var selected = Set<Int>()
    @State private var sortOrder: [KeyPathComparator<Transaction>] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ledger").font(.title)
                Text("Every transaction in 2026").foregroundStyle(.secondary)
                // The arrow and sign say which way it went; the color only repeats it.
                Text(
                    "\(lastMonthChange < 0 ? "↓" : "↑") \(dollars(abs(lastMonthChange))) in December"
                )
                .foregroundStyle(lastMonthChange < 0 ? .negative : .positive)
            }
            // A card for each quarter: its net total, then what came in and went out.
            HStack(alignment: .top, spacing: 12) {
                ForEach(quarters) { quarter in
                    GroupBox {
                        HStack {
                            Text("Earned").foregroundStyle(.secondary)
                            Spacer()
                            Text(dollars(quarter.earned))
                        }
                        Divider()
                        // The balance through the quarter, as a sparkline.
                        HStack {
                            Text("Balance").foregroundStyle(.secondary)
                            Spacer()
                            Chart(quarter.balance) { day in
                                LineMark(
                                    x: .value("Day", day.month), y: .value("Balance", day.dollars))
                            }
                            .chartXAxis(.hidden)
                            .chartYAxis(.hidden)
                            .chartTitle("\(quarter.id) balance")
                            .chartValueFormat(.currency("USD"))
                            .frame(width: 90, height: 24)
                        }
                        Divider()
                        // The spending, which opens to show where it went.
                        DisclosureGroup {
                            ForEach(quarter.spentByPayee, id: \.payee) { item in
                                HStack {
                                    Text(item.payee).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(dollars(-item.cents))
                                }
                            }
                        } label: {
                            HStack {
                                Text("Spent").foregroundStyle(.secondary)
                                Spacer()
                                Text(dollars(-quarter.spent))
                            }
                        }
                    } label: {
                        HStack {
                            Text(quarter.id)
                            Spacer()
                            Text(dollars(quarter.earned - quarter.spent))
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 24) {
                Chart(monthlyFlows) { flow in
                    BarMark(x: .value("Month", flow.month), y: .value("Amount", flow.dollars))
                        .foregroundStyle(by: .value("Kind", flow.kind))
                        // Side by side, to compare what came in with what went out.
                        .position(by: .value("Kind", flow.kind))
                }
                .chartTitle("Money in and out")
                .chartValueFormat(.currency("USD"))
                Chart(monthlyBalance) { month in
                    LineMark(x: .value("Month", month.month), y: .value("Balance", month.dollars))
                }
                .chartTitle("Balance at month end")
                .chartValueFormat(.currency("USD"))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 240)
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
    static var plugins: [any FrameworkPlugin.Type] { [DataGridPlugin.self, ChartsPlugin.self] }

    var body: some Scene {
        WindowGroup("Ledger") { Ledger() }
    }
}
