// FormDemo: `TextField`, `Toggle`, conditional content, `ForEach`, focus, a keyboard shortcut, a
// sheet and a confirmation dialog, animated list changes, then a plan form with the Forms plugin's
// fields.

import SparForms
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
    @State private var editingName = false
    @State private var confirmingClear = false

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
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            HStack {
                Button("Add item") {
                    withAnimation {
                        items.append(Item(id: nextID, label: "Item \(nextID)"))
                    }
                    nextID += 1
                }
                .keyboardShortcut(.return)
                Button("Remove first") {
                    if !items.isEmpty {
                        withAnimation { _ = items.removeFirst() }
                    }
                }
                Button("Move last to top") {
                    if let last = items.last {
                        withAnimation(.snappy) {
                            items.removeLast()
                            items.insert(last, at: 0)
                        }
                    }
                }
            }
            HStack {
                Button("Edit name…") { editingName = true }
                Button("Clear items…") { confirmingClear = true }
            }
            ForEach(items) { item in
                Text(item.label)
                    .transition(.slide.combined(with: .opacity))
            }
            PlanForm()
        }
        .animation(.default, value: subscribed)
        .padding()
        .frame(maxWidth: 480, alignment: .leading)
        .onAppear { focused = .name }
        .sheet(isPresented: $editingName) {
            NameEditor(name: $name)
        }
        .confirmationDialog("Remove all items?", isPresented: $confirmingClear) {
            Button("Remove All", role: .destructive) { items = [] }
        } message: {
            Text("The list starts over from empty.")
        }
    }
}

/// A savings plan, with the Forms plugin's fields: Save checks every field first.
struct PlanForm: View {
    @State private var monthly: Decimal?
    @State private var rate: Decimal?
    @State private var start: CalendarDate?
    @State private var isValid = false
    @State private var triedToSave = false
    @State private var saved: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Plan").font(.headline)
            Form(isValid: $isValid, showsAllMessages: triedToSave) {
                CurrencyField("Monthly savings", value: $monthly, currency: "USD")
                    .validate { $0 == nil ? "Enter an amount" : nil }
                PercentField("Savings rate", value: $rate)
                    .validate { ($0 ?? 0) > 1 ? "At most 100%" : nil }
                DateField("Start date", value: $start)
                    .validate { $0 == nil ? "Pick a start date" : nil }
            }
            Button("Save plan") {
                if isValid, let start {
                    withAnimation { saved = "Plan saved, starting \(start)" }
                } else {
                    triedToSave = true
                }
            }
            if let saved {
                Text(saved)
            }
        }
    }
}

/// Edits a draft of the name; Escape can't close it while the draft has unsaved changes.
struct NameEditor: View {
    @Binding var name: String
    @State private var draft: String
    @Environment(\.dismiss) private var dismiss

    init(name: Binding<String>) {
        _name = name
        _draft = State(wrappedValue: name.wrappedValue)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit name").font(.title)
            TextField("Name", text: $draft)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    name = draft
                    dismiss()
                }
            }
        }
        .interactiveDismissDisabled(draft != name)
    }
}

@main
struct FormDemoApp: App {
    static var plugins: [any FrameworkPlugin.Type] { [FormsPlugin.self] }

    var body: some Scene {
        WindowGroup("Form Demo") { FormDemo() }
    }
}
