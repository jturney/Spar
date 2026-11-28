// Atlas: a NavigationSplitView with a NavigationStack whose path is plain data, with history,
// deep links and titles. Each city's screen shows a card from the Stamps extension.

import SparApp

enum Place: Hashable, Codable {
    case city(String)
    case notes(String)
}

/// The sidebar: picking a city shows it in the detail, replacing what was there.
struct CityList: View {
    @Binding var path: [Place]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cities").font(.headline)
            ForEach(["Lisbon", "Kyoto", "Quito"], id: \.self) { city in
                Button(city) { path = [.city(city)] }
            }
        }
        .padding()
    }
}

/// What the Stamps extension's card takes, and what it sends back; the extension defines the
/// same shapes.
struct StampInput: Codable {
    var city: String
}

enum StampEvent: Codable {
    case stamped(city: String)
}

struct CityView: View {
    let name: String
    @State private var visits = 0
    @State private var passport: ExtensionStatus = .loading
    @State private var lastStamp: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.title).navigationTitle(name)
            Text(visits == 1 ? "Visited once" : "Visited \(visits) times")
            // A layout that adapts to the space the screen gives it: a row when there's room,
            // otherwise a column.
            SizeReader { size in
                if size.width >= 520 {
                    HStack(spacing: 24) {
                        Text("\(Int(size.width)) points wide").font(.caption)
                        Text("Wide: one row").font(.caption)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(Int(size.width)) points wide").font(.caption)
                        Text("Narrow: one column").font(.caption)
                    }
                }
            }
            .frame(height: 40)
            HStack {
                Button("Visit") { visits += 1 }
                NavigationLink("Notes", value: Place.notes(name))
            }
            // An extension's card: it runs in its own runtime, and reports back by events.
            ExtensionView(
                "stamps/card", input: StampInput(city: name),
                onStatus: { passport = $0 },
                onEvent: { (event: StampEvent) in
                    if case .stamped(let city) = event {
                        lastStamp = city
                    }
                }
            )
            .frame(height: 120)
            Text(passportLine).font(.caption)
        }
        .padding()
    }

    private var passportLine: String {
        switch passport {
        case .loading: "Opening the passport…"
        case .ready: lastStamp.map { "Stamped for \($0)" } ?? "Not stamped yet"
        case .failed(let reason): "The passport isn't available: \(reason)"
        }
    }
}

struct NotesView: View {
    let name: String

    var body: some View {
        Text("Notes on \(name)")
            .navigationTitle("Notes on \(name)")
            .padding()
    }
}

struct Atlas: View {
    @State private var path: [Place] = []

    var body: some View {
        NavigationSplitView {
            CityList(path: $path)
        } detail: {
            NavigationStack(path: $path) {
                Text("Choose a city").padding().navigationTitle("Atlas")
            } destination: { place in
                switch place {
                case .city(let name): CityView(name: name)
                case .notes(let name): NotesView(name: name)
                }
            }
        }
    }
}

/// The app, which the `Atlas` executable runs in the browser and on the desktop, and
/// `AtlasServer` on a server.
public struct AtlasApp: App {
    /// Creates the app.
    public init() {}

    /// One window of places, each a screen of its own.
    public var body: some Scene {
        WindowGroup("Atlas") { Atlas() }
    }
}
