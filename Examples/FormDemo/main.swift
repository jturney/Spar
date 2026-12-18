// FormDemo: `TextField`, `Toggle`, conditional content, `ForEach`, focus, a keyboard shortcut, a
// sheet and a confirmation dialog, animated list changes, then a plan form with the Forms plugin's
// fields.

import SparForms
import SparUI

#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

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
            FilesSection()
            ReplySection()
            LookupSection()
            DocumentSection()
            ChaptersSection()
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
    @State private var copies: Int?
    @State private var scale: Decimal?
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
                NumberField("Copies", value: $copies, in: 1...50).step(1)
                    .validate { ($0 ?? 1) > 40 ? "Over 40 copies needs a second printer" : nil }
                NumberField("Scale", value: $scale, in: 0...10)
                    .decimals(1...3).step(Decimal(string: "0.25") ?? 1)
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

/// Fields that submit with Return: a text field and a secure field send what they hold, and a
/// text editor keeps Return for new lines.
struct ReplySection: View {
    @State private var reply = ""
    @State private var phrase = ""
    @State private var message = ""
    @State private var sent: [String] = []
    @State private var kept: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reply").font(.headline)
            TextField("Reply", text: $reply)
            SecureField("Pass phrase", text: $phrase)
            TextEditor("Message", text: $message)
            Text("Sent: \(sent.isEmpty ? "nothing" : sent.joined(separator: ", "))")
            Button("Keep") { kept.append(reply) }
                .keyboardShortcut("k")
                .disabled(reply.isEmpty)
            Text("Kept: \(kept.isEmpty ? "nothing" : kept.joined(separator: ", "))")
        }
        .onSubmit {
            sent.append("\(reply)/\(phrase.count)")
        }
    }
}

/// A search field with a debounce whose own closure runs on Return, with results below that
/// follow the text, and one inside a container with an action for search fields too.
struct LookupSection: View {
    @State private var query = ""
    @State private var other = ""
    @State private var opened: [String] = []
    @State private var both: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lookup").font(.headline)
            SearchField("Find", text: $query, debounce: .milliseconds(250)) { text in
                opened.append(text)
            }
            ForEach(["alpha", "alpine", "beta", "gamma"].filter { $0.contains(query) }, id: \.self)
            {
                Text("Result \($0)")
            }
            Text("Opened: \(opened.isEmpty ? "nothing" : opened.joined(separator: ", "))")
            VStack {
                SearchField("Other", text: $other) { text in both.append("own:\(text)") }
            }
            .onSubmit(of: .search) { both.append("container") }
            Text("Both: \(both.isEmpty ? "nothing" : both.joined(separator: ", "))")
        }
    }
}

/// Opens a text file and reads it a few bytes at a time, and saves notes in pieces: files the
/// user chooses, through the browser's chooser and downloads, or the system's panels.
struct FilesSection: View {
    @Environment(\.openFiles) private var openFiles
    @Environment(\.saveFile) private var saveFile
    @State private var opened: String?
    @State private var saved: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Files").font(.headline)
            HStack {
                Button("Open a text file…") {
                    Task { await open() }
                }
                Button("Save notes…") {
                    Task { await save() }
                }
            }
            if let opened {
                Text(opened)
            }
            if let saved {
                Text(saved)
            }
        }
    }

    /// Reads the file 16 bytes at a time, as a large file would be read a chunk at a time.
    private func open() async {
        guard let file = await openFiles(types: ["txt", "csv"]).first else {
            opened = "Nothing opened"
            return
        }
        var bytes: [UInt8] = []
        var chunks = 0
        do {
            for try await chunk in file.bytes(chunkSize: 16) {
                bytes += chunk
                chunks += 1
            }
            let firstLine =
                String(decoding: bytes, as: UTF8.self).split(separator: "\n").first ?? ""
            opened =
                "\(file.name): \(bytes.count) bytes in \(chunks) chunks, starting \"\(firstLine)\""
        } catch {
            opened = "\(file.name) couldn't be read: \(error)"
        }
    }

    /// Writes the notes in three pieces, as a large file would be written.
    private func save() async {
        guard let destination = await saveFile(suggestedName: "Notes.txt", types: ["txt"]) else {
            saved = "Not saved"
            return
        }
        do {
            for line in ["Notes\n", "One\n", "Two\n"] {
                try await destination.write(Array(line.utf8))
            }
            try await destination.finish()
            saved = "Saved \(destination.name)"
        } catch {
            saved = "Not saved: \(error)"
        }
    }
}

/// Follows the chapter at the top of a scroll view, and scrolls to the one the app names.
struct ChaptersSection: View {
    @State private var chapter: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Chapters").font(.headline)
            Text(chapter.map { "At chapter \($0)" } ?? "At the start")
            HStack {
                Button("Go to chapter 4") { chapter = 4 }
                Button("Go to chapter 1") { chapter = 1 }
            }
            ScrollView {
                ForEach(1...6, id: \.self) { number in
                    Text("Chapter \(number)").frame(height: 120)
                }
            }
            .scrollPosition(id: $chapter)
            .frame(height: 160)
        }
    }
}

/// Shows a PDF made in memory with the platform's viewer, which opens at the page the app names.
struct DocumentSection: View {
    @State private var isShown = false
    @State private var page = 1
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Document").font(.headline)
            HStack {
                Button(isShown ? "Hide the document" : "Show the document") { isShown.toggle() }
                if isShown {
                    Button("Next page") { page = page % 2 + 1 }
                }
            }
            if isShown {
                Text("Page \(page)")
                PDFViewer(data: Self.document, page: page) { failure = "\($0)" }
                    .frame(height: 240)
            }
            if let failure {
                Text("Can't show it: \(failure)")
            }
        }
    }

    /// A PDF with two empty pages, as small as a viewer will open.
    static let document: Data = {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] >>",
        ]
        var text = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (number, body) in objects.enumerated() {
            offsets.append(text.utf8.count)
            text += "\(number + 1) 0 obj\n\(body)\nendobj\n"
        }
        let table = text.utf8.count
        text += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            let digits = String(offset)
            text += String(repeating: "0", count: 10 - digits.count) + digits + " 00000 n \n"
        }
        text +=
            "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        return Data(Array(text.utf8))
    }()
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
