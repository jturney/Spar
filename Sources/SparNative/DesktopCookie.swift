// The cookie a remote shell sets in its web view's store so that a server it started on this
// machine can tell the app's own pages from any other local process (docs/server.md, "Desktop
// apps on a server").

#if !os(WASI)
    import Foundation

    /// The `spar-desktop` cookie: a session cookie, host-only, path `/`, `HttpOnly` and
    /// `SameSite=Strict`, whose value is the secret the app gave its server.
    ///
    /// It exists only for a loopback server, so a secret meant for a local child is never sent
    /// to a server elsewhere.
    package struct DesktopCookie: Sendable, Equatable {
        /// The cookie's name, which the server reads.
        package static let name = "spar-desktop"

        /// The host the cookie is for, exactly: no `Domain` attribute, so no other host gets it.
        package let host: String
        /// The secret.
        package let value: String

        /// The cookie for `server`, or `nil` when `server` isn't a loopback `http` or `https`
        /// address.
        package init?(secret: String, for server: URL) {
            guard Self.isLoopback(server), let host = server.host else { return nil }
            // A bracketed IPv6 host is stored without its brackets.
            self.host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
            value = secret
        }

        /// Whether `url` is an `http` or `https` address on this machine: `localhost`, an
        /// address in `127.0.0.0/8`, or `::1`.
        package static func isLoopback(_ url: URL) -> Bool {
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                let raw = url.host?.lowercased()
            else { return false }
            let host = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            if host == "localhost" || host == "::1" || host == "0:0:0:0:0:0:0:1" {
                return true
            }
            let parts = host.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 4, parts[0] == "127" else { return false }
            return parts.allSatisfy { part in
                !part.isEmpty && part.count <= 3 && part.allSatisfy(\.isASCII)
                    && UInt8(part) != nil
            }
        }
    }
#endif
