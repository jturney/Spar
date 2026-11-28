// End-to-end scenarios for the Linux host that need a real app's threading, each run as its own
// process.
//
// Under the test runner the main actor runs on Dispatch's worker threads, and launching a
// process, such as an extension's helper, can move it to another; GTK's GL context and
// WebKitGTK refuse that. Here, as in an app, the main thread runs GTK's loop and Swift's main
// queue with it. SparHostGTKTests launches one scenario per test and checks that it exits 0.
//
//   SparGtkScenarios <scenario>

#if os(Linux)
    import CGtk
    import Crypto
    import Foundation
    import SparBundleSigning
    import SparCore
    import SparHostGTK
    import SparNative
    import SparRuntime

    /// Writes a line to standard error, which isn't buffered, so nothing is lost if the scenario
    /// is killed.
    func say(_ line: String) {
        FileHandle.standardError.write(Data("\(line)\n".utf8))
    }

    /// What a scenario checks, and how many checks failed.
    @MainActor
    final class Check {
        private(set) var failures = 0

        func expect(_ condition: Bool, _ message: @autoclosure () -> String, line: Int = #line) {
            if !condition {
                failures += 1
                say("[scenario] line \(line): \(message())")
            }
        }

        /// Waits up to `seconds` for `condition`, while the loop runs, and records a failure if
        /// it never holds.
        @discardableResult
        func waitFor(
            _ what: String, seconds: Double = 60, line: Int = #line,
            until condition: () async -> Bool
        ) async -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if await condition() {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            expect(false, "timed out waiting for \(what)", line: line)
            return false
        }
    }

    @MainActor
    func evaluate(_ page: GtkPage, _ script: String) async -> String? {
        await withCheckedContinuation { done in
            page.evaluate(script) { done.resume(returning: $0) }
        }
    }

    private struct StampInput: Codable {
        var city: String
    }

    private enum StampEvent: Codable {
        case stamped(city: String)
    }

    /// An app with a Stamps card, which shows what it reports.
    private struct Passport: View {
        @State private var status = "none"
        @State private var last = "none"

        var body: some View {
            VStack {
                Text("status: \(status)")
                Text("last stamp: \(last)")
                ExtensionView(
                    "stamps/card", input: StampInput(city: "Kyoto"),
                    onStatus: { (value: ExtensionStatus) in
                        switch value {
                        case .loading: status = "loading"
                        case .ready: status = "ready"
                        case .failed(let reason): status = "failed: \(reason)"
                        }
                    },
                    onEvent: { (event: StampEvent) in
                        if case .stamped(let city) = event {
                            last = city
                        }
                    }
                )
                .frame(height: 120)
            }
        }
    }

    private struct PassportScene: Scene {
        var body: some Scene {
            WindowGroup("Passport", id: "spar-test-passport") { Passport() }
        }
    }

    @MainActor
    enum Scenarios {
        static let all: [String: @MainActor (Check, UnsafeMutableRawPointer) async -> Void] = [
            "an-extension-renders-and-tells-the-app": extensionRendersAndTellsTheApp,
            "a-remote-app-shows-the-servers-app": remoteAppShowsTheServersApp,
        ]

        /// A desktop app whose page comes from the fixture server, built beside the scenarios:
        /// it shows the server's app as a desktop session, opens other links outside, and says
        /// when the server can't be reached, until it can.
        static func remoteAppShowsTheServersApp(
            _ check: Check, _ application: UnsafeMutableRawPointer
        ) async {
            guard let products = Bundle.main.executableURL?.deletingLastPathComponent() else {
                return check.expect(false, "no executable folder")
            }
            let port = Int.random(in: 20_000...40_000)
            guard let server = URL(string: "http://127.0.0.1:\(port)/") else {
                return check.expect(false, "no server address")
            }
            let remote = GtkRemoteApplication(
                name: "Fixture", policy: RemotePolicy(server: server), application: application)
            var opened: [URL] = []
            remote.openOutside = { opened.append($0) }
            let text = { () async -> String in
                await withCheckedContinuation { done in
                    remote.evaluate("document.body ? document.body.innerText : ''") {
                        done.resume(returning: $0 ?? "")
                    }
                }
            }
            let run = { (script: String) async in
                _ = await withCheckedContinuation { done in
                    remote.evaluate(script) { done.resume(returning: $0) }
                }
            }
            // Nothing answers yet.
            remote.show()
            await check.waitFor("the unreachable page") {
                await text().contains("Can't reach Fixture")
            }

            let fixture = Process()
            fixture.executableURL = products.appendingPathComponent("ServerFixture")
            fixture.arguments = ["--port", "\(port)", "--open"]
            do {
                try fixture.run()
            } catch {
                return check.expect(false, "the fixture server didn't start: \(error)")
            }
            defer { fixture.terminate() }
            // Try Again, as a person would, until the server has started and answers.
            await check.waitFor("the server's app") {
                let shown = await text()
                if shown.contains("Can't reach") {
                    await run("document.querySelector('a.spar-button').click(); 'ok'")
                    try? await Task.sleep(for: .milliseconds(500))
                }
                return shown.contains("Signed in as anonymous")
            }
            await check.waitFor("a desktop session") { await text().contains("Client desktop") }
            check.expect(
                remote.userAgent.contains(RemotePolicy.userAgentToken),
                "the user agent is \(remote.userAgent)")
            await check.waitFor("the page's title on the window") { remote.title == "Fixture" }

            await run("location.href = 'https://docs.example/help'; 'ok'")
            await run("window.open('https://news.example/'); 'ok'")
            await check.waitFor("the links to open outside") { opened.count == 2 }
            // Each opens on its own; the order they're decided in is WebKit's.
            check.expect(
                opened.map(\.absoluteString).sorted() == [
                    "https://docs.example/help", "https://news.example/",
                ],
                "opened \(opened)")
            check.expect(
                remote.address?.host == "127.0.0.1",
                "the window went to \(String(describing: remote.address))")
            await run(
                "[...document.querySelectorAll('button')].find((b) => b.innerText.startsWith('Count')).click(); 'ok'"
            )
            await check.waitFor("the app to answer") { await text().contains("Count 1") }
            remote.close()
        }

        static func extensionRendersAndTellsTheApp(
            _ check: Check, _ application: UnsafeMutableRawPointer
        ) async {
            // A flat bundle of the real Stamps helper, signed with a key of the scenario's own.
            guard let products = Bundle.main.executableURL?.deletingLastPathComponent() else {
                return check.expect(false, "no executable folder")
            }
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "spar-gtk-extensions-\(UUID().uuidString)", isDirectory: true)
            let bundle = directory.appendingPathComponent("stamps.sparextension", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let extensions: DesktopExtensions
            do {
                try FileManager.default.createDirectory(
                    at: bundle, withIntermediateDirectories: true)
                try FileManager.default.copyItem(
                    at: products.appendingPathComponent("Stamps"),
                    to: bundle.appendingPathComponent("Stamps"))
                try Data(
                    #"{"id":"stamps","protocol":[2,2],"elements":["card"],"executable":"Stamps"}"#
                        .utf8
                ).write(to: bundle.appendingPathComponent("manifest.json"))
                let key = Curve25519.Signing.PrivateKey()
                _ = try BundleSigning.sign(bundle, with: key)
                extensions = DesktopExtensions(
                    directories: [directory],
                    trust: BundleSignatureTrust(
                        key: try BundlePublicKey(
                            base64: key.publicKey.rawRepresentation.base64EncodedString())),
                    report: { _, message in say("[scenario] extensions: \(message)") })
            } catch {
                return check.expect(false, "couldn't make the signed bundle: \(error)")
            }
            let app = GtkDesktopApplication(
                name: "Test", application: application, placements: WindowPlacements(file: nil),
                extensions: extensions, scene: PassportScene())
            guard let window = app.openInitialWindow() else {
                return check.expect(false, "no window")
            }
            let text = { await evaluate(window.window.page, "document.body.innerText") ?? "" }
            await check.waitFor("the card to be ready") { await text().contains("status: ready") }
            await check.waitFor("the card") { await text().contains("Passport: Kyoto") }
            check.expect(extensions.launchCount == 1, "launched \(extensions.launchCount) times")
            // The card's button, inside the instance's own root, tells the app.
            _ = await evaluate(
                window.window.page,
                "[...document.querySelectorAll('[data-spar-extension] button')].find((b) => b.innerText.trim() === 'Stamp').click(); 'ok'"
            )
            await check.waitFor("the stamp to reach the app") {
                await text().contains("last stamp: Kyoto")
            }
            if !(await text().contains("last stamp: Kyoto")) {
                say("[scenario] the page shows: \(await text())")
            }
            for open in app.windows {
                open.window.close()
            }
        }
    }

    let arguments = CommandLine.arguments.dropFirst()
    guard let name = arguments.first, let scenario = Scenarios.all[name] else {
        print("usage: SparGtkScenarios <\(Scenarios.all.keys.sorted().joined(separator: "|"))>")
        exit(2)
    }
    gtk_init()
    guard
        let application = spar_application_new(
            "dev.spar.scenarios.gtk\(UInt32.random(in: 0...UInt32.max))"),
        spar_application_register(application) != 0
    else {
        say("[scenario] the session bus is missing")
        exit(1)
    }
    // Swift's main queue runs on GTK's loop, on this thread, as in an app.
    MainLoop.runMainQueueInGTK()
    let loop = g_main_loop_new(nil, 0)
    Task { @MainActor in
        let check = Check()
        await scenario(check, application)
        say(check.failures == 0 ? "[scenario] passed" : "[scenario] failed")
        exit(check.failures == 0 ? 0 : 1)
    }
    g_main_loop_run(loop)
#else
    print("SparGtkScenarios runs on Linux only")
#endif
