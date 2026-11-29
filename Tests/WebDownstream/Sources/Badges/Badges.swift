// Badges: an extension from a package that depends on Spar. Its card awards a badge on request.

import SparApp

struct BadgeInput: Codable {
    var name: String
}

enum BadgeEvent: Codable {
    case awarded(name: String)
}

struct BadgeCard: View {
    let name: String
    let onAward: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("Badge for \(name)")
            Button("Award") { onAward() }
        }
        .padding()
    }
}

@main
struct Badges: Extension {
    static let id = "badges"

    static func register(in registry: inout ExtensionRegistry) {
        registry.addElement("card", input: BadgeInput.self, event: BadgeEvent.self) { input, emit in
            BadgeCard(name: input.name, onAward: { emit(.awarded(name: input.name)) })
        }
    }
}
