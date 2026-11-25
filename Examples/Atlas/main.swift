// Atlas: a NavigationStack whose path is plain data, with history, deep links and titles.

import SparUI

enum Place: Hashable, Codable {
    case city(String)
    case notes(String)
}

struct CityList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cities").font(.title).navigationTitle("Atlas")
            ForEach(["Lisbon", "Kyoto", "Quito"], id: \.self) { city in
                NavigationLink(city, value: Place.city(city))
            }
        }
        .padding()
    }
}

struct CityView: View {
    let name: String
    @State private var visits = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.title).navigationTitle(name)
            Text("Visited \(visits) times")
            HStack {
                Button("Visit") { visits += 1 }
                NavigationLink("Notes", value: Place.notes(name))
            }
        }
        .padding()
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
        NavigationStack(path: $path) {
            CityList()
        } destination: { place in
            switch place {
            case .city(let name): CityView(name: name)
            case .notes(let name): NotesView(name: name)
            }
        }
    }
}

@main
struct AtlasApp: App {
    var body: some Scene {
        WindowGroup("Atlas") { Atlas() }
    }
}
