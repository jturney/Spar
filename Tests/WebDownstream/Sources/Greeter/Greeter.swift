// Greeter: an app from a package that depends on Spar, with a card from the Badges extension.

import SparUI

/// What the app gives a badge card.
struct BadgeInput: Codable {
    var name: String
}

/// What a badge card tells the app.
enum BadgeEvent: Codable {
    case awarded(name: String)
}

extension AppStorageKey where Value == Int {
    /// How many times the user pressed Greet, kept between visits to the page.
    static let greetings = AppStorageKey("greetings", default: 0)
}

struct Greeting: View {
    @AppStorage(.greetings) private var greetings
    @State private var badges: ExtensionStatus = .loading
    @State private var awarded: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hello from a package that depends on Spar").font(.title)
            ExtensionView(
                "badges/card", input: BadgeInput(name: "Greeter"),
                onStatus: { badges = $0 },
                onEvent: { (event: BadgeEvent) in
                    if case .awarded(let name) = event {
                        awarded = name
                    }
                }
            )
            .frame(height: 100)
            Text(badgeLine)
            Button("Greet") { greetings += 1 }
            Text("Greeted \(greetings) times")
        }
        .padding()
    }

    private var badgeLine: String {
        switch badges {
        case .loading: "Loading the badges…"
        case .ready: awarded.map { "Awarded to \($0)" } ?? "No badge yet"
        case .failed(let reason): "The badges aren't available: \(reason)"
        }
    }
}

@main
struct Greeter: App {
    var body: some Scene {
        WindowGroup("Greeter") { Greeting() }
    }
}
