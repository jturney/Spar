// Stamps: a small extension. Its card shows the city it's given and stamps it on request,
// telling the app each time; its count of stamps survives a change of city.

import SparApp

/// What the app gives a card.
struct StampInput: Codable {
    var city: String
}

/// What a card tells the app.
enum StampEvent: Codable {
    case stamped(city: String)
}

struct StampCard: View {
    let city: String
    let onStamp: () -> Void
    @State private var stamps = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Passport: \(city)").font(.headline)
            Text(stamps == 1 ? "Stamped once" : "Stamped \(stamps) times")
            Button("Stamp") {
                stamps += 1
                onStamp()
            }
        }
        .padding()
    }
}

@main
struct Stamps: Extension {
    static let id = "stamps"

    static func register(in registry: inout ExtensionRegistry) {
        registry.addElement("card", input: StampInput.self, event: StampEvent.self) { input, emit in
            StampCard(city: input.city, onStamp: { emit(.stamped(city: input.city)) })
        }
    }
}
