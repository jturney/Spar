#if os(macOS)
    import Foundation
    import Security
    import SparCore
    import SparRuntime
    import Testing
    import WebKit

    @testable import SparHostAppKit
    @testable import SparNative

    private struct StampInput: Codable {
        var city: String
    }

    private enum StampEvent: Codable {
        case stamped(city: String)
    }

    /// An app with two Stamps cards, which shows what they report.
    private struct Passports: View {
        @State private var last = "none"
        @State private var first = ""
        @State private var second = ""
        @State private var count = 0

        var body: some View {
            VStack {
                Text("Last stamp: \(last)")
                Text("First: \(first)")
                Text("Second: \(second)")
                Button("Count: \(count)") { count += 1 }
                card("Kyoto") { first = $0 }
                card("Quito") { second = $0 }
            }
        }

        private func card(_ city: String, status: @escaping @MainActor (String) -> Void)
            -> some View
        {
            ExtensionView(
                "stamps/card", input: StampInput(city: city),
                onStatus: { (value: ExtensionStatus) in
                    switch value {
                    case .loading: status("loading")
                    case .ready: status("ready")
                    case .failed(let reason): status("failed: \(reason)")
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

    /// For finding the products folder the test bundle was built into.
    private final class Marker {}

    /// How a test installs the Stamps helper.
    private enum Signing {
        /// An ad-hoc signature, with no identity: what any build has.
        case adHoc
        /// The first Apple Development identity in the keychain.
        case development
    }

    /// A folder holding an installed copy of the Stamps extension bundle, removed afterwards.
    private struct Installed {
        let directory: URL
        let bundle: URL
        let executable: URL
        let manifest: URL

        /// The requirement only this exact copy meets.
        var exactRequirement: String {
            get throws { "cdhash H\"\(try signingValue(kSecCodeInfoUnique) ?? "")\"" }
        }

        /// The team that signed the copy, if one did.
        var team: String? {
            get throws { try signingValue(kSecCodeInfoTeamIdentifier) }
        }

        init(signing: Signing, protocol range: [Int] = [5, 5]) throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-extensions-\(UUID().uuidString)")
            bundle = directory.appendingPathComponent("stamps.sparextension")
            let contents = bundle.appendingPathComponent("Contents")
            for folder in ["MacOS", "Resources"] {
                try FileManager.default.createDirectory(
                    at: contents.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            let built = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent()
                .appendingPathComponent("Stamps")
            guard FileManager.default.fileExists(atPath: built.path) else {
                throw TestFailure("the Stamps example isn't built next to the tests: swift build")
            }
            executable = contents.appendingPathComponent("MacOS/Stamps")
            try FileManager.default.copyItem(at: built, to: executable)
            manifest = contents.appendingPathComponent("Resources/manifest.json")
            let text =
                #"{"id":"stamps","protocol":[\#(range[0]),\#(range[1])],"elements":["card"],"executable":"Stamps"}"#
            try Data(text.utf8).write(to: manifest)
            let information = """
                <?xml version="1.0" encoding="UTF-8"?>
                <plist version="1.0"><dict>
                <key>CFBundleIdentifier</key><string>dev.spar.tests.stamps</string>
                <key>CFBundleExecutable</key><string>Stamps</string>
                <key>CFBundlePackageType</key><string>BNDL</string>
                <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
                </dict></plist>
                """
            try Data(information.utf8).write(to: contents.appendingPathComponent("Info.plist"))
            switch signing {
            case .adHoc: try Self.codesign(bundle, identity: "-")
            case .development:
                try Self.codesign(bundle, identity: try Self.developmentIdentityHash())
            }
        }

        func remove() {
            try? FileManager.default.removeItem(at: directory)
        }

        /// Changes one byte of the helper's code after it was signed.
        func tamper() throws {
            var bytes = try Data(contentsOf: executable)
            guard let range = bytes.range(of: Data("Passport: ".utf8)) else {
                throw TestFailure("the helper has no text to change")
            }
            bytes[range.lowerBound] = UInt8(ascii: "Q")
            try bytes.write(to: executable)
        }

        /// Changes the manifest after the bundle was signed.
        func tamperWithManifest() throws {
            let text = try String(contentsOf: manifest, encoding: .utf8)
            try Data(text.replacingOccurrences(of: "\"card\"", with: "\"card\",\"spy\"").utf8)
                .write(to: manifest)
        }

        private func signingValue(_ key: CFString) throws -> String? {
            var code: SecStaticCode?
            guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess,
                let code
            else { throw TestFailure("can't read the helper's signature") }
            var information: CFDictionary?
            SecCodeCopySigningInformation(
                code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
            let value = (information as? [String: Any])?[key as String]
            if let data = value as? Data {
                return data.map { String(format: "%02x", $0) }.joined()
            }
            return value as? String
        }

        private static func codesign(_ file: URL, identity: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            process.arguments = ["--force", "--sign", identity, file.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw TestFailure("codesign --sign \(identity) failed")
            }
        }

        /// The SHA-1 hash of the keychain's first Apple Development identity: a name can match
        /// two, such as a renewed certificate, and codesign refuses an ambiguous one.
        static func developmentIdentityHash() throws -> String {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
            process.arguments = ["find-identity", "-v", "-p", "codesigning"]
            process.standardOutput = output
            try process.run()
            process.waitUntilExit()
            let text = String(
                decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            for line in text.split(separator: "\n") where line.contains("\"Apple Development") {
                let fields = line.split(separator: " ")
                if fields.count > 1, fields[1].count == 40 {
                    return String(fields[1])
                }
            }
            throw TestFailure("no Apple Development identity in the keychain")
        }

        /// Whether the keychain holds an Apple Development identity to sign with.
        static var hasDevelopmentIdentity: Bool {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
            process.arguments = ["find-identity", "-v", "-p", "codesigning"]
            process.standardOutput = output
            guard (try? process.run()) != nil else { return false }
            process.waitUntilExit()
            let text = String(
                decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return text.contains("\"Apple Development")
        }
    }

    private struct TestFailure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// Integration tests: a real web view and real helper processes, signed as a test asks.
    @MainActor
    @Suite(.serialized, .timeLimit(.minutes(2)))
    struct DesktopExtensionTests {
        /// What the extensions reported, printed when a wait times out.
        private let reports = Reports()

        @MainActor private final class Reports {
            var lines: [String] = []
        }

        private func host(_ installed: Installed?, requirement: String?) -> DesktopHost {
            let reports = reports
            let extensions = DesktopExtensions(
                directories: installed.map { [$0.directory] } ?? [], requirement: requirement,
                noRequirementReason:
                    "this app isn't signed by a team, so it can't check extensions",
                report: { level, message in reports.lines.append("\(level): \(message)") })
            let host = DesktopHost(focusedValues: nil, extensions: extensions) { Passports() }
            host.load()
            return host
        }

        private func run(_ host: DesktopHost, _ body: String) async throws -> Any? {
            try await host.webView.callAsyncJavaScriptBounded(
                body, arguments: [:], in: nil, contentWorld: .page)
        }

        private func waitFor(
            _ host: DesktopHost, _ expression: String, seconds: Double = 15,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                let check = "try { return Boolean(\(expression)); } catch { return false; }"
                if try await run(host, check) as? Bool == true {
                    return
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            let text =
                try await run(host, "return document.body.innerHTML.replace(/\\s+/g, ' ');")
                as? String ?? ""
            let reported: [String] = reports.lines + host.reports.map { $0.message }
            Issue.record(
                "timed out waiting for \(expression); the page shows: \(text); reports: \(reported)",
                sourceLocation: sourceLocation)
        }

        private func shows(_ text: String) -> String {
            // Text content, since an offscreen web view lays nothing out for `innerText`.
            "document.body.textContent.includes(\(String(reflecting: text)))"
        }

        @Test func aSignedHelperLaunchesOnceAndItsInstancesRenderAndSendEvents() async throws {
            let installed = try Installed(signing: .adHoc)
            defer { installed.remove() }
            let host = host(installed, requirement: try installed.exactRequirement)
            defer { host.detachExtensions() }
            try await waitFor(host, shows("Passport: Kyoto"))
            try await waitFor(host, shows("Passport: Quito"))
            try await waitFor(host, shows("First: ready") + " && " + shows("Second: ready"))
            #expect(host.extensionLaunchCount == 1)

            _ = try await run(
                host,
                "document.querySelectorAll('.spar-extension')[0].querySelector('button').click();")
            try await waitFor(host, shows("Last stamp: Kyoto"))
            try await waitFor(host, shows("Stamped once"))
            let counts = try await run(
                host,
                "return [...document.querySelectorAll('.spar-extension')].map((card) => card.textContent.includes('Stamped once'));"
            )
            #expect(counts as? [Bool] == [true, false])
        }

        // Needs a team identity to sign with, which CI's machines don't have.
        @Test(
            .enabled(
                if: Installed.hasDevelopmentIdentity,
                "signing as a team needs an Apple Development identity in the keychain"))
        func aHelperSignedByTheAppsTeamRuns() async throws {
            let installed = try Installed(signing: .development)
            defer { installed.remove() }
            let team = try #require(try installed.team)
            let host = host(
                installed,
                requirement: "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"")
            defer { host.detachExtensions() }
            try await waitFor(host, shows("First: ready"))
            try await waitFor(host, shows("Passport: Kyoto"))
        }

        @Test func helpersNotSignedByTheAppsTeamAreRefused() async throws {
            let installed = try Installed(signing: .adHoc)
            defer { installed.remove() }
            let host = host(
                installed,
                requirement:
                    "anchor apple generic and certificate leaf[subject.OU] = \"ABCDE12345\"")
            try await waitFor(
                host,
                shows(
                    #"First: failed: extension "stamps" isn't signed by this app's team"#))
            try await waitFor(host, shows("Second: failed"))
            #expect(host.extensionLaunchCount == 0)
            // The log has the reason too, once, for the developer and the launch check.
            #expect(
                reports.lines == [#"warning: extension "stamps" isn't signed by this app's team"#])
        }

        @Test func aHelperChangedAfterSigningIsRefused() async throws {
            let installed = try Installed(signing: .adHoc)
            defer { installed.remove() }
            let requirement = try installed.exactRequirement
            try installed.tamper()
            let host = host(installed, requirement: requirement)
            try await waitFor(
                host,
                shows(
                    #"First: failed: extension "stamps" has an invalid signature: it changed after it was signed"#
                ))
            #expect(host.extensionLaunchCount == 0)
        }

        @Test func aManifestChangedAfterSigningIsRefused() async throws {
            let installed = try Installed(signing: .adHoc)
            defer { installed.remove() }
            let requirement = try installed.exactRequirement
            try installed.tamperWithManifest()
            let host = host(installed, requirement: requirement)
            try await waitFor(
                host,
                shows(
                    #"First: failed: extension "stamps" has an invalid signature: it changed after it was signed"#
                ))
            #expect(host.extensionLaunchCount == 0)
        }

        @Test func aHelperThatSpeaksAnotherProtocolIsRefused() async throws {
            let installed = try Installed(signing: .adHoc, protocol: [1, 1])
            defer { installed.remove() }
            let host = host(installed, requirement: try installed.exactRequirement)
            try await waitFor(
                host,
                shows(
                    #"First: failed: extension "stamps" speaks protocol 1...1, but this app speaks 2"#
                ))
            #expect(host.extensionLaunchCount == 0)
        }

        @Test func anExtensionThatIsntInstalledOrCantBeCheckedFails() async throws {
            let missing = host(nil, requirement: "cdhash H\"00\"")
            try await waitFor(missing, shows(#"First: failed: extension "stamps" isn't installed"#))
            let installed = try Installed(signing: .adHoc)
            defer { installed.remove() }
            let unsigned = host(installed, requirement: nil)
            try await waitFor(
                unsigned,
                shows(
                    #"First: failed: extension "stamps" can't be checked: this app isn't signed by a team, so it can't check extensions"#
                ))
        }

        @Test func aHelperThatDiesFailsItsSlotsAndTheAppKeepsWorking() async throws {
            let installed = try Installed(signing: .adHoc)
            defer { installed.remove() }
            let host = host(installed, requirement: try installed.exactRequirement)
            try await waitFor(host, shows("First: ready") + " && " + shows("Second: ready"))
            let pid = try #require(host.extensionProcessID("stamps"))
            kill(pid, SIGKILL)
            try await waitFor(
                host, shows(#"First: failed: extension "stamps" was killed by signal 9"#))
            try await waitFor(
                host, shows(#"Second: failed: extension "stamps" was killed by signal 9"#))
            _ = try await run(
                host, "document.querySelector('#app > div > button, button').click();")
            try await waitFor(host, shows("Count: 1"))
        }
    }
#endif
