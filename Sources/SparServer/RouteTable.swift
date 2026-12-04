// The supervisor's table of routes: how a request's path is read, which route answers it, and
// what is checked at startup so no route can answer a path the server owns.

#if !os(WASI) && !os(Windows)
    import Foundation
    import SparNative

    /// Why the routes can't be served; the message is what the server stops with.
    struct RouteError: Error, CustomStringConvertible {
        let description: String

        init(_ description: String) {
            self.description = description
        }
    }

    /// A request's path, read from the text the client wrote and not from a decoded copy, so an
    /// encoded separator can't make one route's path look like another's.
    struct RequestPath: Equatable {
        /// The segments as written.
        let raw: [String]
        /// The same segments, percent-decoded, none holding a `/`, `\`, NUL or being `.` or `..`.
        let decoded: [String]
        /// Whether the path ended in `/`.
        let hasTrailingSlash: Bool

        /// The path of a request target, or `nil` if it is one no route may answer: a target
        /// that isn't a path, one with a backslash, a NUL, a character that isn't printable
        /// ASCII, an encoded `/`, `\` or NUL, an empty segment, or a segment that is `.` or `..`,
        /// as written or percent-encoded.
        init?(uri: String) {
            let target = uri.firstIndex(of: "?").map { String(uri[..<$0]) } ?? uri
            guard target.hasPrefix("/"),
                target.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F && $0 != 0x5C && $0 != 0x23 })
            else { return nil }
            let lowered = target.lowercased()
            guard !lowered.contains("%2f"), !lowered.contains("%5c"), !lowered.contains("%00")
            else { return nil }
            var segments = target.dropFirst().split(
                separator: "/", omittingEmptySubsequences: false
            )
            .map(String.init)
            var trailing = false
            if segments.count > 1, segments.last == "" {
                trailing = true
                segments.removeLast()
            }
            if segments == [""] {
                segments = []
            }
            var decoded: [String] = []
            for segment in segments {
                guard !segment.isEmpty, let text = segment.removingPercentEncoding,
                    text != ".", text != "..", !text.contains("/"), !text.contains("\\"),
                    !text.unicodeScalars.contains("\0")
                else { return nil }
                decoded.append(text)
            }
            raw = segments
            self.decoded = decoded
            hasTrailingSlash = trailing
        }
    }

    /// The routes of a server, checked, with the files of its static folders listed.
    struct RouteTable: Sendable {
        /// One route: what the app gave, and what it was made into.
        struct Entry: Sendable {
            let route: ServerRoute
            let segments: [String]
            let folder: StaticFolder?
        }

        /// A request's path matched to a route.
        struct Hit: Sendable {
            let entry: Entry
            /// The path's decoded segments after the route's own.
            let components: [String]
            /// The path as the client wrote it, decoded.
            let path: String
            /// Whether it names the folder's index: its prefix, with or without a trailing slash.
            let isIndex: Bool
        }

        let entries: [Entry]

        /// - Parameter serverRoutes: The routes the server answers itself, such as the sign-in
        ///   completion; they're added after the app's, whose paths may not cover them.
        init(
            _ routes: [ServerRoute], assets: PageAssets, serverRoutes: [ServerRoute] = []
        ) throws {
            var entries: [Entry] = []
            for route in routes {
                guard let segments = Self.segments(ofRoutePath: route.path) else {
                    throw RouteError("route \"\(route.path)\" is not a valid path")
                }
                guard !route.methods.isEmpty else {
                    throw RouteError("route \"\(route.path)\" has no methods")
                }
                guard route.maxBodySize >= 0, route.maxBodySize <= ServerRoute.largestBodySize
                else {
                    throw RouteError(
                        "route \"\(route.path)\" has a body limit outside 0 to "
                            + "\(ServerRoute.largestBodySize) bytes")
                }
                guard route.timeout > .zero else {
                    throw RouteError("route \"\(route.path)\" has a timeout that isn't positive")
                }
                var folder: StaticFolder?
                if case .folder(let url, let index, let policy) = route.kind {
                    folder = try StaticFolder(url, at: route.path, index: index, policy: policy)
                }
                entries.append(Entry(route: route, segments: segments, folder: folder))
            }
            for (position, entry) in entries.enumerated() {
                for other in entries[(position + 1)...] where Self.overlap(entry, other) {
                    throw RouteError(
                        "routes \"\(entry.route.path)\" and \"\(other.route.path)\" overlap")
                }
                if let owned = Self.owned(by: assets).first(where: {
                    Self.overlap(entry.segments, entry.route.match, $0.segments, $0.match)
                }) {
                    throw RouteError(
                        "route \"\(entry.route.path)\" overlaps the server's own \(owned.path)")
                }
            }
            for route in serverRoutes {
                guard let segments = Self.segments(ofRoutePath: route.path) else {
                    throw RouteError("the server's route \"\(route.path)\" is not a valid path")
                }
                entries.append(Entry(route: route, segments: segments, folder: nil))
            }
            self.entries = entries
        }

        /// The segments of a route's path, or `nil` if it isn't one the server accepts.
        static func segments(ofRoutePath path: String) -> [String]? {
            guard path.hasPrefix("/"), path != "/", !path.hasSuffix("/") else { return nil }
            let segments = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
                .map(String.init)
            for segment in segments {
                guard !segment.isEmpty, segment != ".", segment != "..",
                    segment.utf8.allSatisfy({
                        ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A)
                            || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2E || $0 == 0x5F
                            || $0 == 0x2D || $0 == 0x7E
                    })
                else { return nil }
            }
            return segments
        }

        /// What the server answers itself: the session socket, the app's images, the plugins and
        /// each file of the page's table.
        private struct Owned {
            let path: String
            let segments: [String]
            let match: ServerRoute.Match
        }

        private static func owned(by assets: PageAssets) -> [Owned] {
            var owned = [
                Owned(path: "/session", segments: ["session"], match: .prefix),
                Owned(path: "/assets", segments: ["assets"], match: .prefix),
                Owned(path: "/plugins", segments: ["plugins"], match: .prefix),
                Owned(
                    path: SignInCompletion.path, segments: ["spar", "sign-in"], match: .exact),
            ]
            for path in assets.paths.sorted() where path != "/" {
                owned.append(
                    Owned(
                        path: path,
                        segments: path.dropFirst().split(separator: "/").map(String.init),
                        match: .exact))
            }
            return owned
        }

        /// Whether two routes could answer one request with one method.
        private static func overlap(_ first: Entry, _ second: Entry) -> Bool {
            !first.route.methods.isDisjoint(with: second.route.methods)
                && overlap(first.segments, first.route.match, second.segments, second.route.match)
        }

        /// Whether two paths, exact or prefix, have a path in common.
        private static func overlap(
            _ first: [String], _ firstMatch: ServerRoute.Match, _ second: [String],
            _ secondMatch: ServerRoute.Match
        ) -> Bool {
            switch (firstMatch, secondMatch) {
            case (.exact, .exact): first == second
            case (.prefix, .exact): second.starts(with: first)
            case (.exact, .prefix): first.starts(with: second)
            case (.prefix, .prefix): first.starts(with: second) || second.starts(with: first)
            }
        }

        // MARK: Matching

        /// The routes whose paths a request's path matches, whatever their methods.
        func candidates(for path: RequestPath) -> [Hit] {
            var hits: [Hit] = []
            for entry in entries {
                let count = entry.segments.count
                guard path.raw.count >= count, Array(path.raw.prefix(count)) == entry.segments
                else { continue }
                let isOwnPath = path.raw.count == count
                let isIndex = isOwnPath && entry.folder?.index != nil
                if path.hasTrailingSlash && !isIndex { continue }
                if entry.route.match == .exact && !isOwnPath { continue }
                hits.append(
                    Hit(
                        entry: entry, components: Array(path.decoded.dropFirst(count)),
                        path: "/" + path.decoded.joined(separator: "/"), isIndex: isIndex))
            }
            return hits
        }

        /// The hit that answers `method`: a route that lists it, or for `HEAD`, one that lists
        /// `GET`.
        static func answering(
            _ method: ServerRoute.Method?, among hits: [Hit]
        ) -> Hit? {
            guard let method else { return nil }
            if let hit = hits.first(where: { $0.entry.route.methods.contains(method) }) {
                return hit
            }
            if method == .head {
                return hits.first { $0.entry.route.methods.contains(.get) }
            }
            return nil
        }

        /// The `Allow` header for a path: what its routes answer, with `HEAD` wherever `GET` is.
        static func allow(for hits: [Hit]) -> String {
            var methods = Set<ServerRoute.Method>()
            for hit in hits {
                methods.formUnion(hit.entry.route.methods)
            }
            if methods.contains(.get) { methods.insert(.head) }
            return ServerRoute.Method.allCases.filter(methods.contains)
                .map { $0.rawValue.uppercased() }.joined(separator: ", ")
        }
    }

    // MARK: Static folders

    /// The files of a static folder, listed at startup, and how to serve them.
    struct StaticFolder: Sendable {
        struct File: Sendable {
            /// The file's resolved path.
            let path: String
            let contentType: String
        }

        /// How deep a folder is listed: subfolders of subfolders to this many levels.
        static let depthLimit = 8
        /// The most files a folder may have.
        static let fileLimit = 2000
        static let defaultPolicy =
            "default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'self'; "
            + "form-action 'self'"

        /// The files, by their path under the folder, as `a/b.js`.
        let files: [String: File]
        /// The file the prefix itself is.
        let index: String?
        let policy: String

        init(_ folder: URL, at prefix: String, index: String?, policy: String?) throws {
            let resolved = folder.resolvingSymlinksInPath().standardizedFileURL
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isFolder),
                isFolder.boolValue
            else { throw RouteError("the static folder for \"\(prefix)\" isn't a folder") }
            if let policy {
                guard RouteHeaders.isValue(policy) else {
                    throw RouteError("the policy for \"\(prefix)\" isn't a header value")
                }
            }
            self.policy = policy ?? Self.defaultPolicy
            var files: [String: File] = [:]
            try Self.list(
                resolved, under: resolved.path, depth: 0, name: "", chain: [resolved.path],
                into: &files, prefix: prefix)
            if let index {
                guard PageServer.isPlainName(index), files[index] != nil else {
                    throw RouteError("the index \"\(index)\" for \"\(prefix)\" isn't a file in it")
                }
            }
            self.files = files
            self.index = index
        }

        /// Lists a folder's plain files, and those of its plain subfolders, that stay inside the
        /// root once symbolic links are followed. `chain` is the resolved folders being listed,
        /// so a link back to one of them is skipped, not followed round again.
        private static func list(
            _ folder: URL, under root: String, depth: Int, name: String, chain: [String],
            into files: inout [String: File], prefix: String
        ) throws {
            let entries =
                (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            let inside = root.hasSuffix("/") ? root : root + "/"
            for entry in entries.sorted() where PageServer.isPlainName(entry) {
                let resolved = folder.appendingPathComponent(entry)
                    .resolvingSymlinksInPath().standardizedFileURL
                guard resolved.path.hasPrefix(inside),
                    let values = try? resolved.resourceValues(forKeys: [
                        .isRegularFileKey, .isDirectoryKey,
                    ])
                else { continue }
                let served = name.isEmpty ? entry : "\(name)/\(entry)"
                if values.isRegularFile == true {
                    guard files.count < fileLimit else {
                        throw RouteError(
                            "the static folder for \"\(prefix)\" has more than \(fileLimit) files")
                    }
                    files[served] = File(
                        path: resolved.path, contentType: contentType(of: entry))
                } else if values.isDirectory == true, !chain.contains(resolved.path) {
                    guard depth < depthLimit else {
                        throw RouteError(
                            "the static folder for \"\(prefix)\" is more than \(depthLimit) "
                                + "folders deep")
                    }
                    try list(
                        resolved, under: root, depth: depth + 1, name: served,
                        chain: chain + [resolved.path], into: &files, prefix: prefix)
                }
            }
        }

        /// The file a request for these segments, under the prefix, names.
        func file(for components: [String], isIndex: Bool) -> File? {
            if isIndex { return index.flatMap { files[$0] } }
            guard !components.isEmpty, components.allSatisfy(PageServer.isPlainName) else {
                return nil
            }
            return files[components.joined(separator: "/")]
        }

        /// A file's type, by its extension; no sniffing, so it is the type.
        static func contentType(of name: String) -> String {
            switch URL(fileURLWithPath: name).pathExtension.lowercased() {
            case "html": "text/html; charset=utf-8"
            case "js", "mjs": "text/javascript; charset=utf-8"
            case "css": "text/css; charset=utf-8"
            case "json", "map": "application/json"
            case "txt": "text/plain; charset=utf-8"
            case "svg": "image/svg+xml"
            case "png": "image/png"
            case "jpg", "jpeg": "image/jpeg"
            case "gif": "image/gif"
            case "webp": "image/webp"
            case "avif": "image/avif"
            case "ico": "image/x-icon"
            case "woff2": "font/woff2"
            case "woff": "font/woff"
            case "wasm": "application/wasm"
            case "webmanifest": "application/manifest+json"
            default: "application/octet-stream"
            }
        }
    }

    /// The rules for header names and values.
    enum RouteHeaders {
        /// A character of an HTTP token.
        static func isTokenCharacter(_ byte: UInt8) -> Bool {
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A) || "!#$%&'*+-.^_`|~".utf8.contains(byte)
        }

        static func isName(_ name: String) -> Bool {
            !name.isEmpty && name.utf8.allSatisfy(isTokenCharacter)
        }

        /// A value with no CR, LF, NUL or other control character but tab.
        static func isValue(_ value: String) -> Bool {
            value.utf8.allSatisfy { ($0 >= 0x20 && $0 != 0x7F) || $0 == 0x09 }
        }

        /// The headers the server writes itself, or that only cookies may set.
        static let reserved: Set<String> = [
            "content-length", "transfer-encoding", "connection", "upgrade", "set-cookie",
            "keep-alive", "trailer", "te", "proxy-connection",
        ]
    }
#endif
