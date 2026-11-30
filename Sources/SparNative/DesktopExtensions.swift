// Extensions on the desktop: each runs as a helper process, launched the first time one of its
// slots appears, whose instances the host relays to the page without reading their frames. Each
// platform's host decides which helpers it trusts.

#if !os(WASI)
    import Foundation
    import SparBundleSigning
    import SparProtocol
    import SparRuntime

    /// Decides whether a native host may run an extension bundle: on macOS by its code signature,
    /// elsewhere by a Spar bundle signature with the app's publisher's key.
    package protocol ExtensionTrust {
        /// Why the bundle can't be trusted, or `nil` when it can. Nothing in the bundle has been
        /// read yet: the check must cover the helper and its manifest.
        func problem(with bundle: URL, name: String) -> String?
    }

    /// Trusts the extension bundles sealed with the app's publisher's key: off Apple's platforms,
    /// where no OS signature covers a folder (`docs/extensions.md`).
    package struct BundleSignatureTrust: ExtensionTrust {
        let key: BundlePublicKey

        package init(key: BundlePublicKey) {
            self.key = key
        }

        package func problem(with bundle: URL, name: String) -> String? {
            key.problem(with: bundle).map { "\(name) \($0)" }
        }
    }

    /// How an extension bundle is laid out: as macOS's code signing needs it, or flat elsewhere.
    package enum ExtensionBundleLayout: Sendable {
        /// `Contents/Resources/manifest.json` and the helper in `Contents/MacOS/`.
        case contents
        /// `manifest.json` and the helper side by side.
        case flat

        /// This platform's.
        package static var native: ExtensionBundleLayout {
            #if os(macOS)
                .contents
            #else
                .flat
            #endif
        }

        func manifestFolder(in bundle: URL) -> URL {
            switch self {
            case .contents:
                bundle.appendingPathComponent("Contents/Resources", isDirectory: true)
            case .flat: bundle
            }
        }

        func helper(named name: String, in bundle: URL) -> URL {
            switch self {
            case .contents:
                bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
                    .appendingPathComponent(name)
            case .flat: bundle.appendingPathComponent(name)
            }
        }
    }

    /// Trusts no extension, for a host that can't check them; each is refused with the reason.
    package struct NoExtensionTrust: ExtensionTrust {
        let reason: String

        package init(_ reason: String) {
            self.reason = reason
        }

        package func problem(with bundle: URL, name: String) -> String? {
            "\(name) can't be checked: \(reason)"
        }
    }

    /// Finds, verifies, launches and relays to the extensions a desktop app's pages use.
    ///
    /// One helper runs per extension, shared by every window: each window's host attaches, and
    /// the helper knows each instance as `<host>-<session>`, since every page numbers its own
    /// sessions.
    ///
    /// An extension is a bundle `<id>.sparextension`, in one of the host's extension directories,
    /// holding its helper and its `manifest.json`, so the bundle's signature covers both: on
    /// macOS in `Contents/MacOS/` and `Contents/Resources/`, elsewhere side by side. Before
    /// reading the manifest, the host asks its ``ExtensionTrust``: on macOS whether the bundle is
    /// signed by the app's own team, elsewhere whether it's sealed with the app's publisher's
    /// key; then it checks the manifest's protocol range against its own.
    @MainActor
    package final class DesktopExtensions {
        /// The folders searched for extensions, in order.
        let directories: [URL]
        /// Decides which extension bundles may run.
        let trust: any ExtensionTrust
        /// Where a bundle keeps its manifest and helper.
        let layout: ExtensionBundleLayout
        private let report: @MainActor (RendererConnection.Level, String) -> Void

        /// A host's page: where its sessions' frames go, and how a session's stream ends, with
        /// the reason when the instance failed.
        package struct Page {
            let sendFrames: @MainActor (_ session: String, _ bytes: [UInt8]) -> Void
            let closeSession: @MainActor (_ session: String, _ failure: String?) -> Void

            package init(
                sendFrames: @escaping @MainActor (_ session: String, _ bytes: [UInt8]) -> Void,
                closeSession: @escaping @MainActor (_ session: String, _ failure: String?) -> Void
            ) {
                self.sendFrames = sendFrames
                self.closeSession = closeSession
            }
        }

        private var pages: [Int: Page] = [:]
        private var nextPage = 1

        private enum State {
            case starting([CheckedContinuation<Result<String, ExtensionFailure>, Never>])
            case running(Helper)
            case failed(ExtensionFailure)
        }

        private var states: [String: State] = [:]
        /// Which extension each open instance, `<host>-<session>`, belongs to.
        private var sessions: [String: String] = [:]

        /// How many helpers have been launched, for tests.
        package private(set) var launchCount = 0

        package init(
            directories: [URL], trust: any ExtensionTrust,
            layout: ExtensionBundleLayout = .native,
            report: @escaping @MainActor (RendererConnection.Level, String) -> Void
        ) {
            self.directories = directories
            self.trust = trust
            self.layout = layout
            self.report = report
            // A write to a helper that has just exited must fail, not kill the app. Windows has
            // no SIGPIPE: there the write fails on its own.
            #if !os(Windows)
                signal(SIGPIPE, SIG_IGN)
            #endif
        }

        /// Attaches a host's page, returning its number.
        package func attach(_ page: Page) -> Int {
            let number = nextPage
            nextPage += 1
            pages[number] = page
            return number
        }

        /// Detaches a host's page, ending its instances.
        package func detach(_ number: Int) {
            for (instance, id) in sessions where instance.hasPrefix("\(number)-") {
                sessions[instance] = nil
                if case .running(let helper) = states[id] {
                    helper.send(.message(instance: instance, text: #"{"t":"end"}"#))
                }
            }
            pages[number] = nil
        }

        /// The page and session an instance id names.
        private func split(_ instance: String) -> (page: Page, session: String)? {
            guard let dash = instance.firstIndex(of: "-"), let number = Int(instance[..<dash]),
                let page = pages[number]
            else { return nil }
            return (page, String(instance[instance.index(after: dash)...]))
        }

        /// The process id of an extension's running helper, for tests.
        package func helperProcessID(_ id: String) -> Int32? {
            if case .running(let helper) = states[id] {
                return helper.process.processIdentifier
            }
            return nil
        }

        // MARK: Starting

        /// Starts an extension unless it's running, and returns what it said it is, as the JSON
        /// of `ExtensionSessions.Info`, or why it can't run.
        package func start(_ id: String) async -> Result<String, ExtensionFailure> {
            switch states[id] {
            case .running(let helper):
                return .success(helper.info)
            case .failed(let failure):
                return .failure(failure)
            case .starting(let waiting):
                return await withCheckedContinuation { continuation in
                    states[id] = .starting(waiting + [continuation])
                }
            case nil:
                states[id] = .starting([])
                let result = await launch(id)
                guard case .starting(let waiting) = states[id] else { return result }
                switch result {
                case .success:
                    break
                case .failure(let failure):
                    states[id] = .failed(failure)
                    // The page shows the reason in the extension's place; the log has it too,
                    // for the developer and the launch check.
                    report(.warning, failure.reason)
                }
                for continuation in waiting {
                    continuation.resume(returning: result)
                }
                return result
            }
        }

        private func launch(_ id: String) async -> Result<String, ExtensionFailure> {
            let name = "extension \"\(id)\""
            guard PluginRegistry.isName(id) else {
                return .failure(.notFound("\"\(id)\" isn't an extension id"))
            }
            guard
                let folder = directories.lazy.map({
                    $0.appendingPathComponent("\(id).sparextension", isDirectory: true)
                }).first(where: { FileManager.default.fileExists(atPath: $0.path) })
            else {
                return .failure(.notFound("\(name) isn't installed"))
            }
            // The signature first: it seals the manifest too, so nothing unchecked is read.
            if let problem = trust.problem(with: folder, name: name) {
                return .failure(.refused(problem))
            }
            let manifest: Manifest
            switch Manifest.read(from: layout.manifestFolder(in: folder), id: id) {
            case .success(let read): manifest = read
            case .failure(let failure): return .failure(failure)
            }
            // A version in common: v3 and v4 only add to v2, so an extension built for v2 still runs.
            let supported =
                Int(
                    FrameHeader.supportedVersions.lowerBound)...Int(
                    FrameHeader.supportedVersions.upperBound)
            guard manifest.protocolVersions.overlaps(supported) else {
                return .failure(
                    .refused(
                        "\(name) speaks protocol \(manifest.protocolVersions.lowerBound)..."
                            + "\(manifest.protocolVersions.upperBound), but this app speaks "
                            + "\(supported.lowerBound)...\(supported.upperBound)"))
            }
            let executable = layout.helper(named: manifest.executable, in: folder)
            let helper: Helper
            do {
                helper = try Helper(id: id, executable: executable)
            } catch {
                return .failure(.refused("\(name)'s helper didn't launch: \(error)"))
            }
            launchCount += 1
            helper.onRecord = { [weak self] record in self?.received(record, from: id) }
            helper.onReport = { [weak self] line in self?.report(.warning, "\(name): \(line)") }
            helper.onExit = { [weak self] reason in self?.exited(id, reason: reason) }
            helper.start()
            guard let info = await helper.waitForInfo(seconds: 10) else {
                helper.stop()
                return .failure(.refused("\(name)'s helper didn't say what it is"))
            }
            guard let parsed = Manifest.parseInfo(info), parsed.id == id,
                parsed.protocolVersions == manifest.protocolVersions
            else {
                helper.stop()
                return .failure(.refused("\(name)'s helper doesn't match its manifest"))
            }
            states[id] = .running(helper)
            return .success(info)
        }

        // MARK: Relaying

        /// Relays a message from an instance's renderer, in a host's page, to its extension's
        /// helper. The first message, `hello`, names the element, and so the extension.
        package func receive(_ text: String, session: String, page number: Int) {
            let instance = "\(number)-\(session)"
            if sessions[instance] == nil {
                guard case .hello(let hello)? = try? RendererMessage(json: text),
                    let element = hello.instance?.element,
                    let id = element.split(separator: "/").first.map(String.init)
                else {
                    report(
                        .warning,
                        "ignoring a message for session \(session), which hasn't said hello")
                    return
                }
                sessions[instance] = id
            }
            guard let id = sessions[instance], case .running(let helper) = states[id] else {
                report(
                    .warning,
                    "ignoring a message for session \(session): its extension isn't running")
                return
            }
            helper.send(.message(instance: instance, text: text))
            if case .end? = try? RendererMessage(json: text) {
                sessions[instance] = nil
                pages[number]?.closeSession(session, nil)
            }
        }

        private func received(_ record: HelperRecord, from id: String) {
            guard case .frame(let instance, let bytes) = record, sessions[instance] == id,
                let (page, session) = split(instance)
            else { return }
            page.sendFrames(session, bytes)
        }

        private func exited(_ id: String, reason: String) {
            guard case .running = states[id] else { return }
            let failure = "extension \"\(id)\" \(reason)"
            states[id] = .failed(.crashed(failure))
            report(.error, failure)
            for (instance, owner) in sessions where owner == id {
                sessions[instance] = nil
                if let (page, session) = split(instance) {
                    page.closeSession(session, failure)
                }
            }
        }

        /// Stops every helper, as the app quits.
        package func stopAll() {
            for case .running(let helper) in states.values {
                helper.stop()
            }
        }
    }

    /// Why an extension can't run.
    package enum ExtensionFailure: Error, Equatable {
        /// It isn't installed, or its folder is incomplete.
        case notFound(String)
        /// It's there, but its signature, manifest or protocol was refused.
        case refused(String)
        /// Its helper was running and exited.
        case crashed(String)

        /// The reason, naming the extension.
        package var reason: String {
            switch self {
            case .notFound(let reason), .refused(let reason), .crashed(let reason): reason
            }
        }
    }

    /// An extension's `manifest.json`: its id, protocol range, element names and helper.
    struct Manifest {
        var id: String
        var protocolVersions: ClosedRange<Int>
        var elements: [String]
        var executable: String

        static func read(from folder: URL, id: String) -> Result<Manifest, ExtensionFailure> {
            let name = "extension \"\(id)\""
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
                let text = String(data: data, encoding: .utf8)
            else {
                return .failure(.notFound("\(name) has no manifest.json"))
            }
            guard let manifest = parse(text), manifest.id == id,
                PageServer.isPlainName(manifest.executable)
            else {
                return .failure(.refused("\(name)'s manifest.json isn't valid"))
            }
            return .success(manifest)
        }

        /// The manifest's fields from JSON text; an extension's info has the same ones, less
        /// `executable`.
        static func parse(_ text: String, requiresExecutable: Bool = true) -> Manifest? {
            guard case .object(let fields)? = try? JSONValue(parsing: text),
                case .string(let id)? = fields["id"],
                case .array(let range)? = fields["protocol"], range.count == 2,
                case .number(let low) = range[0], case .number(let high) = range[1],
                low <= high, low.rounded() == low, high.rounded() == high,
                case .array(let elements)? = fields["elements"]
            else { return nil }
            var executable = ""
            if requiresExecutable {
                guard case .string(let name)? = fields["executable"] else { return nil }
                executable = name
            }
            return Manifest(
                id: id, protocolVersions: Int(low)...Int(high),
                elements: elements.compactMap {
                    if case .string(let name) = $0 { name } else { nil }
                },
                executable: executable)
        }

        static func parseInfo(_ text: String) -> Manifest? {
            parse(text, requiresExecutable: false)
        }
    }

    /// A running helper process and its channel.
    @MainActor
    final class Helper {
        let id: String
        let process = Process()
        private let input = Pipe()
        private let output = Pipe()
        private let errors = Pipe()
        private(set) var info = ""
        private var infoWaiters: [CheckedContinuation<String?, Never>] = []
        private var isStopping = false

        var onRecord: @MainActor (HelperRecord) -> Void = { _ in }
        var onReport: @MainActor (String) -> Void = { _ in }
        var onExit: @MainActor (String) -> Void = { _ in }

        init(id: String, executable: URL) throws {
            self.id = id
            process.executableURL = executable
            process.standardInput = input
            process.standardOutput = output
            process.standardError = errors
        }

        func start() {
            // Each handler runs on a queue of its own, one call at a time, so each is `@Sendable`
            // rather than taking on the main actor; records are handled on the main actor in the
            // order they were read.
            nonisolated(unsafe) var reader = HelperRecordReader()
            output.fileHandleForReading.readabilityHandler = { @Sendable [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    return
                }
                let records = (try? reader.append(data)) ?? []
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.handle(records) }
                }
            }
            errors.fileHandleForReading.readabilityHandler = { @Sendable [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    return
                }
                let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
                    .map(String.init)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        for line in lines { self?.onReport(line) }
                    }
                }
            }
            process.terminationHandler = { @Sendable [weak self] process in
                let reason =
                    process.terminationReason == .uncaughtSignal
                    ? "was killed by signal \(process.terminationStatus)"
                    : "exited with status \(process.terminationStatus)"
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.exited(reason) }
                }
            }
            do {
                try process.run()
            } catch {
                exited("didn't launch: \(error)")
            }
        }

        private func handle(_ records: [HelperRecord]) {
            for record in records {
                if case .info(let text) = record, info.isEmpty {
                    info = text
                    for waiter in infoWaiters { waiter.resume(returning: text) }
                    infoWaiters = []
                } else {
                    onRecord(record)
                }
            }
        }

        private func exited(_ reason: String) {
            for waiter in infoWaiters { waiter.resume(returning: nil) }
            infoWaiters = []
            if !isStopping {
                onExit(reason)
            }
        }

        /// Waits for the helper to say what it is; `nil` if it exits or takes too long.
        func waitForInfo(seconds: Double) async -> String? {
            if !info.isEmpty {
                return info
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard let self, self.info.isEmpty else { return }
                for waiter in self.infoWaiters { waiter.resume(returning: nil) }
                self.infoWaiters = []
            }
            return await withCheckedContinuation { infoWaiters.append($0) }
        }

        func send(_ record: HelperRecord) {
            guard process.isRunning else { return }
            // A helper that exits meanwhile is reported by its termination handler.
            try? input.fileHandleForWriting.write(contentsOf: record.encoded)
        }

        func stop() {
            isStopping = true
            try? input.fileHandleForWriting.close()
            if process.isRunning {
                process.terminate()
            }
        }
    }
    extension DesktopExtensions {
        /// The name of the publisher's key file beside an app's executable, off Apple's platforms.
        package static let publicKeyFile = "extensions.pub"

        /// The extensions an app off Apple's platforms can use: shipped with it (`Extensions`
        /// beside its executable on Windows, `../lib/<app>/extensions` on Linux), or installed
        /// later in the user's data folder; trusted when they're sealed with the publisher's key,
        /// which the app is packaged with as `extensions.pub` beside its executable.
        package static func forThisApp(
            named name: String, executable: URL? = Bundle.main.executableURL,
            environment: [String: String] = ProcessInfo.processInfo.environment,
            report: @escaping @MainActor (RendererConnection.Level, String) -> Void
        ) -> DesktopExtensions {
            let folder = executable?.deletingLastPathComponent()
            var directories: [URL] = []
            #if os(Windows)
                if let folder {
                    directories.append(
                        folder.appendingPathComponent("Extensions", isDirectory: true))
                }
                if let local = environment["LOCALAPPDATA"], !local.isEmpty {
                    directories.append(
                        URL(fileURLWithPath: local, isDirectory: true)
                            .appendingPathComponent(name, isDirectory: true)
                            .appendingPathComponent("Extensions", isDirectory: true))
                }
            #else
                if let folder {
                    directories.append(
                        folder.deletingLastPathComponent()
                            .appendingPathComponent("lib/\(name)/extensions", isDirectory: true))
                }
                let data: URL? =
                    if let home = environment["XDG_DATA_HOME"], home.hasPrefix("/") {
                        URL(fileURLWithPath: home, isDirectory: true)
                    } else if let home = environment["HOME"], !home.isEmpty {
                        URL(fileURLWithPath: home, isDirectory: true)
                            .appendingPathComponent(".local/share", isDirectory: true)
                    } else {
                        nil
                    }
                if let data {
                    directories.append(
                        data.appendingPathComponent("\(name)/extensions", isDirectory: true))
                }
            #endif
            let trust: any ExtensionTrust
            if let keyFile = folder?.appendingPathComponent(publicKeyFile),
                let text = try? String(contentsOf: keyFile, encoding: .utf8)
            {
                if let key = try? BundlePublicKey(base64: text) {
                    trust = BundleSignatureTrust(key: key)
                } else {
                    trust = NoExtensionTrust(
                        "this app's publisher key (\(publicKeyFile)) isn't an Ed25519 key")
                }
            } else {
                trust = NoExtensionTrust(
                    "this app has no publisher key beside it (\(publicKeyFile)), so it can't check extensions"
                )
            }
            return DesktopExtensions(directories: directories, trust: trust, report: report)
        }
    }
#endif
