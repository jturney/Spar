import SparCore
import Testing

// Stub data types for the example in docs/Architecture.md ("Framework core model").

private struct Account: Identifiable {
    let id: Int
    let isManaged: Bool
}

private struct Household {
    let name: String
    let accounts: [Account]
    let needsReconnect: Bool
}

private enum CurrencyCode: Sendable {
    case usd, eur
}

private struct CurrencyKey: EnvironmentKey {
    static let defaultValue = CurrencyCode.usd
}

extension EnvironmentValues {
    fileprivate var currency: CurrencyCode {
        get { self[CurrencyKey.self] }
        set { self[CurrencyKey.self] = newValue }
    }
}

private struct AccountRow: View {
    let account: Account
    var body: some View { Text("Account \(account.id)") }
}

private struct ReconnectBanner: View {
    var body: some View { Text("Reconnect your bank") }
}

/// The example from the architecture doc, as written there.
private struct HouseholdSummary: View {
    let household: Household
    @State private var showHeldAway = true
    @Environment(\.currency) private var currency

    var body: some View {
        VStack(spacing: 12) {
            Text(household.name).font(.title)
            Toggle("Show held-away accounts", isOn: $showHeldAway)
            ForEach(household.accounts.filter { showHeldAway || $0.isManaged }) { account in
                AccountRow(account: account)
            }
            if household.needsReconnect {
                ReconnectBanner()
            }
        }
    }
}

@MainActor
@Suite struct HouseholdSummaryTests {
    private let household = Household(
        name: "The Parkers",
        accounts: [Account(id: 1, isManaged: true), Account(id: 2, isManaged: false)],
        needsReconnect: true)

    private typealias Body = VStack<
        TupleView<
            ModifiedContent<Text, FontModifier>,
            Toggle,
            ForEach<[Account], Int, AccountRow>,
            ReconnectBanner?
        >
    >

    @Test func bodyHasTheFullStaticType() {
        expectType(HouseholdSummary(household: household).body, is: Body.self)
    }

    @Test func bodyCarriesTheExampleContent() throws {
        let stack = try #require(HouseholdSummary(household: household).body as? Body)
        #expect(stack.spacing == 12)
        let (title, toggle, accounts, banner) = stack.content.content
        #expect(title.content == Text("The Parkers"))
        #expect(title.modifier.font == .title)
        #expect(toggle.title == "Show held-away accounts")
        #expect(toggle.isOn.wrappedValue)
        #expect(accounts.data.map(\.id) == [1, 2])
        #expect(banner != nil)
    }

    @Test func environmentReadsTheKeyDefaultBeforeMounting() {
        #expect(EnvironmentValues().currency == .usd)
        var values = EnvironmentValues()
        values.currency = .eur
        #expect(values.currency == .eur)
    }
}
