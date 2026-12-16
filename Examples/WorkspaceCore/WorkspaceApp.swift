// Workspace: weather stations with made-up readings, the framework's phase 2 in one app. A
// sidebar of stations, each with a service form, a sortable table of hourly readings and charts
// of its days; an edit sheet; a Station menu with keyboard shortcuts; deep links; and animated
// changes. The same code runs in the browser, as a desktop app, and on a server.

import SparApp
import SparCharts
import SparDataGrid
import SparForms
import SparUpdates

// MARK: Data

struct Station: Identifiable, Hashable, Codable {
    let id: Int
    var name: String
    var region: String
    /// Meters above sea level, as the user typed it.
    var elevation: String
    var isOnline: Bool
    var commissioned: CalendarDate?
    var nextService: CalendarDate?
    /// The share of hours it should be reporting, as a fraction.
    var uptimeTarget: Decimal?
}

struct Reading: Identifiable {
    let id: Int
    /// `2026-03-01 14:00`, which sorts as text in time order.
    let time: String
    /// Measurements in whole tenths, so they're exact and always show one decimal.
    let temperature: Int
    let humidity: Int
    let wind: Int
    let rain: Int
}

/// Tenths as text with one decimal: `12.0`, `-0.4`.
func tenths(_ value: Int) -> String {
    "\(value < 0 ? "-" : "")\(abs(value) / 10).\(abs(value) % 10)"
}

/// A day's summary of a station's readings.
struct Day {
    let date: Date
    let label: String
    let kind: String
    let value: Decimal
}

/// The same numbers every run, from a seed.
struct Seeded {
    private var state: UInt64

    init(_ seed: Int) {
        state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 2026
        // Nearby seeds start close together; a few draws spread them apart.
        for _ in 0..<4 {
            _ = next(2)
        }
    }

    mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }
}

let regions = ["Coast", "Valley", "Ridge", "Plateau"]
let stationNames = [
    "Alder Point", "Basalt Gap", "Cinder Flats", "Dune Reach", "Elk Hollow", "Fern Bluff",
    "Granite Saddle", "Heron Marsh", "Ice Lake", "Juniper Mesa", "Kestrel Ridge", "Lupine Meadow",
]

func makeStation(id: Int, name: String) -> Station {
    var random = Seeded(id)
    return Station(
        id: id, name: name, region: regions[random.next(regions.count)],
        elevation: String(120 + random.next(2400)), isOnline: random.next(6) != 0,
        commissioned: CalendarDate(year: 2018 + random.next(7), month: 1 + random.next(12), day: 1),
        nextService: CalendarDate(year: 2026, month: 5 + random.next(6), day: 1 + random.next(28)),
        uptimeTarget: Decimal(95 + random.next(5)) / 100)
}

/// How many days of readings each station has, from March 1, 2026.
let dayCount = 60

/// The calendar date `offset` days after March 1, 2026.
func day(_ offset: Int) -> (month: Int, day: Int) {
    offset < 31 ? (3, offset + 1) : (4, offset - 30)
}

/// Whether `text` includes `part`. `String.contains(_:)` would do, but in Wasm it brings in
/// Swift's string-processing library, about 200 KB compressed (`docs/toolchain.md`).
func includes(_ text: String, _ part: String) -> Bool {
    let text = Array(text)
    let part = Array(part)
    guard part.count <= text.count else { return false }
    return (0...(text.count - part.count)).contains { start in
        text[start..<(start + part.count)].elementsEqual(part)
    }
}

/// Text without the spaces around it.
func trimmed(_ text: String) -> String {
    String(text.drop { $0 == " " }.reversed().drop { $0 == " " }.reversed())
}

private func pad(_ value: Int) -> String {
    value < 10 ? "0\(value)" : "\(value)"
}

/// A station's hourly readings: a daily cycle, a slow trend and some noise, in exact tenths.
func readings(for station: Station) -> [Reading] {
    var random = Seeded(station.id * 31 + 7)
    let base = [12, 16, 6, 9][regions.firstIndex(of: station.region) ?? 0] * 10
    return (0..<(dayCount * 24)).map { hour in
        let (month, date) = day(hour / 24)
        let clock = hour % 24
        // Warmest mid-afternoon, coldest before dawn: a triangle wave, in tenths.
        let cycle = (12 - abs(clock - 15)) * 6
        let trend = hour / 24 * 2
        let tenths = base + cycle + trend + random.next(30) - 15
        let raining = random.next(10) == 0
        return Reading(
            id: hour, time: "2026-\(pad(month))-\(pad(date)) \(pad(clock)):00",
            temperature: tenths, humidity: 40 + random.next(55), wind: random.next(400),
            rain: raining ? 1 + random.next(80) : 0)
    }
}

/// Each day's high and low, and its rainfall.
func days(of readings: [Reading]) -> (temperatures: [Day], rain: [Day]) {
    var temperatures: [Day] = []
    var rain: [Day] = []
    for offset in 0..<dayCount {
        let hours = readings[(offset * 24)..<(offset * 24 + 24)]
        let (month, date) = day(offset)
        // Noon UTC, so the date reads the same in every time zone around the world's middle.
        let when = Date(timeIntervalSince1970: Double(1_772_366_400 + offset * 86_400))
        let label = "\(["Mar", "Apr"][month - 3]) \(date)"
        let high = hours.map(\.temperature).max() ?? 0
        let low = hours.map(\.temperature).min() ?? 0
        temperatures.append(Day(date: when, label: label, kind: "High", value: Decimal(high) / 10))
        temperatures.append(Day(date: when, label: label, kind: "Low", value: Decimal(low) / 10))
        let total = hours.reduce(0) { $0 + $1.rain }
        rain.append(Day(date: when, label: label, kind: "Rain", value: Decimal(total) / 10))
    }
    return (temperatures, rain)
}

// MARK: The model

/// Where the detail column is: a station, a station's rainfall, or the field kit.
enum Route: Hashable, Codable {
    case station(Int)
    case rainfall(Int)
    case kit
}

/// Where a piece of the field kit is kept.
enum KitPlace: String, CaseIterable, Hashable {
    case van = "In the van"
    case depot = "At the depot"
}

/// A piece of the field kit, which the user drags between places.
struct KitItem: Identifiable, Hashable {
    let id: Int
    let name: String
}

/// The app's state, shared by the window's views and the Station menu.
@MainActor
@Observable
final class Workspace {
    var stations: [Station] = stationNames.enumerated().map {
        makeStation(id: $0.offset + 1, name: $0.element)
    }
    var path: [Route] = []
    var search = ""
    var isEditing = false
    var isConfirmingRemoval = false
    var kit: [KitPlace: [KitItem]] = [
        .van: [
            KitItem(id: 1, name: "Rain gauge"), KitItem(id: 2, name: "Anemometer"),
            KitItem(id: 3, name: "Spare battery"),
        ],
        .depot: [KitItem(id: 4, name: "Solar panel"), KitItem(id: 5, name: "Data logger")],
    ]
    private var nextID = stationNames.count + 1

    /// The station the detail shows, if any.
    var selected: Station? {
        guard case .station(let id)? = path.first else { return nil }
        return stations.first { $0.id == id }
    }

    var visibleStations: [Station] {
        let query = trimmed(search).lowercased()
        return query.isEmpty
            ? stations
            : stations.filter {
                includes($0.name.lowercased(), query) || includes($0.region.lowercased(), query)
            }
    }

    func select(_ station: Station) {
        path = [.station(station.id)]
    }

    func addStation() {
        let station = makeStation(id: nextID, name: "New Station \(nextID - stationNames.count)")
        nextID += 1
        withAnimation {
            stations.append(station)
        }
        search = ""
        select(station)
        isEditing = true
    }

    func removeSelected() {
        guard let selected else { return }
        withAnimation {
            stations.removeAll { $0.id == selected.id }
        }
        path = []
    }

    /// How many pieces the van holds.
    static let vanCapacity = 3

    /// Why `place` can't take `item`, or `nil` when it can: a full van takes no more pieces.
    func refusal(of item: KitItem, at place: KitPlace) -> String? {
        let held = kit[place] ?? []
        guard place == .van, !held.contains(item), held.count >= Self.vanCapacity else {
            return nil
        }
        return "The van holds \(Self.vanCapacity) pieces"
    }

    /// Moves pieces of the kit to the end of `place`.
    func move(_ items: [KitItem], to place: KitPlace) {
        for item in items {
            for each in KitPlace.allCases {
                kit[each]?.removeAll { $0.id == item.id }
            }
            kit[place, default: []].append(item)
        }
    }

    func update(_ station: Station) {
        if let index = stations.firstIndex(where: { $0.id == station.id }) {
            stations[index] = station
        }
    }
}

// MARK: Views

struct Sidebar: View {
    let workspace: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Stations").font(.headline)
                TextField("Search stations", text: Bindable(workspace).search)
            }
            .padding([.top, .horizontal])
            List(workspace.visibleStations, selection: selection) { station in
                Text(station.name + (station.isOnline ? "" : " (offline)"))
                    .transition(.slide.combined(with: .opacity))
            }
            .animation(.snappy, value: workspace.search)
            if workspace.visibleStations.isEmpty {
                Text("No station matches “\(workspace.search)”.").font(.caption)
                    .padding(.horizontal)
            }
        }
    }

    /// The selected station is the one the detail shows; choosing a row shows its screen.
    private var selection: Binding<Int?> {
        Binding(
            get: { workspace.selected?.id },
            set: { id in
                if let station = workspace.stations.first(where: { $0.id == id }) {
                    workspace.select(station)
                }
            })
    }
}

/// The station menu's buttons, in the window so the browser has them too.
struct StationActions: View {
    let workspace: Workspace

    var body: some View {
        HStack {
            Button("New Station") { workspace.addStation() }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button("Edit Station…") { workspace.isEditing = true }
                .keyboardShortcut("e")
                .disabled(workspace.selected == nil)
            Button("Remove Station…") { workspace.isConfirmingRemoval = true }
                .keyboardShortcut(.delete)
                .disabled(workspace.selected == nil)
        }
        .buttonStyle(.bordered)
    }
}

struct StationView: View {
    let workspace: Workspace
    let station: Station
    @State private var sortOrder: [KeyPathComparator<Reading>] = []
    @State private var selection = Set<Int>()
    @State private var serviceIsValid = true

    var body: some View {
        let all = readings(for: station)
        let summary = days(of: all)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(station.name).font(.title)
                    Text(
                        "\(station.region) · \(station.elevation) m · "
                            + (station.isOnline ? "Online" : "Offline")
                    )
                    .font(.caption)
                }
                Spacer()
                NavigationLink("Rainfall", value: Route.rainfall(station.id))
            }
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Service").font(.headline)
                    Form(isValid: $serviceIsValid) {
                        PercentField("Uptime target", value: binding(\.uptimeTarget))
                            .validate { value in
                                guard let value else { return "Enter a target" }
                                return value > 1 ? "At most 100%" : nil
                            }
                        DateField("Next service", value: binding(\.nextService))
                            .validate { $0 == nil ? "Pick a date" : nil }
                    }
                }
                .frame(width: 280, alignment: .topLeading)
                Chart(summary.temperatures) { day in
                    LineMark(x: .value("Day", day.date), y: .value("Temperature", day.value))
                        .foregroundStyle(by: .value("Kind", day.kind))
                }
                .chartTitle("Daily high and low, °C")
                .frame(maxWidth: .infinity)
            }
            .frame(height: 240)
            Text(caption(all))
            Table(all, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Time", value: \.time).width(160)
                TableColumn("Temperature", value: \.temperature) {
                    Text("\(tenths($0.temperature)) °C")
                }
                .numeric()
                TableColumn("Humidity", value: \.humidity) { Text("\($0.humidity)%") }.numeric()
                TableColumn("Wind", value: \.wind) { Text("\(tenths($0.wind)) km/h") }.numeric()
                TableColumn("Rain", value: \.rain) { Text("\(tenths($0.rain)) mm") }.numeric()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(station.name)
    }

    /// A binding to one of the station's fields, writing through to the workspace.
    private func binding<Value>(_ keyPath: WritableKeyPath<Station, Value>) -> Binding<Value> {
        let workspace = workspace
        let id = station.id
        return Binding(
            get: {
                workspace.stations.first { $0.id == id }?[keyPath: keyPath]
                    ?? station[keyPath: keyPath]
            },
            set: { value in
                guard var current = workspace.stations.first(where: { $0.id == id }) else { return }
                current[keyPath: keyPath] = value
                workspace.update(current)
            })
    }

    private func caption(_ all: [Reading]) -> String {
        guard !selection.isEmpty else { return "\(all.count) hourly readings" }
        let picked = all.filter { selection.contains($0.id) }
        let rain = picked.reduce(0) { $0 + $1.rain }
        return "\(picked.count) selected, with \(tenths(rain)) mm of rain"
    }
}

struct RainfallView: View {
    let station: Station

    var body: some View {
        let rain = days(of: readings(for: station)).rain
        VStack(alignment: .leading, spacing: 12) {
            Text("Rainfall at \(station.name)").font(.title)
            Chart(rain) { day in
                BarMark(x: .value("Day", day.label), y: .value("Rain", day.value))
            }
            .chartTitle("Daily rainfall, mm")
            .frame(maxWidth: .infinity)
            .frame(height: 280)
        }
        .padding()
        .navigationTitle("Rainfall at \(station.name)")
    }
}

/// The field kit in two places; a piece dragged to the other place, or moved there from the
/// keyboard, is kept there. The van holds three pieces, so a full van refuses another, and says
/// why as soon as the drag starts.
struct KitView: View {
    let workspace: Workspace
    @State private var states: [KitPlace: DropState] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Field kit").font(.title)
            HStack(alignment: .top, spacing: 16) {
                ForEach(KitPlace.allCases, id: \.self) { place in
                    column(place)
                }
            }
        }
        .padding()
        .navigationTitle("Field kit")
    }

    private func column(_ place: KitPlace) -> some View {
        let items = workspace.kit[place] ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text(place.rawValue).font(.headline)
            ForEach(items) { item in
                Text(item.name)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.elevated)
                    .border()
                    .cornerRadius(.medium)
                    .hoverEffect()
                    .draggable(item)
            }
            switch states[place] ?? .idle {
            case .refusing(let reason, _):
                Text(reason).font(.caption)
            case .accepting(isTargeted: true):
                Text("Drop to keep it here").font(.caption)
            default:
                if items.isEmpty {
                    Text("Nothing here").font(.caption)
                }
            }
        }
        .padding(8)
        .frame(width: 240, alignment: .topLeading)
        .border()
        .cornerRadius(.medium)
        .dropDestination(for: KitItem.self) { dropped, _ in
            workspace.move(dropped, to: place)
            return true
        } validate: { item in
            workspace.refusal(of: item, at: place).map { .refuse(reason: $0) } ?? .accept
        } onDropState: { state in
            states[place] = state
        }
        .accessibilityLabel(place.rawValue)
    }
}

/// Edits a draft of the station's name, region and elevation; Escape can't close it while the
/// draft has unsaved changes.
struct StationEditor: View {
    let workspace: Workspace
    let original: Station
    @State private var draft: Station
    @Environment(\.dismiss) private var dismiss

    init(workspace: Workspace, station: Station) {
        self.workspace = workspace
        original = station
        _draft = State(wrappedValue: station)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit station").font(.title)
            TextField("Name", text: $draft.name)
            TextField("Region", text: $draft.region)
            TextField("Elevation (m)", text: $draft.elevation)
            Toggle("Online", isOn: $draft.isOnline)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    workspace.update(draft)
                    dismiss()
                }
                .disabled(trimmed(draft.name).isEmpty)
            }
        }
        .interactiveDismissDisabled(draft != original)
    }
}

struct WorkspaceView: View {
    let workspace: Workspace

    var body: some View {
        NavigationSplitView {
            Sidebar(workspace: workspace)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                StationActions(workspace: workspace).padding()
                NavigationStack(path: Bindable(workspace).path) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Choose a station")
                        NavigationLink("Field kit", value: Route.kit)
                    }
                    .padding()
                    .navigationTitle("Field Stations")
                } destination: { route in
                    switch route {
                    case .kit:
                        KitView(workspace: workspace)
                    case .station(let id):
                        if let station = workspace.stations.first(where: { $0.id == id }) {
                            StationView(workspace: workspace, station: station)
                        } else {
                            Text("That station was removed.").padding()
                        }
                    case .rainfall(let id):
                        if let station = workspace.stations.first(where: { $0.id == id }) {
                            RainfallView(station: station)
                        } else {
                            Text("That station was removed.").padding()
                        }
                    }
                }
            }
        }
        .sheet(isPresented: Bindable(workspace).isEditing) {
            if let station = workspace.selected {
                StationEditor(workspace: workspace, station: station)
            }
        }
        .confirmationDialog(
            "Remove \(workspace.selected?.name ?? "the station")?",
            isPresented: Bindable(workspace).isConfirmingRemoval
        ) {
            Button("Remove", role: .destructive) { workspace.removeSelected() }
        } message: {
            Text("Its readings stay in the archive.")
        }
    }
}

/// The Station menu: in the desktop's menu bar, and in the page's in the browser.
struct StationCommands: Commands {
    let workspace: Workspace

    var body: some Commands {
        CommandMenu("Station") {
            Button("New Station") { workspace.addStation() }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button("Edit \(workspace.selected?.name ?? "Station")…") { workspace.isEditing = true }
                .keyboardShortcut("e")
                .disabled(workspace.selected == nil)
            Button("Remove \(workspace.selected?.name ?? "Station")…") {
                workspace.isConfirmingRemoval = true
            }
            .keyboardShortcut(.delete)
            .disabled(workspace.selected == nil)
        }
    }
}

@MainActor let workspace = Workspace()

/// The app, which the `Workspace` executable runs in the browser and on the desktop, and
/// `WorkspaceServer` on a server.
public struct WorkspaceApp: App {
    /// The plugins its screens use: forms, the readings table and the charts.
    public static var plugins: [any FrameworkPlugin.Type] {
        [FormsPlugin.self, DataGridPlugin.self, ChartsPlugin.self]
    }

    /// Creates the app.
    public init() {}

    /// One window of stations, with the Station menu and, in packaged macOS apps, updates.
    public var body: some Scene {
        WindowGroup("Field Stations") { WorkspaceView(workspace: workspace) }
            .commands {
                StationCommands(workspace: workspace)
                UpdateCommands()
            }
            .browserMenuBar(.visible)
    }
}
