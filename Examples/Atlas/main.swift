// Atlas: a NavigationSplitView with a NavigationStack whose path is plain data, with history,
// deep links and titles.

import SparUI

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

struct CityView: View {
    let name: String
    @State private var visits = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.title).navigationTitle(name)
            Text("Visited \(visits) times")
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

@main
struct AtlasApp: App {
    var body: some Scene {
        WindowGroup("Atlas") { Atlas() }
    }
}
