// A small app on a Spar server whose authentication and limits the server tests set, so they
// can try what a client may and may not do (Renderer/server-test/).
//
//   ServerFixture --port <n> [--reconnect-window <s>] [--rate <n>] [--burst <n>]
//       [--sessions-per-user <n>] [--sessions <n>] [--idle <s>] [--memory <bytes>]
//       [--message-size <bytes>] [--file-rate <bytes>] [--open-files <n>]
//       [--reauthenticate <s>] [--signed-out <file>] [--idle-limit <s>]
//       [--allowed-origin <origin>] [--extensions <folder>] [--open]
//       [--trusted-proxy <address or range>]... [--forwarded-header <name>]
//       [--settings-directory <folder>]
//       [--require-address <address>] [--desktop-secret <secret>] [--exit-with-parent]
//       [--routes] [--route-body-limit <bytes>] [--route-timeout <s>] [--route-requests <n>]
//       [--static-folder <folder>] [--static-at <prefix>] [--static-policy <policy>]
//       [--bad-route <path>]... [--bad-route-prefix <path>]... [--sign-in]
//       [--lock-file <file>] [--lock-path <path>] [--split] [--menu-bar] [--bins] [--submit] [--stack]
//       [--search] [--pdf] [--math] [--math-layout]
//
// The user is the `fixture-user` cookie, refused without one, or if the file named by
// `--signed-out` lists them; `--open` admits everyone as anonymous, as a server without a hook.
// `--idle-limit` makes the hook refuse a session whose user did nothing for that many seconds,
// counted from the later of their first admission and the request's `lastUserInput`.
// `--lock-file` gives the configuration a `suspendPath` hook that answers `/lock` (or
// `--lock-path`) for as long as the file exists, and `nil` once it doesn't, as an app whose lock
// lives in its own store does.
// `--require-address` makes the hook refuse a client whose resolved address is another.
// `--desktop-secret` and `--exit-with-parent` set the configuration's fields of those names, as a
// desktop app that starts its own server does; a real app never puts the secret on a command line.
//
// `--routes` adds the app's HTTP routes for the route tests (Renderer/server-test/security.test.ts):
// echoes, cookies, a handler that throws, one that hangs, and a count of the handlers that ran
// and of the authentication hook's calls, at `/api/calls`. `--static-folder` serves a folder at
// `/static`, or at `--static-at`. `--bad-route` and `--bad-route-prefix` add a route at a path
// that the server must refuse to start with.
//
// `--sign-in` gives the server a sign-in at `/sign-in` (Renderer/server-test/security.test.ts and
// the desktop hosts' tests): its page signs a browser tab in as `ada` and, in a desktop app's
// window, hands the sign-in to the system; asked for a sign-in by a desktop app or a browser
// (`redirect_uri`, `state`, `code_challenge`) it signs `ada` in at once and sends the code back.
// The codes are single use. `/api/calls` counts the hook's calls for the page and for a code.
//
// For a desktop app showing it (Renderer/browser/server-desktop.spec.ts), it has a Fixture menu
// whose commands change a model every window shares and follow the frontmost window, and a group
// of note windows that the main window opens by number and each note closes itself.
//
// It remembers a word with `AppStorage`, which `--settings-directory` keeps in a file per user
// (Renderer/server-test/security.test.ts).
//
// Its files (Renderer/browser/server-files.spec.ts) open and save through the page: a file opened
// is read 4 bytes at a time, so even a short one takes many reads.
//
// `--bins` shows a card above five bins for drag and drop on a server
// (Renderer/browser/server-drag.spec.ts): only Bin 3 takes the card, and the others refuse it,
// each with a reason of its own.
//
// `--submit` shows text fields that submit with Return (Renderer/browser/server-submit.spec.ts):
// what a submit sends is listed under the fields, so the test sees what Swift heard and when.
//
// `--stack` shows a stack of screens held in a path, which the address bar's fragment can change
// (Renderer/browser/server-fragment.spec.ts).
//
// `--math` shows a formula, display math wider than the window and a flowchart, which a button
// changes to TeX and Mermaid source that can't be read, with what the app was told listed under
// them (Renderer/browser/server-math.spec.ts).
//
// `--math-layout` shows a sidebar beside a scrolling column of documents, each holding a diagram
// and a formula much wider than the column, for the page's width (Renderer/browser/server-math-layout.spec.ts).

import Foundation
import SparApp
import SparDiagrams
import SparMath
import SparServer

/// What every window of a session shares: one per session, since each is a process.
@MainActor
@Observable
final class FixtureModel {
    var shared = 0
}

extension FixtureModel {
    static let current = FixtureModel()
}

/// Which window is frontmost, as its views publish it for the menu bar.
struct FixtureWindowKey: FocusedValueKey {
    typealias Value = String
}

extension FocusedValues {
    var fixtureWindow: String? {
        get { self[FixtureWindowKey.self] }
        set { self[FixtureWindowKey.self] = newValue }
    }
}

struct FixtureCommands: Commands {
    @FocusedValue(\.fixtureWindow) private var window

    var body: some Commands {
        CommandMenu("Fixture") {
            Button("Add One") { FixtureModel.current.shared += 1 }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button("Frontmost: \(window ?? "none")") {}
                .disabled(window == nil)
        }
    }
}

struct NoteView: View {
    let number: Int
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 8) {
            Text("Note \(number)")
            Text("Shared \(FixtureModel.current.shared)")
            Button("Close note") { dismissWindow() }
        }
        .focusedSceneValue(\.fixtureWindow, "Note \(number)")
    }
}

struct FixtureFiles: View {
    @Environment(\.openFiles) private var openFiles
    @Environment(\.saveFile) private var saveFile
    @State private var opened = "Nothing opened"
    @State private var saved = "Nothing saved"

    var body: some View {
        VStack(spacing: 8) {
            Button("Open file") { Task { await open() } }
            Text(opened)
            Button("Save file") { Task { await save() } }
            Text(saved)
        }
    }

    private func open() async {
        guard let file = await openFiles(types: ["txt"]).first else {
            opened = "Nothing opened"
            return
        }
        var bytes: [UInt8] = []
        do {
            for try await chunk in file.bytes(chunkSize: 4) {
                bytes += chunk
            }
            opened = "Opened \(file.name): \(String(decoding: bytes, as: UTF8.self))"
        } catch {
            opened = "\(file.name) couldn't be read: \(error)"
        }
    }

    private func save() async {
        guard let destination = await saveFile(suggestedName: "Notes.txt", types: ["txt"]) else {
            saved = "Nothing saved"
            return
        }
        do {
            for piece in ["one ", "two ", "three"] {
                try await destination.write(Array(piece.utf8))
            }
            try await destination.finish()
            saved = "Saved \(destination.name)"
        } catch {
            saved = "\(destination.name) couldn't be saved: \(error)"
        }
    }
}

/// Links the session opens through its page or its desktop app.
struct FixtureLinks: View {
    @Environment(\.openURL) private var openURL
    @State private var result = "No link opened"

    private static let links = [
        ("Help address", "https://docs.example/help"),
        ("Mail address", "mailto:help@docs.example"),
        ("File address", "file:///etc/hosts"),
        ("Custom address", "slack://open"),
    ]

    private static func address(_ text: String) -> URL {
        URL(string: text) ?? URL(fileURLWithPath: "/")
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(Self.links, id: \.0) { title, address in
                Button(title) {
                    guard let url = URL(string: address) else { return }
                    Task {
                        let opened = await openURL(url)
                        result = "\(address) opened: \(opened)"
                    }
                }
            }
            // Anchors the browser, or the desktop shell, opens itself.
            Link("Help link", destination: Self.address("https://docs.example/help"))
            Link("Sign-in link", destination: Self.address("https://login.example/start"))
            Link("File link", destination: Self.address("file:///etc/hosts"))
            Text(result)
            // Links in text that the app's own action opens: the note itself, any other app
            // address as a help page, and the rest as the platform would.
            Text(Self.linkedText)
                .environment(
                    \.openURL,
                    OpenURLAction { url in
                        if url.scheme == "app", url.host == "note" {
                            result = "Handled \(url.absoluteString)"
                            return .handled
                        }
                        if url.scheme == "app" {
                            result = "Passed on \(url.absoluteString)"
                            return .systemAction(Self.address("https://docs.example/help"))
                        }
                        result = "Passed \(url.absoluteString)"
                        return .systemAction
                    })
        }
    }

    /// "Open the note, the help or the guide", each a link.
    private static var linkedText: AttributedString {
        var text = AttributedString("Open ")
        for (title, address, after) in [
            ("the note", "app://note/7", ", "), ("the help", "app://help", " or "),
            ("the guide", "https://docs.example/guide", ""),
        ] {
            var link = AttributedString(title)
            link.link = Self.address(address)
            text += link
            text += AttributedString(after)
        }
        return text
    }
}

extension AppStorageKey where Value == String {
    static let fixtureWord = AppStorageKey("fixture.word", default: "nothing")
}

/// A word the session remembers between sessions of the same signed-in user.
struct FixtureWord: View {
    @AppStorage(.fixtureWord) private var word

    var body: some View {
        VStack(spacing: 8) {
            Button("Remember apple") { word = "apple" }
            Button("Remember pear") { word = "pear" }
            Text("Remembered \(word)")
        }
    }
}

struct FixtureView: View {
    @Environment(\.serverSession) private var session
    @Environment(\.openWindow) private var openWindow
    @Environment(\.timeZone) private var timeZone
    @State private var count = 0
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 8) {
            Image("fixture-mark.png", label: "Fixture mark", scale: 2)
            Text("Signed in as \(session?.user.name ?? session?.user.id ?? "nobody")")
            Text("Session \(ServerSession.current?.id ?? "none")")
            Text("Client \(session?.client.rawValue ?? "none")")
            Text("Address \(session?.remoteAddress ?? "none")")
            Text("Input \(session?.lastUserInput == nil ? "none" : "seen")")
            Text("View zone \(timeZone.identifier)")
            Text("Session zone \(session?.timeZone.identifier ?? "none")")
            Button("Count \(count)") { count += 1 }
            TextField("Draft", text: $draft)
            Text("Draft is \(draft)")
            Text("Suspended \(session?.isSuspended == true ? "yes" : "no")")
            Button("Lock") {
                // Where the lock came from, for a run that suspends twice.
                let suspended = session?.isSuspended ?? false
                FileHandle.standardError.write(
                    Data("[fixture] Lock pressed; suspended: \(suspended)\n".utf8))
                ServerSession.suspend(toPath: "/lock")
            }
            Button("Lock and tick") {
                ServerSession.suspend(toPath: "/lock")
                Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    count += 5
                }
            }
            Button("Lock and open note") {
                ServerSession.suspend(toPath: "/lock")
                openWindow(value: 1)
            }
            Button("Lock to a bad path") { ServerSession.suspend(toPath: "//evil.example/x") }
            Button("Sign out") {
                if let session { session.endSessions(of: session.user.id) }
            }
            Text("Shared \(FixtureModel.current.shared)")
            Button("Leave for sign-out") { ServerSession.navigate(toPath: "/sign-in/out?from=app") }
            Button("Leave for a bad path") { ServerSession.navigate(toPath: "//evil.example/x") }
            Button("Open note 1") { openWindow(value: 1) }
            Button("Open note 2") { openWindow(value: 2) }
            FixtureFiles()
            FixtureLinks()
            FixtureWord()
        }
        .focusedSceneValue(\.fixtureWindow, "Main")
    }
}

/// A split view whose columns are padded stacks, for the page's menu bar to clear
/// (Renderer/browser/server-menubar.spec.ts).
struct FixtureSplit: View {
    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading) {
                Button("Sidebar button") {}
                Text("Sidebar text")
            }
            .padding()
        } detail: {
            VStack(alignment: .leading) {
                Text("Detail title").font(.title)
                Text("Detail text")
            }
            .padding()
        }
    }
}

/// A card dragged between five bins, of which only Bin 3 takes it; the others refuse it, each with
/// its own reason. Each bin shows the state its `onDropState` was last told.
struct FixtureBins: View {
    struct Card: Hashable {
        let name: String
    }

    @State private var place: [String: String] = ["Card A": "Shelf"]
    @State private var states: [String: DropState] = [:]

    private let bins = (1...5).map { "Bin \($0)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Shelf")
                cards(in: "Shelf")
            }
            HStack(alignment: .top, spacing: 12) {
                ForEach(bins, id: \.self) { bin in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(bin)
                        cards(in: bin)
                        Text(caption(bin)).font(.caption)
                    }
                    .padding(8)
                    .frame(width: 140, height: 140, alignment: .topLeading)
                    .border()
                    .dropDestination(for: Card.self) { dropped, _ in
                        for card in dropped {
                            place[card.name] = bin
                        }
                        return true
                    } validate: { _ in
                        bin == "Bin 3" ? .accept : .refuse(reason: "\(bin) is full")
                    } onDropState: { state in
                        states[bin] = state
                    }
                    .accessibilityLabel(bin)
                }
            }
        }
        .padding()
    }

    private func cards(in container: String) -> some View {
        ForEach(place.keys.sorted().filter { place[$0] == container }, id: \.self) { name in
            Text(name).padding(4).border().draggable(Card(name: name))
        }
    }

    private func caption(_ bin: String) -> String {
        switch states[bin] ?? .idle {
        case .idle: "Idle"
        case .accepting(let isTargeted): isTargeted ? "Drop here" : "Takes it"
        case .refusing(let reason, let isTargeted): isTargeted ? "No: \(reason)" : reason
        }
    }
}

/// A stack of routes held in a path, for the address bar's fragment (browser/server-fragment.spec.ts).
struct FixtureRoutes: View {
    struct Doc: Hashable, Codable {
        let doc: String
    }

    @State private var path: [Doc] = []

    var body: some View {
        VStack(alignment: .leading) {
            Button("Pop screen") { _ = path.popLast() }
            NavigationStack(path: $path) {
                VStack(alignment: .leading) {
                    Text("Root screen")
                    NavigationLink("Open a", value: Doc(doc: "a"))
                }
            } destination: { route in
                FixtureDocScreen(name: route.doc)
            }
        }
    }
}

/// A screen that scrolls to its end when it appears.
struct FixtureDocScreen: View {
    let name: String

    var body: some View {
        VStack(alignment: .leading) {
            Text("Screen \(name)")
            ScrollViewReader { proxy in
                ScrollView {
                    ForEach(1...40, id: \.self) { Text("Line \($0) of \(name)") }
                    Text("End of \(name)").id("end")
                }
                .frame(height: 200)
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }
}

/// Text fields that submit with Return: each submit lists the text the fields held when Swift
/// heard it.
struct FixtureSubmit: View {
    @State private var reply = ""
    @State private var phrase = ""
    @State private var message = ""
    @State private var sent: [String] = []
    @State private var kept: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Reply", text: $reply)
            SecureField("Pass phrase", text: $phrase)
            TextEditor("Message", text: $message)
            Text("Sent: \(sent.isEmpty ? "nothing" : sent.joined(separator: ", "))")
            Button("Keep") { kept.append(reply) }
                .keyboardShortcut("k")
                .disabled(reply.isEmpty)
            Text("Kept: \(kept.isEmpty ? "nothing" : kept.joined(separator: ", "))")
        }
        .padding()
        .onSubmit {
            sent.append("\(reply)/\(phrase.count)")
        }
    }
}

/// A search field with a debounce, a submit closure and a results list that follows the text
/// (Renderer/browser/server-search.spec.ts), once alone and once in a container with its own
/// `onSubmit(of: .search)`.
struct FixtureSearch: View {
    @State private var query = ""
    @State private var other = ""
    @State private var opened: [String] = []
    @State private var both: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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
        .padding()
    }
}

/// A scroll view of chapters whose position the app follows and sets
/// (Renderer/browser/server-scroll.spec.ts).
struct FixtureScroll: View {
    @State private var chapter: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(chapter.map { "At chapter \($0)" } ?? "At the start")
            Button("Go to chapter 4") { chapter = 4 }
            ScrollView {
                ForEach(1...6, id: \.self) { number in
                    Text("Chapter \(number)").frame(height: 120)
                }
            }
            .scrollPosition(id: $chapter)
            .frame(height: 160)
        }
        .padding()
    }
}

/// A formula, display math wider than the window and a flowchart, with TeX and Mermaid source
/// that can't be read to change them to, and what the app was told about them
/// (Renderer/browser/server-math.spec.ts).
struct FixtureMath: View {
    private enum Source { case good, bad }

    @State private var source = Source.good
    @State private var told: [String] = []

    private static let wide = (0..<40).map { "a_{\($0)}" }.joined(separator: " + ")

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Notation").font(.title)
            HStack {
                Button("Break the source") { source = .bad }
                Button("Fix the source") { source = .good }
            }
            Text("Told: \(told.isEmpty ? "nothing" : told.joined(separator: " | "))")
            MathView(
                tex: source == .good ? #"x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}"# : #"\frac{"#
            ) { error in
                if case .parse(let message) = error { told.append("tex: \(message)") }
            }
            MathView(tex: Self.wide)
            MathView(tex: "E = mc^2", display: false)
            MermaidView(
                source: source == .good
                    ? "flowchart LR\n  A[Draft] --> B{Review}\n  B -->|yes| C[Done]\n  B -->|no| A"
                    : "flowchart LR\n  A --> \n  B[[["
            ) { error in
                if case .syntax(let message) = error {
                    told.append("mermaid: \(message.split(separator: "\n").first ?? "")")
                }
            }
        }
        .padding()
    }
}

/// A sidebar of documents beside a column that scrolls, whose content is padded: each document
/// holds a diagram and a formula much wider than the column (Renderer/browser/server-math-layout.spec.ts).
struct FixtureMathLayout: View {
    private enum Document: String, CaseIterable {
        case short = "Short document"
        case other = "Other document"
        case diagram = "Diagram only"
        case formula = "Formula only"
    }

    @State private var document = Document.short

    private static let wideDiagram =
        "flowchart LR\n"
        + (0..<7).map {
            "  N\($0)[Step number \($0) of the process] --> N\($0 + 1)[Step number \($0 + 1) of the process]"
        }.joined(separator: "\n")
    private static let wideFormula = (0..<40).map { "a_{\($0)}" }.joined(separator: " + ")

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Document.allCases, id: \.self) { choice in
                    Button(choice.rawValue) { document = choice }
                }
            }
            .padding()
            .frame(width: 240)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(document.rawValue).font(.title)
                    if document != .formula { MermaidView(source: Self.wideDiagram) }
                    if document != .diagram { MathView(tex: Self.wideFormula) }
                }
                .padding(24)
            }
        }
    }
}

/// A PDF with three empty pages, as small as a viewer will open, which `--pdf` also writes to a
/// file, so the page can show one Swift reads from the server's own disk.
enum FixturePDFDocument {
    static let bytes: Data = {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 100] >>",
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
        return Data(text.utf8)
    }()

    /// Where `--pdf` keeps the document, and a file that isn't there and one that isn't a PDF.
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "spar-fixture-pdf")
    static let file = folder.appendingPathComponent("document.pdf")
    static let missing = folder.appendingPathComponent("missing.pdf")
    static let notPDF = folder.appendingPathComponent("notes.pdf")

    static func write() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bytes.write(to: file, options: .atomic)
        try Data("Notes, not a document.\n".utf8).write(to: notPDF, options: .atomic)
    }
}

/// A PDF viewer (Renderer/browser/server-pdf.spec.ts) that shows a file on the server's disk, moves
/// to a page, and shows what can't be shown, with what the app was told.
struct FixturePDF: View {
    private enum Choice { case file, bytes, missing, notPDF }

    @State private var choice = Choice.file
    @State private var page = 1
    @State private var told: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Documents").font(.title)
            HStack {
                Button("Next page") { page = page % 3 + 1 }
                Button("File") { choice = .file }
                Button("Bytes") { choice = .bytes }
                Button("Missing file") { choice = .missing }
                Button("Not a PDF") { choice = .notPDF }
            }
            Text("Page \(page)")
            Text("Told: \(told.isEmpty ? "nothing" : told.joined(separator: ", "))")
            viewer.frame(height: 300)
        }
        .padding()
    }

    @ViewBuilder private var viewer: some View {
        switch choice {
        case .file:
            PDFViewer(url: FixturePDFDocument.file, page: page, onFailure: tell)
        case .bytes:
            PDFViewer(data: FixturePDFDocument.bytes, page: page, onFailure: tell)
        case .missing:
            PDFViewer(url: FixturePDFDocument.missing, page: page, onFailure: tell)
        case .notPDF:
            PDFViewer(url: FixturePDFDocument.notPDF, page: page, onFailure: tell)
        }
    }

    private func tell(_ error: PDFViewerError) {
        switch error {
        case .unreadable: told.append("unreadable")
        case .notAPDF: told.append("notAPDF")
        }
    }
}

struct FixtureApp: App {
    static var plugins: [any FrameworkPlugin.Type] { [MathPlugin.self, DiagramsPlugin.self] }

    #if DEBUG
        static let assetsSource: String? = #filePath
    #endif

    var body: some Scene {
        WindowGroup("Fixture") {
            if CommandLine.arguments.contains("--math-layout") {
                FixtureMathLayout()
            } else if CommandLine.arguments.contains("--math") {
                FixtureMath()
            } else if CommandLine.arguments.contains("--pdf") {
                FixturePDF()
            } else if CommandLine.arguments.contains("--split") {
                FixtureSplit()
            } else if CommandLine.arguments.contains("--stack") {
                FixtureRoutes()
            } else if CommandLine.arguments.contains("--bins") {
                FixtureBins()
            } else if CommandLine.arguments.contains("--search") {
                FixtureSearch()
            } else if CommandLine.arguments.contains("--submit") {
                FixtureSubmit()
            } else if CommandLine.arguments.contains("--scroll") {
                FixtureScroll()
            } else {
                FixtureView()
            }
        }
        .commands { FixtureCommands() }
        .browserMenuBar(CommandLine.arguments.contains("--menu-bar") ? .visible : .automatic)
        WindowGroup("Note", for: Int.self) { number in NoteView(number: number) }
    }
}

let arguments = CommandLine.arguments

func value(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else {
        return nil
    }
    return arguments[index + 1]
}

func number(_ name: String) -> Int? { value(name).flatMap { Int($0) } }

if arguments.contains("--pdf") {
    do {
        try FixturePDFDocument.write()
    } catch {
        FileHandle.standardError.write(
            Data("ServerFixture: can't write the PDF the page shows: \(error)\n".utf8))
    }
}

var limits = SparServer.Limits()
limits.messagesPerSecond = number("--rate") ?? limits.messagesPerSecond
limits.messageBurst = number("--burst") ?? limits.messageBurst
limits.sessionsPerUser = number("--sessions-per-user") ?? limits.sessionsPerUser
limits.sessions = number("--sessions") ?? limits.sessions
limits.idleTime = number("--idle").map { .seconds($0) } ?? limits.idleTime
limits.memoryPerSession = number("--memory") ?? limits.memoryPerSession
limits.messageSize = number("--message-size") ?? limits.messageSize
limits.fileBytesPerSecond = number("--file-rate") ?? limits.fileBytesPerSecond
limits.openFiles = number("--open-files") ?? limits.openFiles
limits.routeRequests = number("--route-requests") ?? limits.routeRequests
limits.suspendTime = number("--suspend-time").map { .seconds($0) } ?? limits.suspendTime

/// How many times the routes' handlers and the authentication hook have run.
final class RouteCounts: @unchecked Sendable {
    private let lock = NSLock()
    private var handledCount = 0
    private var authenticatedCount = 0
    private var pageCount = 0
    private var exchangedCount = 0

    func handled() { lock.withLock { handledCount += 1 } }
    func authenticated(for purpose: ServerRequest.Purpose = .session) {
        lock.withLock {
            authenticatedCount += 1
            if purpose == .page { pageCount += 1 }
        }
    }
    func exchanged() { lock.withLock { exchangedCount += 1 } }
    var snapshot: [String: Int] {
        lock.withLock {
            [
                "handled": handledCount, "authenticated": authenticatedCount,
                "pages": pageCount, "exchanged": exchangedCount,
            ]
        }
    }
}

/// The codes the fixture's sign-in page has issued, each with the challenge it was asked with.
final class SignInCodes: @unchecked Sendable {
    private let lock = NSLock()
    private var challenges: [String: String] = [:]

    func issue(challenge: String) -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in bytes.indices { bytes[index] = UInt8.random(in: .min ... .max) }
        let code = bytes.map { String(format: "%02x", $0) }.joined()
        lock.withLock { challenges[code] = challenge }
        return code
    }

    /// The challenge a code was issued with, once: the code is gone after.
    func take(_ code: String) -> String? {
        lock.withLock { challenges.removeValue(forKey: code) }
    }
}

let signInCodes = SignInCodes()

let counts = RouteCounts()

/// A failure whose description holds what the request said, which the server must not log.
struct FixtureFailure: Error, CustomStringConvertible {
    let description: String
}

struct Echo: Encodable {
    var method: String
    var path: String
    var components: [String]
    var query: [String: String]
    var cookies: [String: String]
    var marker: String?
    var remote: String?
    var peer: String?
    var uri: String
    var body: String
}

@Sendable func echo(_ request: RouteRequest) throws -> RouteResponse {
    counts.handled()
    return try .json(
        Echo(
            method: request.method.rawValue, path: request.path,
            components: request.pathComponents,
            query: Dictionary(
                request.queryItems.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 }),
            cookies: request.cookies, marker: request.header("X-Marker"),
            remote: request.remoteAddress, peer: request.peerAddress,
            uri: request.serverRequest.uri, body: String(decoding: request.body, as: UTF8.self)))
}

/// The fixture's cookie for `ada`, which the hook admits. It isn't `Secure`, since the tests are
/// on plain HTTP.
func signedInCookie() throws -> ServerCookie {
    try ServerCookie(name: "fixture-user", value: "ada", secure: false)
}

/// The sign-in page and what it needs. They opt out of the desktop secret, as a system browser
/// that doesn't have it must reach them.
func signInRoutes(includingCalls: Bool) -> [ServerRoute] {
    let page = """
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8"><title>Sign in</title></head>
        <body><h1>Sign in to the fixture</h1><button id="go">Sign in</button>
        <script src="/sign-in/page.js"></script></body></html>
        """
    let script = """
        const ready = document.createElement("p");
        ready.textContent = "Ready to sign in";
        document.body.append(ready);
        document.getElementById("go").addEventListener("click", () => {
          if (window.sparDesktop && typeof window.sparDesktop.signIn === "function") {
            window.sparDesktop.signIn();
            return;
          }
          const back = new URLSearchParams(location.search).get("return") || "/";
          location.assign("/sign-in/browser?return=" + encodeURIComponent(back));
        });
        """
    let policy =
        "default-src 'none'; script-src 'self'; frame-ancestors 'none'; base-uri 'none'; "
        + "form-action 'none'"
    var routes: [ServerRoute] = [
        ServerRoute(
            methods: [.get], path: "/sign-in", requiresDesktopSecret: false,
            handler: { request in
                if request.queryItems.contains(where: { $0.name == "redirect_uri" }) {
                    // A desktop app's authentication session or browser: signed in at once.
                    guard let start = SignInStart(request: request) else {
                        return RouteResponse.text("bad sign-in request", status: 400)
                    }
                    let code = signInCodes.issue(challenge: start.codeChallenge)
                    return RouteResponse(
                        status: 303,
                        headers: [("Location", start.redirect(code: code).absoluteString)])
                }
                return RouteResponse(
                    headers: [
                        ("Content-Type", "text/html; charset=utf-8"),
                        ("Content-Security-Policy", policy),
                    ], body: Data(page.utf8))
            }),
        ServerRoute(
            methods: [.get], path: "/sign-in/page.js", requiresDesktopSecret: false,
            handler: { _ in
                RouteResponse(
                    headers: [("Content-Type", "text/javascript; charset=utf-8")],
                    body: Data(script.utf8))
            }),
        // Where a session sends its window to sign out: the cookie it can't touch is cleared.
        ServerRoute(
            methods: [.get], path: "/sign-in/out", requiresDesktopSecret: false,
            handler: { _ in
                RouteResponse(
                    status: 303, headers: [("Location", "/sign-in")],
                    cookies: [
                        try ServerCookie(
                            name: "fixture-user", value: "", maxAge: .zero, secure: false)
                    ])
            }),
        ServerRoute(
            methods: [.get], path: "/sign-in/browser", requiresDesktopSecret: false,
            handler: { request in
                RouteResponse(
                    status: 303,
                    headers: [("Location", SignInStart.returnPath(from: request))],
                    cookies: [try signedInCookie()])
            }),
    ]
    if includingCalls {
        routes.append(.get("/api/calls") { _ in try .json(counts.snapshot) })
    }
    return routes
}

/// The lock page a suspended session's windows show in a frame: unlocking sets a cookie the
/// authentication hook asks for when a window resumes, and clears it when the page loads, so each
/// lock needs its own unlock.
func lockRoutes() -> [ServerRoute] {
    let page = """
        <!doctype html>
        <html lang="en"><head><meta charset="utf-8"><title>Locked</title></head>
        <body><h1>The fixture is locked</h1>
        <button id="unlock">Unlock</button>
        <button id="try">Try without unlocking</button>
        <p id="note">Locked</p>
        <script src="/lock/page.js"></script></body></html>
        """
    let script = """
        document.cookie = "fixture-unlocked=; max-age=0; path=/";
        const note = document.getElementById("note");
        window.addEventListener("spar-resume-refused", (event) => {
          note.textContent = "Refused: " + event.detail.reason;
        });
        document.getElementById("unlock").addEventListener("click", () => {
          document.cookie = "fixture-unlocked=1; path=/";
          parent.sparSession.resume();
        });
        document.getElementById("try").addEventListener("click", () => {
          parent.sparSession.resume();
        });
        const handOff = parent.sparDesktop && typeof parent.sparDesktop.signIn === "function";
        const status = document.createElement("p");
        status.id = "hand-off";
        status.textContent = handOff ? "Hand-off available" : "No hand-off";
        document.body.append(status);
        """
    // A lock page is the one page a window of the server's own origin frames.
    let policy =
        "default-src 'none'; script-src 'self'; frame-ancestors 'self'; base-uri 'none'; "
        + "form-action 'none'"
    return [
        ServerRoute(
            methods: [.get], path: "/lock",
            handler: { _ in
                RouteResponse(
                    headers: [
                        ("Content-Type", "text/html; charset=utf-8"),
                        ("Content-Security-Policy", policy),
                    ], body: Data(page.utf8))
            }),
        ServerRoute(
            methods: [.get], path: "/lock/page.js",
            handler: { _ in
                RouteResponse(
                    headers: [("Content-Type", "text/javascript; charset=utf-8")],
                    body: Data(script.utf8))
            }),
    ]
}

func fixtureRoutes() -> [ServerRoute] {
    var routes: [ServerRoute] = []
    let timeout = Duration.seconds(number("--route-timeout") ?? 30)
    let bodyLimit = number("--route-body-limit") ?? 64 << 10
    if arguments.contains("--routes") {
        routes += [
            ServerRoute(methods: [.get], path: "/api/echo", timeout: timeout, handler: echo),
            ServerRoute(
                methods: [.post], path: "/api/echo", maxBodySize: bodyLimit, timeout: timeout,
                handler: echo),
            ServerRoute(
                methods: [.get], path: "/api/files", match: .prefix, timeout: timeout,
                handler: echo),
            .post("/api/unchecked", originCheck: .never, handler: echo),
            .post("/api/sign-in") { _ in
                counts.handled()
                return try .json(
                    ["ok": true],
                    cookies: [
                        ServerCookie(
                            name: "__Host-session", value: "abc123", maxAge: .seconds(3600)),
                        ServerCookie(name: "plain", value: "1", path: "/api"),
                    ])
            },
            .post("/api/sign-out") { _ in
                counts.handled()
                return RouteResponse(cookies: [try ServerCookie.expired("__Host-session")])
            },
            .get("/api/calls") { _ in try .json(counts.snapshot) },
            .get("/api/fail") { request in
                throw FixtureFailure(
                    description: "failed for \(request.path) \(request.queryItems)")
            },
            ServerRoute(
                methods: [.get], path: "/api/open", requiresDesktopSecret: false,
                handler: { _ in .text("open") }),
            .get("/api/bad-header") { _ in
                RouteResponse(headers: [("X-Evil", "a\r\nSet-Cookie: x=y")], body: Data("no".utf8))
            },
            .get("/api/policy") { _ in
                RouteResponse(
                    headers: [
                        ("Content-Security-Policy", "default-src 'self'"),
                        ("Cache-Control", "max-age=5"), ("Content-Length", "1"),
                        ("Set-Cookie", "smuggled=1"), ("Content-Type", "text/plain"),
                    ],
                    body: Data("hello".utf8))
            },
            .get("/api/untyped") { _ in RouteResponse(body: Data("bytes".utf8)) },
            ServerRoute(
                methods: [.get], path: "/api/hang", timeout: timeout,
                handler: { _ in
                    try await Task.sleep(for: .seconds(60))
                    return .text("late")
                }),
        ]
    }
    if arguments.contains("--sign-in") {
        routes += signInRoutes(includingCalls: !arguments.contains("--routes"))
    }
    if arguments.contains("--lock") {
        routes += lockRoutes()
    }
    if let folder = value("--static-folder") {
        routes.append(
            .folder(
                URL(fileURLWithPath: folder, isDirectory: true),
                at: value("--static-at") ?? "/static", index: "index.html",
                policy: value("--static-policy")))
    }
    for (flag, match) in [
        ("--bad-route", ServerRoute.Match.exact), ("--bad-route-prefix", .prefix),
    ] {
        for index in arguments.indices where arguments[index] == flag {
            guard arguments.indices.contains(index + 1) else { continue }
            routes.append(
                ServerRoute(
                    methods: [.get], path: arguments[index + 1], match: match,
                    handler: { _ in .text("bad") }))
        }
    }
    return routes
}

/// When each user was first admitted, for `--idle-limit`'s hook, which, like an app's, measures
/// from the later of that and the session's last user input.
final class SignInTimes: @unchecked Sendable {
    private let lock = NSLock()
    private var times: [String: Date] = [:]

    func first(of id: String) -> Date {
        lock.withLock {
            if let time = times[id] { return time }
            let now = Date()
            times[id] = now
            return now
        }
    }
}

let signInTimes = SignInTimes()
/// With `--idle-limit <s>`, the hook refuses a session whose user hasn't done anything for that long.
let idleLimit = number("--idle-limit").map { TimeInterval($0) }
let signedOut = value("--signed-out")
let requiredAddress = value("--require-address")
let authenticate: SparServer.Authenticate = { request in
    counts.authenticated(for: request.purpose)
    guard let id = request.cookies["fixture-user"], !id.isEmpty else { return nil }
    // A window comes back from a lock only once its page has been unlocked.
    if request.purpose == .resume, request.cookies["fixture-unlocked"] != "1" { return nil }
    if let requiredAddress, request.remoteAddress != requiredAddress { return nil }
    if let idleLimit {
        let since = max(request.lastUserInput ?? .distantPast, signInTimes.first(of: id))
        if Date().timeIntervalSince(since) > idleLimit { return nil }
    }
    if let signedOut,
        let list = try? String(contentsOfFile: signedOut, encoding: .utf8),
        list.split(separator: "\n").contains(Substring(id))
    {
        return nil
    }
    return ServerUser(id: id, name: id.capitalized)
}

let extensions = value("--extensions").map { path in
    let folder = URL(fileURLWithPath: path, isDirectory: true)
    let key = try? String(
        contentsOf: folder.appendingPathComponent("extensions.pub"), encoding: .utf8)
    return ServerExtensions(folder: folder, publicKey: key ?? "")
}

let trustedProxies = arguments.indices.compactMap { index in
    arguments[index] == "--trusted-proxy" && arguments.indices.contains(index + 1)
        ? arguments[index + 1] : nil
}
let forwardedHeader: SparServer.ForwardedHeader =
    value("--forwarded-header")?.lowercased() == "forwarded" ? .forwarded : .xForwardedFor

// `--parent-exit-hook` writes a marker to standard error; `--parent-exit-hook-slow` sleeps
// well past the 5 seconds the server allows. `--parent-exit-marker <file>` makes the hook write
// the file instead, for a test that closes the server's standard error.
func writeToStandardError(_ line: String) {
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

let parentExitHook: (@Sendable () async -> Void)? =
    arguments.contains("--parent-exit-hook-slow")
    ? { @Sendable in
        writeToStandardError("hook started")
        try? await Task.sleep(for: .seconds(30))
        writeToStandardError("hook finished")
    }
    : value("--parent-exit-marker").map { path in
        { @Sendable in try? Data("hook ran\n".utf8).write(to: URL(fileURLWithPath: path)) }
    }
        ?? (arguments.contains("--parent-exit-hook")
            ? { @Sendable in writeToStandardError("hook ran") } : nil)

let lockFile = value("--lock-file")
let lockPath = value("--lock-path") ?? "/lock"
let suspendPath: SparServer.SuspendPath? = lockFile.map { file in
    { @Sendable _, _ in
        FileManager.default.fileExists(atPath: file) ? lockPath : nil
    }
}

SparServer.run(
    FixtureApp.self,
    configuration: .init(
        port: number("--port") ?? 8090,
        reconnectWindow: .seconds(number("--reconnect-window") ?? 60),
        allowedOrigins: value("--allowed-origin").map { [$0] } ?? [],
        trustedProxies: trustedProxies,
        forwardedHeader: forwardedHeader,
        authenticate: arguments.contains("--open") ? nil : authenticate,
        reauthenticateEvery: number("--reauthenticate").map { .seconds($0) },
        suspendPath: suspendPath,
        limits: limits,
        extensions: extensions,
        desktopSecret: value("--desktop-secret"),
        exitWithParent: arguments.contains("--exit-with-parent"),
        onParentExit: parentExitHook,
        settingsDirectory: value("--settings-directory").map {
            URL(fileURLWithPath: $0, isDirectory: true)
        },
        routes: fixtureRoutes(),
        signIn: arguments.contains("--sign-in")
            ? SignIn(
                path: "/sign-in",
                exchange: { code in
                    counts.exchanged()
                    guard let challenge = signInCodes.take(code.code),
                        code.verifies(challenge: challenge)
                    else { return nil }
                    return [try? signedInCookie()].compactMap { $0 }
                })
            : nil))
