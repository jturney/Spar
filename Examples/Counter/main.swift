// Counter: the smallest Spar app, one `@State` value, one `Button` and one `Text`, with two
// pictures from its `Assets` folder.

import SparUI

struct Counter: View {
    @State private var count = 0

    var body: some View {
        VStack(spacing: 12) {
            Image("counter-mark.png", label: "Concentric teal rings", scale: 2)
            Image(decorative: "counter-divider.svg")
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
    #if DEBUG
        static let assetsSource: String? = #filePath
    #endif

    var body: some Scene {
        WindowGroup("Counter") { Counter() }
    }
}
