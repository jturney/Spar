// What every platform's remote shell does alike: a desktop app whose page, and the app behind
// it, come from a Spar server (docs/server.md, "Desktop apps on a server").

#if !os(WASI)
    import Foundation

    /// Where a remote shell's web view may go: the server's own pages, and the pages the user
    /// signs in on; anything else opens in the user's browser.
    package struct RemotePolicy: Sendable, Equatable {
        /// What becomes of a navigation.
        package enum Decision: Sendable, Equatable {
            /// The web view loads it.
            case allow
            /// The user's browser opens it, and the web view stays where it is.
            case openOutside
            /// Nothing loads it.
            case refuse
        }

        /// The server's page, which the shell loads at launch.
        package let server: URL
        /// The origins the web view may load besides the server's, such as a single-sign-on
        /// provider's, as `https://login.example`.
        package let allowedOrigins: [String]

        package init(server: URL, allowedOrigins: [String] = []) {
            self.server = server
            self.allowedOrigins = allowedOrigins.map(Self.normalized)
        }

        /// What becomes of a navigation to `url`: the server's origin and the allowed ones load
        /// in the web view; other web pages, and mail links, open outside; anything else, such as
        /// a file or a custom scheme, is refused. `about:blank` and `data:` frames stay inside,
        /// since a page makes them itself.
        package func decide(_ url: URL?) -> Decision {
            guard let url, let scheme = url.scheme?.lowercased() else { return .refuse }
            if url.absoluteString == "about:blank" || scheme == "data" {
                return .allow
            }
            if let origin = Self.origin(of: url),
                origin == Self.origin(of: server) || allowedOrigins.contains(origin)
            {
                return .allow
            }
            return OpenURLService.webSchemes.contains(scheme) ? .openOutside : .refuse
        }

        /// The URL a link the user followed to a new window opens outside, which is every web
        /// page or mail link, whether or not the web view may load it: a `Link` opens in the
        /// browser and leaves the app's window where it is, even for the server's own address.
        /// Anything else, such as a file or a custom scheme, is `nil`.
        package static func outsideLink(_ url: URL?) -> URL? {
            guard let url, let scheme = url.scheme?.lowercased(),
                OpenURLService.webSchemes.contains(scheme)
            else { return nil }
            return url
        }

        /// What becomes of a navigation under `policy`, or, before the server's address is
        /// known, under none: only a page the shell made itself (`about:blank`, `data:`) loads.
        package static func decide(_ url: URL?, under policy: RemotePolicy?) -> Decision {
            if let policy { return policy.decide(url) }
            guard let url, let scheme = url.scheme?.lowercased() else { return .refuse }
            return url.absoluteString == "about:blank" || scheme == "data" ? .allow : .refuse
        }

        /// A URL's origin, as `https://host[:port]`, lowercased, without a default port.
        static func origin(of url: URL) -> String? {
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                let host = url.host?.lowercased()
            else { return nil }
            let defaultPort = scheme == "https" ? 443 : 80
            let port = url.port.flatMap { $0 == defaultPort ? nil : $0 }.map { ":\($0)" } ?? ""
            return "\(scheme)://\(host)\(port)"
        }

        private static func normalized(_ origin: String) -> String {
            URL(string: origin).flatMap(Self.origin(of:)) ?? origin.lowercased()
        }

        /// What a remote shell adds to its web view's user agent, so the server knows the page
        /// is in a desktop app; the server uses it only to describe the session.
        package static let userAgentToken = "SparDesktop/1"

        /// The link the pages a shell makes use for Try Again when the server comes from a
        /// closure: the shell runs the closure again rather than loading an address.
        package static let retryLink = "spar-remote:retry"

        /// The link the can't-start page uses for Open Settings, in an app with a settings
        /// window.
        package static let settingsLink = "spar-remote:settings"

        /// The link the waiting-for-sign-in page uses for Cancel.
        package static let cancelLink = "spar-remote:cancel"

        /// A link only the shell's own pages may follow.
        package enum HostLink: Equatable, Sendable {
            /// Run the server's closure again.
            case retry
            /// Open the app's settings window.
            case settings
            /// End the sign-in that's waiting on the system's browser.
            case cancel
        }

        /// The shell's own link `url` is, if it's one and the page that followed it is one the
        /// shell made (`fromShellPage`); a server's page can't follow one, and ``decide(_:)``
        /// refuses it there as it does any scheme it doesn't know.
        package static func hostLink(_ url: URL?, fromShellPage: Bool) -> HostLink? {
            guard fromShellPage, let url else { return nil }
            switch url.absoluteString {
            case retryLink: return .retry
            case settingsLink: return .settings
            case cancelLink: return .cancel
            default: return nil
            }
        }

        /// The page a shell shows when the server can't be reached: what happened, and a button
        /// that tries again, in Spar's own styles. Try Again loads `server` again, or, when
        /// `retriesClosure`, follows ``retryLink`` so the shell runs its closure again.
        package static func unreachablePage(
            app name: String, server: URL, problem: String, retriesClosure: Bool = false
        ) -> String {
            let host = escaped(
                server.host.map { host in server.port.map { "\(host):\($0)" } ?? host }
                    ?? server.absoluteString)
            let retry = escaped(retriesClosure ? retryLink : server.absoluteString)
            return shellPage(
                title: name,
                body: """
                    <main class="spar-unreachable">
                    <h1>Can't reach \(escaped(name))</h1>
                    <p>\(escaped(name)) runs on \(host), which didn't answer. Check your connection, then try again.</p>
                    <p class="spar-unreachable-detail">\(escaped(problem))</p>
                    <a class="spar-button" href="\(retry)">Try Again</a>
                    </main>
                    """)
        }

        /// The page a shell shows while its closure starts the server: a spinner and the app's
        /// name, which fade in only after a quarter of a second, so a server that's up at once
        /// never flashes it.
        package static func startingPage(app name: String) -> String {
            shellPage(
                title: name,
                body: """
                    <main class="spar-unreachable spar-starting">
                    <div class="spar-progress spar-progress-circular spar-progress-indeterminate" role="progressbar" aria-label="Starting">
                    <svg class="spar-progress-circle" viewBox="0 0 24 24" aria-hidden="true">
                    <circle class="spar-progress-circle-track" cx="12" cy="12" r="10"/>
                    <circle class="spar-progress-circle-fill" cx="12" cy="12" r="10" pathLength="100"/>
                    </svg>
                    </div>
                    <h1>Starting \(escaped(name))…</h1>
                    </main>
                    """)
        }

        /// The page a shell shows when its closure threw: why, and a button that runs the
        /// closure again; with `opensSettings`, for an app with a settings window, a second
        /// button beside it that opens the window, through ``settingsLink``.
        package static func cantStartPage(
            app name: String, problem: String, opensSettings: Bool = false
        ) -> String {
            let retry = #"<a class="spar-button" href="\#(escaped(retryLink))">Try Again</a>"#
            let actions =
                opensSettings
                ? """
                <div class="spar-unreachable-actions">
                \(retry)
                <a class="spar-button spar-button-style-bordered" href="\(escaped(settingsLink))">Open Settings…</a>
                </div>
                """
                : retry
            return shellPage(
                title: name,
                body: """
                    <main class="spar-unreachable">
                    <h1>Can't start \(escaped(name))</h1>
                    <p>\(escaped(name)) couldn't start its server.</p>
                    <p class="spar-unreachable-detail">\(escaped(problem))</p>
                    \(actions)
                    </main>
                    """)
        }

        /// The page a window shows while the user signs in through the system's browser: what to
        /// do, and a Cancel link that follows ``cancelLink``.
        package static func signInWaitingPage(app name: String) -> String {
            shellPage(
                title: name,
                body: """
                    <main class="spar-unreachable">
                    <h1>Continue signing in in your browser</h1>
                    <p>\(escaped(name)) is waiting for you to finish signing in. This window continues when you do.</p>
                    <a class="spar-button spar-button-style-bordered" href="\(escaped(cancelLink))">Cancel</a>
                    </main>
                    """)
        }

        /// The page a window shows when signing in didn't finish: why, and a button that loads the
        /// server's page again, which sends the window back to the sign-in page.
        package static func cantSignInPage(
            app name: String, server: URL, problem: String
        ) -> String {
            shellPage(
                title: name,
                body: """
                    <main class="spar-unreachable">
                    <h1>Can't sign in to \(escaped(name))</h1>
                    <p class="spar-unreachable-detail">\(escaped(problem))</p>
                    <a class="spar-button" href="\(escaped(server.absoluteString))">Try Again</a>
                    </main>
                    """)
        }

        /// A page of the shell's own, in Spar's styles, which read only the theme's tokens.
        private static func shellPage(title: String, body: String) -> String {
            let styles =
                WebAssets.folder.flatMap {
                    try? String(contentsOf: $0.appendingPathComponent("spar.css"), encoding: .utf8)
                } ?? ""
            return """
                <!doctype html>
                <html lang="en">
                <head>
                <meta charset="utf-8">
                <title>\(escaped(title))</title>
                <style>\(styles)
                body { margin: 0; background-color: var(--spar-color-bg); color: var(--spar-color-text);
                  font-family: var(--spar-font-family); font-size: var(--spar-font-size-body);
                  line-height: var(--spar-line-height-body); }
                .spar-unreachable { box-sizing: border-box; display: flex; flex-direction: column;
                  align-items: center; justify-content: center; gap: var(--spar-space-3);
                  min-height: 100vh; padding: var(--spar-space-6); text-align: center; }
                .spar-unreachable h1 { margin: 0; font-size: var(--spar-font-size-title);
                  font-weight: var(--spar-font-weight-semibold); }
                .spar-unreachable p { margin: 0; max-width: 32em; color: var(--spar-color-text-secondary); }
                .spar-unreachable .spar-unreachable-detail { font-size: var(--spar-font-size-caption);
                  line-height: var(--spar-line-height-caption); }
                .spar-unreachable a.spar-button { text-decoration: none; margin-top: var(--spar-space-2); }
                .spar-unreachable-actions { display: flex; flex-wrap: wrap; justify-content: center;
                  gap: var(--spar-space-2); }
                .spar-starting { opacity: 0;
                  animation: spar-starting-in var(--spar-duration-fast) var(--spar-easing-standard) 250ms forwards; }
                @keyframes spar-starting-in { to { opacity: 1; } }
                </style>
                </head>
                <body>
                \(body)
                </body>
                </html>
                """
        }

        private static func escaped(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&#39;")
        }
    }
#endif
