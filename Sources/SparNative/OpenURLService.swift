// Opening a URL in the user's default app, which every desktop host does the same way except for
// the call that hands the URL to the system (docs/desktop.md, "Opening a URL").

#if !os(WASI)
    import Foundation
    import SparCore

    /// Opens URLs for a desktop app: an app's own `openURL` calls, the links its remote shell's
    /// page opens outside, and the requests a server's page hands its desktop app.
    ///
    /// The service decides what may open, in one place for all hosts, and ``launch`` is the
    /// platform's call that hands a URL over: `NSWorkspace` on macOS, GIO's default handler on
    /// Linux, `ShellExecuteW` on Windows. Each host module provides its own as `system()`.
    /// Tests replace ``launch`` so nothing is really opened.
    @MainActor
    package final class OpenURLService {
        /// Hands a URL the policy allowed to the system, and says whether it took it.
        package var launch: @MainActor (URL) async -> Bool

        package init(launch: @escaping @MainActor (URL) async -> Bool) {
            self.launch = launch
        }

        /// The schemes that open wherever the app runs.
        nonisolated package static let webSchemes: Set<String> = ["http", "https", "mailto"]

        /// Whether the policy lets `url` open: `http`, `https` and `mailto` always; `file` only
        /// where `allowsFiles` says the app and the user share a machine, and only for a file
        /// that exists; any other scheme, or a URL with none, never.
        nonisolated package static func allows(_ url: URL, allowsFiles: Bool) -> Bool {
            guard let scheme = url.scheme?.lowercased() else { return false }
            if webSchemes.contains(scheme) {
                return true
            }
            guard scheme == "file", allowsFiles, url.isFileURL, !url.path.isEmpty else {
                return false
            }
            return FileManager.default.fileExists(atPath: url.path)
        }

        /// Opens `url` if the policy allows it.
        ///
        /// - Parameter allowsFiles: Whether a `file` URL may open: true for an app running on the
        ///   user's machine, false for a page a server's app is shown in, whose files are the
        ///   server's.
        /// - Returns: Whether the URL was handed to the system.
        package func open(_ url: URL, allowsFiles: Bool = true) async -> Bool {
            guard Self.allows(url, allowsFiles: allowsFiles) else { return false }
            return await launch(url)
        }

        /// The action a desktop app's views see in their environment.
        package var action: OpenURLAction {
            OpenURLAction(platform: { [self] url in await open(url) })
        }
    }
#endif
