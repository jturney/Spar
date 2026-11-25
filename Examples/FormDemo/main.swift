// FormDemo: `TextField`, `Toggle`, conditional content, `ForEach`, focus and a keyboard shortcut.

import SparUI

struct Item: Identifiable {
    let id: Int
    let label: String
}

struct FormDemo: View {
    enum Field: Hashable { case name, budget }

    @FocusState private var focused: Field?
    @State private var name = ""
    @State private var budget = "1,250.00"
    @State private var subscribed = false
    @State private var items: [Item] = []
    @State private var nextID = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Profile").font(.title)
            TextField("Name", text: $name)
                .focused($focused, equals: .name)
            Text(name.isEmpty ? "Hello!" : "Hello, \(name)!")
            TextField("Monthly budget", text: $budget)
                .font(.body.monospacedDigit())
                .focused($focused, equals: .budget)
            Toggle("Subscribe to updates", isOn: $subscribed)
            if subscribed {
                Text("You'll get a summary every month.")
            }
            HStack {
                Button("Add item") {
                    items.append(Item(id: nextID, label: "Item \(nextID)"))
                    nextID += 1
                }
                .keyboardShortcut(.return)
                Button("Remove first") {
                    if !items.isEmpty {
                        items.removeFirst()
                    }
                }
            }
            ForEach(items) { item in
                Text(item.label)
            }
        }
        .padding()
        .frame(maxWidth: 480, alignment: .leading)
        .onAppear { focused = .name }
    }
}

@main
struct FormDemoApp: App {
    var body: some Scene {
        WindowGroup("Form Demo") { FormDemo() }
    }
}
