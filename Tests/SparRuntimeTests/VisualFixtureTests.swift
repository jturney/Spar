import Foundation
import Observation
import SparCore
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

/// Every primitive in its usual states, for the browser screenshot tests.
private struct Gallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Large title").font(.largeTitle)
            Text("Title").font(.title)
            Text("Headline").font(.headline)
            Text("Body text, the default style, as it reads in a sentence.")
            Text("Caption, for secondary details").font(.caption)
            VStack(alignment: .trailing, spacing: 4) {
                Text("1,234.50").font(.body.monospacedDigit())
                Text("98,111.07").font(.body.monospacedDigit())
            }
            HStack(spacing: 8) {
                Button("Save") {}
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {}
                Button("Off") {}.disabled(true)
            }
            Toggle("Notifications", isOn: .constant(false))
            Toggle("Monthly summary", isOn: .constant(true))
            TextField("Placeholder", text: .constant(""))
            TextField("Name", text: .constant("Ada Lovelace"))
            TextField("Locked", text: .constant("Read only")).disabled(true)
            Divider()
            HStack {
                Text("Leading")
                Spacer()
                Text("Trailing")
            }
        }
        .padding()
        .frame(width: 420)
    }
}

/// The small visual modifiers, each on its own row: opacity, radius and clip, borders, tints and
/// the accent and destructive text colors.
private struct ModifiersFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Opacity").font(.headline)
            HStack(spacing: 8) {
                Button("100%") {}
                Button("60%") {}.opacity(0.6)
                Button("30%") {}.opacity(0.3)
                Text("Dimmed").opacity(0.5)
            }
            Text("Corner radius and clip").font(.headline)
            HStack(spacing: 12) {
                Text("Small").padding().border(.field).cornerRadius(.small)
                Text("Medium").padding().border(.field).cornerRadius(.medium)
                Text("Large").padding().border(.field).cornerRadius(.large)
            }
            HStack(spacing: 12) {
                Text("Circle").frame(width: 72, height: 72).border(.field).clipShape(.circle)
                Text("Capsule").padding().border(.field).clipShape(.capsule)
                Button("Clipped") {}.cornerRadius(.large)
            }
            Text("Borders").font(.headline)
            HStack(spacing: 12) {
                Text("Divider").padding().border()
                Text("Field").padding().border(.field)
                Text("Accent").padding().border(.accent)
                Text("Destructive").padding().border(.destructive)
            }
            Button("Bordered button") {}.buttonStyle(.bordered).border(.accent).cornerRadius(
                .medium)
            Text("Tint").font(.headline)
            HStack(spacing: 12) {
                Button("Default") {}
                Button("Destructive") {}.tint(.destructive)
                HStack { Button("Back to accent") {}.tint(.accent) }.tint(.destructive)
            }
            HStack(spacing: 12) {
                Toggle("Tinted", isOn: .constant(true)).tint(.destructive)
                Toggle("Plain", isOn: .constant(true))
            }
            Text("Foreground").font(.headline)
            HStack(spacing: 12) {
                Text("Accent").foregroundStyle(.accent)
                Text("Destructive").foregroundStyle(.destructive)
                Text("Primary").foregroundStyle(.primary)
                Text("Secondary").foregroundStyle(.secondary)
            }
            Text("Accessibility").font(.headline)
            HStack(spacing: 12) {
                Button("Run") {}.accessibilityHint("Starts the nightly run")
                Text("★★★★☆").accessibilityLabel("Four out of five stars")
                Text("Decoration").accessibilityHidden()
            }
        }
        .padding()
        .frame(width: 520)
    }
}

/// Toggle styles and control sizes.
private struct TogglesFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Toggle styles").font(.headline)
            HStack(spacing: 24) {
                Toggle("Switch on", isOn: .constant(true))
                Toggle("Switch off", isOn: .constant(false))
                Toggle("Checked", isOn: .constant(true)).toggleStyle(.checkbox)
                Toggle("Unchecked", isOn: .constant(false)).toggleStyle(.checkbox)
            }
            HStack(spacing: 24) {
                Toggle("Disabled on", isOn: .constant(true)).toggleStyle(.checkbox)
                    .disabled(true)
                Toggle("Disabled off", isOn: .constant(false)).toggleStyle(.checkbox)
                    .disabled(true)
            }
            Text("Control sizes").font(.headline)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(["Small", "Regular", "Large"], id: \.self) { name in
                    HStack(spacing: 12) {
                        Button(name) {}
                        TextField(name, text: .constant(""))
                        Toggle(name, isOn: .constant(true)).toggleStyle(.checkbox)
                    }
                    .controlSize(
                        name == "Small" ? .small : name == "Large" ? .large : .regular)
                }
            }
        }
        .padding()
        .frame(width: 520, alignment: .leading)
    }
}

private enum FixturePlan: String, CaseIterable, Hashable {
    case free, team, business, legacy

    var title: String { rawValue.capitalized }
}

/// A card with a context menu, plain text without one, and a text field, which keeps the
/// system's editing menu. The plain content sits well below the card, out of the menu's way.
private struct ContextMenuFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Quarterly report", icon: .edit).font(.headline)
                Spacer()
                Text("Draft").font(.caption)
            }
            .padding()
            .frame(width: 388)
            .border(.divider)
            .cornerRadius(.medium)
            .contextMenu {
                Button("Rename") {}
                Button("Duplicate") {}
                Button("Archive") {}.disabled(true)
                Divider()
                Button("Delete", role: .destructive) {}
            }
            Text("Plain text has no context menu of its own.")
                .font(.caption)
                .padding(.top, 140)
            TextField("Name", text: .constant("Ada Lovelace"))
        }
        .padding()
        .frame(width: 420)
    }
}

/// A button with its popover open on the given side. The page is 600 wide and 300 tall, with the
/// button in the middle, or at the right edge to show the popover held inside the window.
private struct PopoverFixture: View {
    let edge: Edge
    var atRightEdge = false

    var body: some View {
        Button("Filters") {}
            .popover(isPresented: .constant(true), edge: edge) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Filters").font(.headline)
                    Toggle("Only unread", isOn: .constant(true))
                    Text("Narrow the list to what changed.").font(.caption)
                }
                .frame(width: 220, alignment: .leading)
            }
            .frame(
                maxWidth: .infinity, maxHeight: .infinity,
                alignment: atRightEdge ? .trailing : .center
            )
            .padding()
            .frame(width: 600, height: 300)
    }
}

/// Pickers in the menu style: closed, empty, disabled, in each control size, and with a long list.
private struct PickersFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Menu").font(.headline)
            HStack(spacing: 16) {
                Picker(
                    "Plan", selection: .constant(FixturePlan.team), options: FixturePlan.allCases
                ) {
                    PickerOption($0.title, isEnabled: $0 != .legacy)
                }
                Picker(
                    "Owner", selection: .constant(FixturePlan?.none), options: FixturePlan.allCases,
                    placeholder: "Choose an owner", clearTitle: "No owner"
                ) { PickerOption($0.title) }
                Picker(
                    "Locked", selection: .constant(FixturePlan.free), options: FixturePlan.allCases
                ) {
                    PickerOption($0.title)
                }.disabled(true)
            }
            Text("Sizes").font(.headline)
            HStack(spacing: 16) {
                Picker(
                    "Small", selection: .constant(FixturePlan.free), options: FixturePlan.allCases
                ) {
                    PickerOption($0.title)
                }.controlSize(.small)
                Picker(
                    "Regular", selection: .constant(FixturePlan.free), options: FixturePlan.allCases
                ) {
                    PickerOption($0.title)
                }
                Picker(
                    "Large", selection: .constant(FixturePlan.free), options: FixturePlan.allCases
                ) {
                    PickerOption($0.title)
                }.controlSize(.large)
            }
            Text("Long list").font(.headline)
            Picker("Number", selection: .constant(120), options: Array(0..<200)) {
                PickerOption("Item \($0)")
            }
        }
        .padding()
        .frame(width: 520, alignment: .leading)
    }
}

/// Pickers as segments and as a radio group: checked, with a disabled option, with nothing
/// chosen, disabled, and in each control size.
private struct RadiosFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Segmented").font(.headline)
            Picker("Plan", selection: .constant(FixturePlan.team), options: FixturePlan.allCases) {
                PickerOption($0.title, isEnabled: $0 != .legacy)
            }.pickerStyle(.segmented)
            Picker("Empty", selection: .constant(FixturePlan?.none), options: FixturePlan.allCases)
            {
                PickerOption($0.title)
            }.pickerStyle(.segmented)
            Picker(
                "Legacy", selection: .constant(FixturePlan.legacy), options: FixturePlan.allCases
            ) {
                PickerOption($0.title, isEnabled: $0 != .legacy)
            }.pickerStyle(.segmented)
            Picker("Locked", selection: .constant(FixturePlan.free), options: FixturePlan.allCases)
            {
                PickerOption($0.title)
            }.pickerStyle(.segmented).disabled(true)
            Text("Segmented sizes").font(.headline)
            HStack(spacing: 16) {
                Picker(
                    "Small", selection: .constant(FixturePlan.free),
                    options: [FixturePlan.free, .team]
                ) {
                    PickerOption($0.title)
                }.pickerStyle(.segmented).controlSize(.small)
                Picker(
                    "Large", selection: .constant(FixturePlan.free),
                    options: [FixturePlan.free, .team]
                ) {
                    PickerOption($0.title)
                }.pickerStyle(.segmented).controlSize(.large)
            }
            Text("Radio group").font(.headline)
            HStack(alignment: .top, spacing: 32) {
                Picker(
                    "Plan", selection: .constant(FixturePlan.team), options: FixturePlan.allCases
                ) {
                    PickerOption($0.title, isEnabled: $0 != .legacy)
                }.pickerStyle(.radioGroup)
                Picker(
                    "Empty", selection: .constant(FixturePlan?.none), options: FixturePlan.allCases
                ) {
                    PickerOption($0.title)
                }.pickerStyle(.radioGroup)
                Picker(
                    "Locked", selection: .constant(FixturePlan.free), options: FixturePlan.allCases
                ) {
                    PickerOption($0.title)
                }.pickerStyle(.radioGroup).disabled(true)
            }
        }
        .padding()
        .frame(width: 520, alignment: .leading)
    }
}

/// Steppers and progress views.
private struct InputsFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Stepper").font(.headline)
            HStack(spacing: 24) {
                Stepper("Quantity", value: .constant(3), in: 0...10)
                Stepper("At minimum", value: .constant(0), in: 0...10)
            }
            HStack(spacing: 24) {
                Stepper("At maximum", value: .constant(10), in: 0...10)
                Stepper("Disabled", value: .constant(3)).disabled(true)
            }
            Text("Stepper sizes").font(.headline)
            HStack(spacing: 24) {
                Stepper("Small", value: .constant(3)).controlSize(.small)
                Stepper("Regular", value: .constant(3))
                Stepper("Large", value: .constant(3)).controlSize(.large)
            }
            Text("Progress").font(.headline)
            VStack(alignment: .leading, spacing: 12) {
                ProgressView("Empty", value: 0)
                ProgressView("Partway", value: 40, total: 100)
                ProgressView("Complete", value: 1)
                ProgressView("Indeterminate").progressViewStyle(.linear)
            }
            HStack(spacing: 24) {
                ProgressView(value: 0).progressViewStyle(.circular)
                ProgressView("40%", value: 0.4).progressViewStyle(.circular)
                ProgressView(value: 1).progressViewStyle(.circular)
                ProgressView("Working")
            }
        }
        .padding()
        .frame(width: 520, alignment: .leading)
    }
}

/// Sliders at both ends and in the middle, continuous and stepped, with and without labels,
/// disabled and at each control size.
private struct SlidersFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Slider").font(.headline)
            Slider("Empty", value: .constant(0), in: 0...100)
            Slider("Volume", value: .constant(40), in: 0...100)
            Slider("Full", value: .constant(100), in: 0...100)
            Slider("Level", value: .constant(0.25), in: 0...1)
            Slider("Price", value: .constant(Decimal(string: "12.5")!), in: 0...50, step: 0.5)
            Text("Labels at the ends").font(.headline)
            Slider(
                "Brightness", value: .constant(60), in: 0...100,
                minimumValueLabel: { Text("Dim") }, maximumValueLabel: { Text("Bright") })
            Slider(
                "Spoken", value: .constant(3), in: 1...5,
                minimumValueLabel: { Text("1") }, maximumValueLabel: { Text("5") }
            ).accessibilityValue("three of five")
            Text("Disabled and sizes").font(.headline)
            Slider("Disabled", value: .constant(40), in: 0...100).disabled(true)
            Slider("Small", value: .constant(40), in: 0...100).controlSize(.small)
            Slider("Large", value: .constant(40), in: 0...100).controlSize(.large)
        }
        .padding()
        .frame(width: 520, alignment: .leading)
    }
}

/// Text editors: empty, with a few lines, past the most lines, with a custom range, disabled.
private struct TextEditorsFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextEditor("Empty notes", text: .constant(""))
            TextEditor("Notes", text: .constant("First line\nSecond line\nThird line\nFourth line"))
            TextEditor(
                "Long", text: .constant((1...12).map { "Line \($0)" }.joined(separator: "\n")))
            TextEditor("Short", text: .constant("One line")).lineLimit(1...2)
            TextEditor("Locked", text: .constant("Read only")).disabled(true)
        }
        .padding()
        .frame(width: 420, alignment: .leading)
    }
}

/// Secure fields: empty, with the prompts of the content types, and disabled.
private struct SecureFieldsFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SecureField("Password", text: .constant(""))
            SecureField("New password", text: .constant(""), contentType: .newPassword)
            TextField("Username", text: .constant(""), contentType: .username)
            SecureField("Locked", text: .constant("")).disabled(true)
        }
        .padding()
        .frame(width: 420, alignment: .leading)
    }
}

/// Search fields: empty, with text, debounced, disabled, in a toolbar's width, as a sidebar's and
/// at the top of a split view's sidebar.
private struct SearchFieldsFixture: View {
    @MainActor static func field(
        _ placement: SearchFieldPlacement, text: String, prompt: String
    ) -> SearchField {
        var field = SearchField(prompt, text: .constant(text))
        field.placement = placement
        return field
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SearchField(text: .constant(""))
            SearchField("Search files", text: .constant("quarterly"), debounce: .milliseconds(250))
            SearchField("Locked", text: .constant("frozen")).disabled(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Toolbar width").font(.caption)
                Self.field(.toolbar, text: "", prompt: "Search")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Sidebar placement").font(.caption)
                Self.field(.sidebar, text: "notes", prompt: "Filter")
            }
            NavigationSplitView {
                Text("Items").searchable(text: .constant("")).padding(8)
            } detail: {
                Text("Detail").padding(8)
            }
            .frame(height: 120)
        }
        .padding()
        .frame(width: 520, alignment: .leading)
    }
}

/// A row of a list fixture.
private struct ListRowItem: Identifiable {
    let id: Int
    let title: String
    let icon: IconName
}

private let listFolders = [
    ListRowItem(id: 1, title: "Inbox", icon: .info),
    ListRowItem(id: 2, title: "Drafts", icon: .edit),
    ListRowItem(id: 3, title: "Sent", icon: .share),
    ListRowItem(id: 4, title: "Archive", icon: .folder),
]

/// Plain lists: one selected row, several selected with sections, and a list of views grouped by
/// `Section`s that selects nothing.
private struct ListsFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("One selected row").font(.caption)
            List(listFolders, selection: .constant(2)) { folder in
                Label(folder.title, icon: folder.icon)
            }
            .listStyle(.plain)
            .frame(width: 240)
            Text("Sections, several selected").font(.caption)
            List(
                sections: [
                    ListSection("Pinned", Array(listFolders.prefix(2))),
                    ListSection("Other", Array(listFolders.dropFirst(2))),
                ], selection: .constant([1, 4])
            ) { Text($0.title) }
            .frame(width: 240)
            Text("Views and sections, no selection").font(.caption)
            List {
                Section("Favorites") {
                    Text("Today")
                    Text("This week")
                }
                Section("Folders") {
                    Text("Archive")
                }
            }
            .frame(width: 240)
        }
        .padding()
        .frame(width: 420, alignment: .leading)
    }
}

/// Ten thousand rows of one height in a list that scrolls in a 320 point frame, with one row far
/// down selected.
private struct WindowedListFixture: View {
    var body: some View {
        List(
            (1...10_000).map { ListRowItem(id: $0, title: "Row \($0)", icon: .info) },
            selection: .constant(9_990)
        ) { item in
            Label(item.title, icon: item.icon)
        }
        .listRowHeight(32)
        .frame(width: 300, height: 320)
    }
}

/// What the animated list fixture shows, changed from outside.
@MainActor
@Observable
private final class MotionRows {
    var items = Array(listFolders.prefix(3))
}

/// A list whose rows slide and fade, over a model that changes in an animation.
private struct ListMotionFixture: View {
    let rows: MotionRows

    var body: some View {
        List(rows.items) { item in
            Text(item.title).transition(.slide.combined(with: .opacity))
        }
        .frame(width: 240)
    }
}

/// A sidebar list in a split view, in the automatic style, with sections, and a plain list
/// beside the same rows in the detail column.
private struct ListsSidebarFixture: View {
    var body: some View {
        NavigationSplitView {
            List(
                sections: [
                    ListSection("Mailboxes", Array(listFolders.prefix(3))),
                    ListSection("Other", Array(listFolders.dropFirst(3))),
                ], selection: .constant(2)
            ) { folder in
                Label(folder.title, icon: folder.icon)
            }
        } detail: {
            List(listFolders, selection: .constant([1, 3])) { Text($0.title) }
                .padding(8)
        }
        .frame(height: 300)
    }
}

/// Icons and labels beside text of each style, and in buttons.
private struct LabelsFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Large title", icon: .gear).font(.largeTitle)
            Label("Title", icon: .gear).font(.title)
            Label("Headline", icon: .gear).font(.headline)
            Label("Body", icon: .gear)
            Label("Caption", icon: .gear).font(.caption)
            HStack(spacing: 8) {
                Button(action: {}) { Label("Save", icon: .save) }
                Button(role: .cancel, action: {}) { Label("Back", icon: .arrowLeft) }
                Button(role: .destructive, action: {}) { Label("Delete", icon: .trash) }
                Button(action: {}) { Label("Next", icon: .chevronRight) }.disabled(true)
            }
            HStack(spacing: 8) {
                Button(action: {}) { Label("Settings", icon: .gear) }
                Button(action: {}) { Label("Search", icon: .search) }
                Button(action: {}) { Label("Share", icon: .share) }
            }
            .labelStyle(.iconOnly)
            Label("Title only", icon: .info).labelStyle(.titleOnly)
            HStack(spacing: 12) {
                Icon(.warning, label: "Warning").foregroundStyle(.negative)
                Icon(.circleCheck, label: "Done").foregroundStyle(.positive)
                Icon(.info, label: "Info").foregroundStyle(.secondary)
                Icon(.star, label: "Starred").frame(width: 32, height: 32)
            }
        }
        .padding()
        .frame(width: 420)
    }
}

/// A sheet over a page, with a field, a toggle and its buttons.
private struct SheetFixture: View {
    var body: some View {
        VStack(alignment: .leading) {
            Text("The page behind the sheet")
            Button("Edit") {}
        }
        .padding()
        .sheet(isPresented: .constant(true)) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Edit record").font(.title)
                TextField("Name", text: .constant("Ada Lovelace"))
                Toggle("Archived", isOn: .constant(false))
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) {}
                    Button("Save") {}
                }
            }
        }
    }
}

/// An alert asking before something destructive.
private struct AlertFixture: View {
    var body: some View {
        Text("The page behind the alert")
            .padding()
            .alert("Delete 3 records?", isPresented: .constant(true)) {
                Button("Delete", role: .destructive) {}
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This can't be undone.")
            }
    }
}

/// Line limits and multiline alignment: one, two and three lines, a limited text in a row, and
/// a short text a limit does not cut.
private struct TextFixture: View {
    static let long =
        "The quick brown fox jumps over the lazy dog while the sun sets behind the hills, and then it keeps running through the fields until the night falls."

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No limit").font(.headline)
            Text(Self.long)
            Text("One line").font(.headline)
            Text(Self.long).lineLimit(1)
            Text("Two lines").font(.headline)
            Text(Self.long).lineLimit(2)
            Text("Three lines").font(.headline)
            Text(Self.long).lineLimit(3)
            Text("Fits within its limit").font(.headline)
            Text("A short text").lineLimit(2)
            Text("Centered, two lines").font(.headline)
            Text(Self.long).lineLimit(2).multilineTextAlignment(.center)
            Text("Trailing, three lines").font(.headline)
            Text(Self.long).lineLimit(3).multilineTextAlignment(.trailing)
            Text("In a row").font(.headline)
            HStack {
                Text(Self.long).lineLimit(1)
                Spacer()
                Button("Open") {}
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("A limit reaches every text inside it: " + Self.long)
                Text("Except one that lifts it: " + Self.long).lineLimit(nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .lineLimit(2)
        }
        // Text wraps only where a container offers it a width, so the column takes the page's.
        .frame(maxWidth: .infinity)
        .padding()
        .frame(width: 360)
    }
}

/// Rows whose children don't fit, in a 300 px column: a secondary text beside a Spacer and a
/// bordered button in a group box, two texts that share what they must give up, a menu picker
/// beside a label, a grid, a scroll view and a text under a context menu; then rows that fit.
private struct RowsFixture: View {
    static let long =
        "A line of text that is far too long to fit beside the other children of its row on one line"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Beside a button").font(.headline)
            GroupBox("Status") {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Updated 2026-12-01 by a long-named reviewer")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Publish") {}.buttonStyle(.bordered)
                    }
                }
            }
            Text("Two texts").font(.headline)
            HStack(alignment: .top) {
                Text("A shorter text, which also wraps")
                Text(Self.long)
            }
            Text("A picker").font(.headline)
            HStack {
                Text("Scope")
                Picker("Scope", selection: .constant("a"), options: ["a", "b"]) {
                    PickerOption(
                        $0 == "a"
                            ? "Archived: kept for reference elsewhere, with its full history"
                            : "Open")
                }
            }
            Text("A grid").font(.headline)
            HStack(alignment: .top) {
                Grid(alignment: .leading) {
                    GridRow {
                        Text("The first column of the grid")
                        Text("The second column, which is the wider of the two")
                    }
                }
                Button("Open") {}
            }
            Text("A scroll view").font(.headline)
            HStack(alignment: .top) {
                Text(Self.long)
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(1...6, id: \.self) { tile in
                            Text("Tile \(tile)").padding().border(.field)
                        }
                    }
                }
            }
            Text("A context menu").font(.headline)
            HStack {
                Text(Self.long).contextMenu { Button("Copy") {} }
                Spacer()
                Button("Open") {}
            }
            Text("Rows that fit").font(.headline)
            HStack {
                Text("Short")
                Spacer()
                Button("Publish") {}
            }
            HStack {
                Text("Name")
                TextField("Name", text: .constant(""))
            }
        }
        .frame(width: 300)
        .padding()
    }
}

/// Views at their ideal size in a 300 px column: a long text beside a Spacer and a button, a text
/// fixed on one axis, and a menu picker in a column narrower than its widest option beside the
/// same picker unfixed.
private struct FixedSizeFixture: View {
    static let long =
        "A line of text that is far too long to fit beside the other children of its row on one line"

    private func picker() -> some View {
        Picker("Scope", selection: .constant("a"), options: ["a", "b"]) {
            PickerOption($0 == "a" ? "Archived: kept for reference" : "Open")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Fixed in a row").font(.headline)
            HStack {
                Text(Self.long).fixedSize()
                Spacer()
                Button("Publish") {}
            }
            Text("Compressing in a row").font(.headline)
            HStack {
                Text(Self.long)
                Spacer()
                Button("Publish") {}
            }
            Text("Horizontal only").font(.headline)
            HStack(alignment: .top) {
                Text(Self.long).fixedSize(horizontal: true, vertical: false)
                Spacer()
            }
            Text("Vertical only").font(.headline)
            Text(Self.long).fixedSize(horizontal: false, vertical: true)
                .frame(width: 150, height: 20)
            Text("A fixed picker").font(.headline)
            picker().fixedSize().frame(width: 150, alignment: .leading)
            Text("An unfixed picker").font(.headline)
            picker().frame(width: 150, alignment: .leading)
        }
        .frame(width: 300)
        .padding()
    }
}

/// Scroll views: a bounded column of buttons that scrolls, with a fixed header and footer around
/// it, and a row of tiles that scrolls sideways.
/// A list of cities in a vertical scroll view; each row picks the widest layout that fits: with
/// a sparkline, without it, or with the temperature under the name.
private struct FitsRow: View {
    let city: String
    let note: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                nameColumn.frame(maxWidth: .infinity, alignment: .leading)
                Text("~~~~").frame(width: 64, height: 24).background(.surface)
                temperatureColumn.frame(width: 72, alignment: .trailing)
                Button("Open") {}.buttonStyle(.borderless)
            }
            HStack(spacing: 12) {
                nameColumn.frame(maxWidth: .infinity, alignment: .leading)
                temperatureColumn.frame(width: 72, alignment: .trailing)
                Button("Open") {}.buttonStyle(.borderless)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    nameColumn
                    temperatureColumn
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Open") {}.buttonStyle(.borderless)
            }
        }
    }

    private var nameColumn: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(city).font(.headline)
            Text(note).font(.caption)
        }
    }

    private var temperatureColumn: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("21 degrees")
            Text("Mon 14 Dec").font(.caption)
        }
    }
}

private struct FitsFixture: View {
    var city = "Lisbon"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                FitsRow(city: city, note: "Clear")
                FitsRow(city: "Oslo", note: "Light snow")
            }
            .padding(8)
        }
    }
}

/// A scroll view that is the window's root view, around a padded column.
private struct ScrollRootFixture: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Root scroll view").font(.headline)
                ForEach(1...6, id: \.self) { row in
                    Button("Row \(row)") {}
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }
}

private struct ScrollFixture: View {
    var rows = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Vertical").font(.headline)
            VStack(alignment: .leading, spacing: 8) {
                Text("Pinned header").font(.caption)
                ScrollView {
                    ForEach(1...rows, id: \.self) { row in
                        Button("Row \(row)") {}
                    }
                }
                Text("Pinned footer").font(.caption)
            }
            .padding(8)
            .border(.field)
            .frame(height: 220)
            Text("Horizontal").font(.headline)
            ScrollView(.horizontal) {
                HStack {
                    ForEach(1...12, id: \.self) { tile in
                        Text("Tile \(tile)").padding().border(.field)
                    }
                }
            }
            .frame(width: 300)
        }
        .padding()
        .frame(width: 360)
    }
}

/// Two panes that fill the window under a row of controls: a fixed-width column of buttons and a
/// column of text, each a scroll view whose box reaches the window's bottom edge, and the text's
/// its right edge too.
private struct ScrollPanesFixture: View {
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Title").font(.headline)
                Spacer()
                Button("Action") {}
            }
            .padding(8)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(1...30, id: \.self) { item in
                            Button("Item \(item)") {}
                        }
                    }
                }
                .frame(width: 240)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(1...12, id: \.self) { paragraph in
                            Text(
                                "Paragraph \(paragraph). The quick brown fox jumps over the lazy dog, "
                                    + "and the dog sleeps on in the afternoon sun."
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
    }
}

/// A scroll view walled in by dividers on all four sides, with a button outside it and controls
/// inside it: a full-width button first and last, so one is flush with each edge, and between them
/// a field, a toggle, segments, a menu picker, a slider, a stepper, a link and lines of text.
private struct ScrollDividersFixture: View {
    var body: some View {
        VStack(spacing: 0) {
            Button("Outside") {}
                .padding(8)
            Divider()
            HStack(spacing: 0) {
                Text("Start").frame(width: 64)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                        } label: {
                            Text("First").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        TextField("Name", text: .constant(""))
                        Toggle("Notifications", isOn: .constant(false))
                        Picker(
                            "Plan", selection: .constant(FixturePlan.team),
                            options: FixturePlan.allCases
                        ) {
                            PickerOption($0.title)
                        }
                        .pickerStyle(.segmented)
                        Picker(
                            "Tier", selection: .constant(FixturePlan.team),
                            options: FixturePlan.allCases
                        ) {
                            PickerOption($0.title)
                        }
                        .pickerStyle(.menu)
                        Slider("Volume", value: .constant(40), in: 0...100)
                        Stepper("Quantity", value: .constant(3), in: 0...10)
                        Link("Help", destination: URL(string: "https://docs.example/help")!)
                        ForEach(1...12, id: \.self) { line in
                            Text("Line \(line). The quick brown fox jumps over the lazy dog.")
                        }
                        Button {
                        } label: {
                            Text("Last").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(width: 280)
                Divider()
                Text("End").frame(width: 64)
            }
            .frame(height: 240)
            Divider()
            Text("Below").padding(8)
        }
    }
}

/// A scroll view in a column that is as large as its content, where nothing scrolls.
private struct ScrollUnboundedFixture: View {
    var body: some View {
        VStack(alignment: .leading) {
            Text("Header")
            ScrollView {
                ForEach(1...10, id: \.self) { row in Text("Entry \(row)") }
            }
            Text("Footer")
        }
    }
}

/// A page that scrolls: a tall sidebar of rows beside a detail column, which holds a grid of cells
/// that scrolls on both axes and a card under it. The scroll view offers no height, so the detail
/// column and its grid are as tall as their content, not as tall as the sidebar, and the card sits
/// right under the grid.
private struct ScrollUnboundedRowFixture: View {
    var body: some View {
        ScrollView {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(1...60, id: \.self) { row in
                        Text("Row \(row)").frame(height: 32)
                    }
                }
                .frame(width: 160)
                VStack(alignment: .leading) {
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(1...8, id: \.self) { row in
                                HStack(spacing: 4) {
                                    ForEach(1...6, id: \.self) { column in
                                        Text("\(row).\(column)").frame(width: 72, height: 40)
                                            .border(.field)
                                    }
                                }
                            }
                        }
                    }
                    Text("Card").padding().border(.field)
                }
                .padding(8)
                .frame(minWidth: 200)
            }
        }
    }
}

/// The same along the other axis: a page that scrolls sideways, with a wide band over a row that
/// holds a grid of cells scrolling on both axes and a card beside it. The scroll view offers no
/// width, so the grid's scroll view is as wide as its cells, and the card sits right beside it.
private struct ScrollUnboundedColumnFixture: View {
    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading) {
                Text("Band").frame(width: 900, height: 40).border(.field)
                HStack(alignment: .top) {
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(1...3, id: \.self) { row in
                                HStack(spacing: 4) {
                                    ForEach(1...3, id: \.self) { column in
                                        Text("\(row).\(column)").frame(width: 72, height: 40)
                                            .border(.field)
                                    }
                                }
                            }
                        }
                    }
                    Text("Card").padding().border(.field)
                }
            }
        }
    }
}

private enum ScrollRoute: Hashable, Codable {
    case detail
}

/// A navigation stack whose root screen holds a scroll view and is hidden under a pushed screen.
private struct ScrollNavigationFixture: View {
    var body: some View {
        NavigationStack(path: .constant([ScrollRoute.detail])) {
            VStack {
                Text("Root screen")
                ScrollView {
                    ForEach(1...60, id: \.self) { row in Text("Entry \(row)") }
                }
            }
        } destination: { _ in
            Text("Detail screen")
        }
    }
}

/// Sections: a settings column of three sections, one with a string title and a footer, one with
/// a view header, and one without a header.
private struct SectionsFixture: View {
    var body: some View {
        VStack(alignment: .leading) {
            Section("Profile") {
                TextField("Name", text: .constant("Ada Lovelace"))
                TextField("Email", text: .constant(""))
            } footer: {
                Text("Shown to people you write to.")
            }
            Section {
                Toggle("Daily summary", isOn: .constant(true))
                Toggle("Product news", isOn: .constant(false))
            } header: {
                HStack {
                    Text("Notifications")
                    Spacer()
                    Text("2 options").font(.caption)
                }
            }
            Section {
                Button("Sign out") {}
            }
        }
        .padding()
        .frame(width: 360)
    }
}

/// Layers: a badge over a button, rows with a selected one, every background style, and a
/// ZStack of an icon-sized tile and its caption.
private struct LayersFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Badge").font(.headline)
            HStack(spacing: 24) {
                Button(action: {}) { Text("Inbox").padding(.trailing, 16) }
                    .overlay(alignment: .topTrailing) {
                        Text("3")
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .background(.destructive)
                            .clipShape(.capsule)
                    }
                Button("Drafts") {}
            }
            Text("Rows").font(.headline)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(["Alpha", "Beta", "Gamma"], id: \.self) { row in
                    Text(row)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(row == "Beta" ? .selection : .surface)
                }
            }
            Text("Backgrounds").font(.headline)
            HStack(spacing: 8) {
                Text("Surface").padding(8).background(.surface)
                Text("Elevated").padding(8).background(.elevated)
                Text("Control").padding(8).background(.control)
            }
            HStack(spacing: 8) {
                Text("Selection").padding(8).background(.selection)
                Text("Accent").padding(8).background(.accent)
                Text("Destructive").padding(8).background(.destructive)
            }
            HStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { index in
                    Text("Tag\(index + 1)").padding(8).background(.category(index))
                }
            }
            Text("View background").font(.headline)
            Text("A tile")
                .padding(12)
                .background {
                    Text("").frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.control)
                        .cornerRadius(.large)
                }
            Text("ZStack").font(.headline)
            ZStack(alignment: .bottomLeading) {
                Text("").frame(width: 160, height: 64).background(.surface).border(.divider)
                Text("Caption").font(.caption).padding(6)
            }
        }
        .padding()
        .frame(width: 360)
    }
}

/// Grids: a settings panel of labels and values with a flexible value column, a table of figures
/// with aligned columns, and a note spanning the columns.
private struct GridFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Settings").font(.headline)
            Grid(alignment: .leading, columnAlignments: [.trailing]) {
                GridRow {
                    Text("Name").foregroundStyle(.secondary)
                    TextField("Name", text: .constant("Ada Lovelace"))
                        .frame(maxWidth: .infinity)
                }
                GridRow {
                    Text("Email").foregroundStyle(.secondary)
                    TextField("Email", text: .constant("ada@example.com"))
                        .frame(maxWidth: .infinity)
                }
                Divider()
                GridRow {
                    Text("Alerts").foregroundStyle(.secondary)
                    Toggle("Daily summary", isOn: .constant(true))
                }
                GridRow {
                    Text("Theme").foregroundStyle(.secondary)
                    HStack {
                        Button("Light") {}
                        Button("Dark") {}
                    }
                }
                GridRow {
                    Text("Changes apply the next time the app starts.")
                        .font(.caption)
                        .gridCellColumns(2)
                }
            }
            Text("Figures").font(.headline)
            Grid(
                alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4,
                columnAlignments: [.leading, .trailing, .trailing]
            ) {
                GridRow {
                    Text("Item").font(.caption)
                    Text("Qty").font(.caption)
                    Text("Price").font(.caption)
                }
                Divider()
                GridRow {
                    Text("Notebook")
                    Text("12").font(.body.monospacedDigit())
                    Text("4.50").font(.body.monospacedDigit())
                }
                GridRow {
                    Text("Pencil case")
                    Text("3").font(.body.monospacedDigit())
                    Text("12.00").font(.body.monospacedDigit())
                }
                GridRow {
                    Text("Total").font(.headline)
                    Text("15").font(.body.monospacedDigit())
                    Text("90.00").font(.body.monospacedDigit())
                }
            }
        }
        .padding()
        .frame(width: 400)
    }
}

/// Buttons in the plain style: the label alone, in the color and font of the text around it.
private struct ButtonsFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Plain").font(.headline)
            VStack(alignment: .leading, spacing: 8) {
                Button("Plain button") {}
                Button("Plain destructive", role: .destructive) {}
                Button("Plain disabled") {}.disabled(true)
                Button {
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("A note").font(.headline)
                        Text("With a secondary line").foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading) { Button("Plain in secondary") {} }
                    .foregroundStyle(.secondary)
                Menu("Plain menu") { Button("Copy") {} }
            }
            .buttonStyle(.plain)
            HStack(spacing: 8) {
                Button("Default") {}
                Button("Bordered") {}.buttonStyle(.bordered)
            }
        }
        .padding()
        .frame(width: 420)
    }
}

/// Buttons whose labels are flexible, which fill the button and lay out inside it, beside one
/// whose label isn't, which stays centered.
private struct ButtonLabelFillFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
            } label: {
                HStack {
                    Text("short").lineLimit(2)
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.borderless)
            Button {
            } label: {
                HStack {
                    Text("plain short")
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)
            Button {
            } label: {
                Text("framed").frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.bordered)
            HStack(alignment: .top) {
                Button {
                } label: {
                    VStack {
                        Spacer(minLength: 0)
                        Text("bottom")
                    }
                }
                .buttonStyle(.bordered)
                Text("A taller neighbor of three lines").frame(width: 80)
            }
            Button("Centered") {}
        }
        .frame(width: 240)
    }
}

/// A card that is tapped as a whole, with controls of its own inside that keep their clicks, a
/// view that is dragged, and a view inside with a double tap of its own.
private struct TapsFixture: View {
    static let docs = URL(string: "https://example.com/docs")!

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A note with a bold idea")
            HStack(spacing: 8) {
                Menu("More") { Button("Copy") {} }
                Button("Pin") {}
                Toggle("Starred", isOn: .constant(false))
                Link("Docs", destination: Self.docs)
            }
            HStack(spacing: 8) {
                Text("Drag me").padding(4).draggable(7)
                Text("Double").padding(4).onTapGesture(count: 2) {}
            }
        }
        .padding()
        .onTapGesture {}
        .frame(width: 360)
    }
}

/// Text in runs: styles, fonts, wrapping, a line limit and long words across runs, and links that
/// open natively and that the app opens itself.
private struct TextRunsFixture: View {
    static func link(_ title: String, _ address: String) -> Text {
        var string = AttributedString(title)
        string.link = URL(string: address)
        return Text(string)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A note with a ") + Text("bold").bold() + Text(" word, an ")
                + Text("italic").italic() + Text(" one, some ") + Text("code").monospaced()
                + Text(", a ") + Text("struck").strikethrough() + Text(" word and a ")
                + Text("colored").foregroundStyle(.accent) + Text(" one.")
            (Text("Heading ") + Text("in two runs").foregroundStyle(.secondary)).font(.title)
            HStack(spacing: 12) {
                Text("Thin").font(.body.weight(.thin))
                Text("Light").font(.body.weight(.light))
                Text("Medium").font(.body.weight(.medium))
                Text("Heavy").font(.body.weight(.heavy))
                Text("Black").font(.body.weight(.black))
                Text("Italic").font(.body.italic())
                Text("Mono").font(.body.monospaced())
            }
            (Text("Runs that wrap: the first part, then ")
                + Text("a bold part that runs on to the next line").bold()
                + Text(" and a last plain part."))
                .frame(width: 200, alignment: .leading)
            (Text("Two lines at most: ") + Text("a bold run that goes on").bold()
                + Text(" and a plain run that goes on past the second line."))
                .lineLimit(2)
                .frame(width: 200, alignment: .leading)
            (Text("Long: ") + Text("Pneumonoultramicroscopicsilicovolcanoconiosis").bold())
                .frame(width: 160, alignment: .leading)
            HStack {
                Text("Row: a ") + Text("Extraordinarily").bold() + Text(" long one")
                Text("beside")
            }
            .frame(width: 200, alignment: .leading)
            Grid {
                GridRow {
                    Text("Cell")
                    Text("Grid: an ") + Text("Extraordinarily").bold() + Text(" long one")
                }
            }
            .frame(width: 200, alignment: .leading)
            Text("Read the ") + Self.link("guide", "https://docs.example/guide")
                + Text(" or write to ") + Self.link("help", "mailto:help@docs.example")
                + Text(".")
            (Text("Open ") + Self.link("the note", "app://note/7") + Text(" or ")
                + Self.link("run it", "javascript:void(0)") + Text("."))
                .environment(\.openURL, OpenURLAction { _ in .handled })
        }
        .padding()
        .frame(width: 440)
    }
}

/// Images: a captioned picture, fit against fill, aspect ratios and pixel sizes.
private struct ImagesFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Captioned").font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                Image(data: TestImages.scene, type: .png, label: "A harbor at dusk")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 240)
                    .cornerRadius(.medium)
                Text("A harbor at dusk").font(.caption).foregroundStyle(.secondary)
            }
            Text("Caption over the picture").font(.headline)
            Image(data: TestImages.scene, type: .png, label: "A harbor at dusk")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 240)
                .overlay(alignment: .bottomLeading) {
                    Text("Harbor").font(.caption).padding(4).background(.surface)
                }
            Text("Fit and fill in 120 by 120").font(.headline)
            HStack(spacing: 16) {
                Image(data: TestImages.scene, type: .png, label: "Fit")
                    .resizable().scaledToFit().frame(width: 120, height: 120).border(.field)
                Image(data: TestImages.scene, type: .png, label: "Fill")
                    .resizable().scaledToFill().frame(width: 120, height: 120).border(.field)
            }
            Text("Aspect ratio").font(.headline)
            HStack(spacing: 16) {
                Image(data: TestImages.scene, type: .png, label: "Square, filled")
                    .resizable().aspectRatio(1, contentMode: .fill).frame(width: 100)
                Image(data: TestImages.square, type: .png, label: "Wide, fitted")
                    .resizable().aspectRatio(16.0 / 9.0, contentMode: .fit).frame(width: 160)
                    .border(.field)
            }
            Text("Ratio in a frame").font(.headline)
            Image(data: TestImages.scene, type: .png, label: "Ratio in a frame")
                .resizable().aspectRatio(2, contentMode: .fit).frame(width: 120, height: 120)
                .border(.field)
            Text("Pixel size").font(.headline)
            HStack(spacing: 16) {
                Image(data: TestImages.scene, type: .png, label: "At 2x", scale: 2)
                Image(decorative: TestImages.square, type: .png, scale: 4)
            }
        }
        .padding()
        .frame(width: 400)
    }
}

/// A scroll view in the middle of a page that is taller than the window, with a reader whose
/// proxy the test keeps, to scroll to a row.
private struct ScrollToFixture: View {
    let keepProxy: @MainActor (ScrollViewProxy) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            let _ = keepProxy(proxy)
            VStack(alignment: .leading, spacing: 8) {
                Text("Above the scroll view").frame(height: 600)
                ScrollView {
                    ForEach(1...40, id: \.self) { row in
                        Text("Item \(row)")
                    }
                    Text("Last item").id("last")
                }
                .frame(width: 300, height: 200)
                Text("Below the scroll view").frame(height: 600)
            }
            .padding()
        }
    }
}

/// A toolbar with an item in each placement: icon-only buttons with tooltips, a title, and a menu.
private struct ToolbarFixture: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The view below the bar.")
            Text("Items keep the order they are written in.").font(.caption)
        }
        .padding()
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                } label: {
                    Label("Back", icon: .arrowLeft).labelStyle(.iconOnly)
                }
                .help("Back")
            }
            ToolbarItem(placement: .principal) {
                Text("Notes").font(.headline)
            }
            ToolbarItem(placement: .secondaryAction) {
                Button {
                } label: {
                    Label("Filter", icon: .filter).labelStyle(.iconOnly)
                }
                .help("Filter")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Button("Rename") {}
                    Button("Share") {}
                } label: {
                    Label("More", icon: .ellipsis).labelStyle(.iconOnly)
                }
                Button {
                } label: {
                    Label("New note", icon: .plus).labelStyle(.iconOnly)
                }
                .help("New note")
            }
        }
        .frame(width: 560, height: 200, alignment: .topLeading)
    }
}

/// A split view whose columns each have a toolbar over a long, scrolling list. The page gives it
/// its size, 720 by 360.
private struct ToolbarSplitFixture: View {
    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(1...40, id: \.self) { row in Text("Folder \(row)") }
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .navigation) { Text("Folders").font(.headline) }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                    } label: {
                        Label("New folder", icon: .plus).labelStyle(.iconOnly)
                    }
                    .help("New folder")
                }
            }
        } detail: {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(1...60, id: \.self) { row in Text("Note \(row)") }
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .principal) { Text("Notes").font(.headline) }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                    } label: {
                        Label("New note", icon: .plus).labelStyle(.iconOnly)
                    }
                    .help("New note")
                }
                ToolbarItem(placement: .primaryAction) {
                    TextField("Search", text: .constant(""))
                }
            }
        }
    }
}

/// A split view with no toolbar: a long sidebar, and a detail that is a navigation stack whose
/// top screen is long, over a hidden root screen. The page gives it its size, 720 by 360.
private struct SplitPlainFixture: View {
    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(1...40, id: \.self) { row in Text("Folder \(row)") }
            }
            .padding()
        } detail: {
            NavigationStack(path: .constant([ScrollRoute.detail])) {
                Text("Root screen")
            } destination: { _ in
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(1...60, id: \.self) { row in Text("Entry \(row)") }
                }
                .padding()
            }
        }
    }
}

/// Keeps `Tests/VisualFixtures/` in step with the runtime. The browser tests apply the frames
/// with the built stylesheet and compare screenshots.
///
/// Run with `SPAR_REGENERATE_FIXTURES=1` to rewrite them after an intended change.
@MainActor
@Suite struct VisualFixtureTests {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("VisualFixtures")

    private static func view(named name: String) -> any View {
        switch name {
        case "sheet": SheetFixture()
        case "alert": AlertFixture()
        case "modifiers": ModifiersFixture()
        case "toggles": TogglesFixture()
        case "inputs": InputsFixture()
        case "sliders": SlidersFixture()
        case "texteditors": TextEditorsFixture()
        case "securefields": SecureFieldsFixture()
        case "searchfields": SearchFieldsFixture()
        case "pickers": PickersFixture()
        case "contextmenu": ContextMenuFixture()
        case "lists": ListsFixture()
        case "lists-sidebar": ListsSidebarFixture()
        case "popover-bottom": PopoverFixture(edge: .bottom)
        case "popover-top": PopoverFixture(edge: .top)
        case "popover-leading": PopoverFixture(edge: .leading)
        case "popover-trailing": PopoverFixture(edge: .trailing)
        case "popover-clamped": PopoverFixture(edge: .bottom, atRightEdge: true)
        case "radios": RadiosFixture()
        case "toolbar": ToolbarFixture()
        case "toolbar-split": ToolbarSplitFixture()
        case "split-plain": SplitPlainFixture()
        case "labels": LabelsFixture()
        case "text": TextFixture()
        case "rows": RowsFixture()
        case "fixedsize": FixedSizeFixture()
        case "scroll", "scroll-grown": ScrollFixture()
        case "scroll-root": ScrollRootFixture()
        case "scroll-panes": ScrollPanesFixture()
        case "scroll-dividers": ScrollDividersFixture()
        case "scroll-unbounded": ScrollUnboundedFixture()
        case "scroll-unbounded-row": ScrollUnboundedRowFixture()
        case "scroll-unbounded-column": ScrollUnboundedColumnFixture()
        case "scroll-navigation": ScrollNavigationFixture()
        case "sections": SectionsFixture()
        case "layers": LayersFixture()
        case "grid": GridFixture()
        case "fits", "fits-longer-city": FitsFixture()
        case "images": ImagesFixture()
        case "buttons": ButtonsFixture()
        case "button-label-fill": ButtonLabelFillFixture()
        case "taps": TapsFixture()
        case "text-runs": TextRunsFixture()
        default: Gallery()
        }
    }

    @Test(arguments: [
        "gallery", "sheet", "alert", "modifiers", "toggles", "inputs", "sliders", "texteditors",
        "securefields", "searchfields", "labels", "text", "rows", "fixedsize", "scroll",
        "scroll-grown", "scroll-navigation", "scroll-root", "scroll-panes", "scroll-dividers",
        "scroll-unbounded", "scroll-unbounded-row", "scroll-unbounded-column", "sections",
        "layers", "grid", "fits", "fits-longer-city", "scroll-to", "scroll-to-call", "images",
        "pickers", "buttons", "button-label-fill", "taps", "text-runs",
        "radios", "contextmenu", "lists",
        "lists-sidebar",
        "popover-bottom", "popover-top", "popover-leading", "popover-trailing", "popover-clamped",
        "toolbar", "toolbar-split", "split-plain",
    ])
    func fixtureMatchesTheRuntime(_ name: String) throws {
        let makeView = { Self.view(named: name) }
        var frames: [PatchFrame] = []
        let scheduler = ManualFrameScheduler()
        let runtime = Runtime(
            scheduler: scheduler, sink: { frames.append($0) },
            onWarning: { Issue.record("warning: \($0)") })
        var proxy: ScrollViewProxy?
        if name.hasPrefix("scroll-to") {
            runtime.mount(ScrollToFixture { proxy = $0 })
        } else {
            runtime.mount(makeView())
        }
        var bytes = try #require(frames.first).encoded()
        if name == "scroll-to-call" {
            // The frame a scrollTo to the 25th row sends, after the mount frame.
            try #require(proxy).scrollTo(25, anchor: .top)
            scheduler.runPendingFrames()
            bytes = try #require(frames.dropFirst().first).encoded()
        }
        if name == "fits-longer-city" {
            // The frame that gives the first row a much longer name.
            runtime.update(
                FitsFixture(city: "Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogoch"))
            bytes = try #require(frames.dropFirst().first).encoded()
        }
        if name == "scroll-grown" {
            // The frame that adds rows to a scroll view already on the page.
            runtime.update(ScrollFixture(rows: 40))
            bytes = try #require(frames.dropFirst().first).encoded()
        }
        let file = Self.directory.appendingPathComponent("\(name).bin")
        if ProcessInfo.processInfo.environment["SPAR_REGENERATE_FIXTURES"] == "1" {
            try FileManager.default.createDirectory(
                at: Self.directory, withIntermediateDirectories: true)
            try Data(bytes).write(to: file)
        }
        #expect(try [UInt8](Data(contentsOf: file)) == bytes, "\(name).bin is stale")
    }

    /// The windowed list's mount frame, and the frame after the page asks for the rows at the end.
    @Test func windowedListFixturesMatchTheRuntime() throws {
        let host = HeadlessHost()
        try host.mount(WindowedListFixture())
        let mount = try #require(host.frames.first).encoded()
        try host.send(
            EventPayload(kind: "spar-range", value: "9980,10000"),
            to: host.find(role: "listbox"))
        try host.flushUpdates()
        let end = try #require(host.frames.last).encoded()
        for (name, bytes) in [("lists-windowed", mount), ("lists-windowed-end", end)] {
            let file = Self.directory.appendingPathComponent("\(name).bin")
            if ProcessInfo.processInfo.environment["SPAR_REGENERATE_FIXTURES"] == "1" {
                try Data(bytes).write(to: file)
            }
            #expect(try [UInt8](Data(contentsOf: file)) == bytes, "\(name).bin is stale")
        }
    }

    /// A list's rows animating: the frame that removes the second row, the one that frees it once
    /// the page reports it left, and the one that inserts a row at the top.
    @Test func listMotionFixturesMatchTheRuntime() async throws {
        let rows = MotionRows()
        let host = HeadlessHost()
        try host.mount(ListMotionFixture(rows: rows))
        let mount = try #require(host.frames.first).encoded()
        withAnimation { rows.items.removeAll { $0.id == 2 } }
        try await host.settle()
        let leave = try #require(host.frames.last).encoded()
        try host.finishLeaving()
        let freed = try #require(host.frames.last).encoded()
        withAnimation { rows.items.insert(ListRowItem(id: 9, title: "Notes", icon: .edit), at: 0) }
        try await host.settle()
        let insert = try #require(host.frames.last).encoded()
        let named = [
            ("lists-motion", mount), ("lists-motion-leave", leave), ("lists-motion-freed", freed),
            ("lists-motion-insert", insert),
        ]
        for (name, bytes) in named {
            let file = Self.directory.appendingPathComponent("\(name).bin")
            if ProcessInfo.processInfo.environment["SPAR_REGENERATE_FIXTURES"] == "1" {
                try Data(bytes).write(to: file)
            }
            #expect(try [UInt8](Data(contentsOf: file)) == bytes, "\(name).bin is stale")
        }
    }
}
