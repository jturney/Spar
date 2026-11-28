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
            return ["http", "https", "mailto"].contains(scheme) ? .openOutside : .refuse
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

        /// The page a shell shows when the server can't be reached: what happened, and a button
        /// that tries again, in Spar's own styles.
        package static func unreachablePage(app name: String, server: URL, problem: String)
            -> String
        {
            let styles =
                WebAssets.folder.flatMap {
                    try? String(contentsOf: $0.appendingPathComponent("spar.css"), encoding: .utf8)
                } ?? ""
            let address = escaped(server.absoluteString)
            let host = escaped(
                server.host.map { host in server.port.map { "\(host):\($0)" } ?? host }
                    ?? server.absoluteString)
            return """
                <!doctype html>
                <html lang="en">
                <head>
                <meta charset="utf-8">
                <title>\(escaped(name))</title>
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
                </style>
                </head>
                <body>
                <main class="spar-unreachable">
                <h1>Can't reach \(escaped(name))</h1>
                <p>\(escaped(name)) runs on \(host), which didn't answer. Check your connection, then try again.</p>
                <p class="spar-unreachable-detail">\(escaped(problem))</p>
                <a class="spar-button" href="\(address)">Try Again</a>
                </main>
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
