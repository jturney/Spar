// Counter: the smallest Spar app, one `@State` value, one `Button` and one `Text`.

import SparUI

struct Counter: View {
    @State private var count = 0

    var body: some View {
        VStack(spacing: 12) {
            Text("Count: \(count)")
                .font(.title.monospacedDigit())
            Button("Increment") { count += 1 }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@main
struct CounterApp: App {
    var body: some Scene {
        WindowGroup("Counter") { Counter() }
    }
}
