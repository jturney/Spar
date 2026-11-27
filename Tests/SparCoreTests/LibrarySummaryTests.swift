import SparCore
import Testing

// Stub data types for a small example view, as an app would write one.

private struct Book: Identifiable {
    let id: Int
    let isOnShelf: Bool
}

private struct Library {
    let name: String
    let books: [Book]
    let hasOverdueBooks: Bool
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

private struct BookRow: View {
    let book: Book
    var body: some View { Text("Book \(book.id)") }
}

private struct OverdueBanner: View {
    var body: some View { Text("Some books are overdue") }
}

/// A small example view: a title, a toggle, a list and a banner.
private struct LibrarySummary: View {
    let library: Library
    @State private var showCheckedOut = true
    @Environment(\.currency) private var currency

    var body: some View {
        VStack(spacing: 12) {
            Text(library.name).font(.title)
            Toggle("Show checked-out books", isOn: $showCheckedOut)
            ForEach(library.books.filter { showCheckedOut || $0.isOnShelf }) { book in
                BookRow(book: book)
            }
            if library.hasOverdueBooks {
                OverdueBanner()
            }
        }
    }
}

@MainActor
@Suite struct LibrarySummaryTests {
    private let library = Library(
        name: "Branch Library",
        books: [Book(id: 1, isOnShelf: true), Book(id: 2, isOnShelf: false)],
        hasOverdueBooks: true)

    private typealias Body = VStack<
        TupleView<
            ModifiedContent<Text, FontModifier>,
            Toggle,
            ForEach<[Book], Int, BookRow>,
            OverdueBanner?
        >
    >

    @Test func bodyHasTheFullStaticType() {
        expectType(LibrarySummary(library: library).body, is: Body.self)
    }

    @Test func bodyCarriesTheExampleContent() throws {
        let stack = try #require(LibrarySummary(library: library).body as? Body)
        #expect(stack.spacing == 12)
        let (title, toggle, books, banner) = stack.content.content
        #expect(title.content == Text("Branch Library"))
        #expect(title.modifier.font == .title)
        #expect(toggle.title == "Show checked-out books")
        #expect(toggle.isOn.wrappedValue)
        #expect(books.data.map(\.id) == [1, 2])
        #expect(banner != nil)
    }

    @Test func environmentReadsTheKeyDefaultBeforeMounting() {
        #expect(EnvironmentValues().currency == .usd)
        var values = EnvironmentValues()
        values.currency = .eur
        #expect(values.currency == .eur)
    }
}
