// Who a client is by address: the connection's, or, behind a trusted reverse proxy, the one the
// proxy reports in the header it writes (docs/server.md, "The client's address").

#if !os(WASI) && !os(Windows)
    import Foundation

    #if canImport(Darwin)
        import Darwin
    #elseif canImport(Glibc)
        import Glibc
    #elseif canImport(Musl)
        import Musl
    #endif

    /// An IPv4 or IPv6 address, as its bytes: four or sixteen. An IPv4-mapped IPv6 address is
    /// always the IPv4 address it maps, so equal addresses are equal values.
    struct IPAddress: Hashable, Sendable {
        let bytes: [UInt8]

        /// An address from its text, which must be exactly an address: no zone, port, prefix or
        /// padding, and the strict dotted-quad form for IPv4.
        init?(_ text: some StringProtocol, allowing family: Family = .either) {
            // Only characters an address is written with, so nothing a C string would cut at.
            let allowed = text.utf8.allSatisfy {
                ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66)
                    || ($0 >= 0x41 && $0 <= 0x46) || $0 == 0x2E || $0 == 0x3A
            }
            guard allowed, !text.isEmpty, text.utf8.count <= 45 else { return nil }
            let string = String(text)
            // A dotted quad has no leading zeros, whatever the C library makes of them: 010 is
            // 8 to some parsers and 10 to others.
            let quad = string.split(separator: ":", omittingEmptySubsequences: false).last ?? ""
            if quad.contains(".") {
                let octets = quad.split(separator: ".", omittingEmptySubsequences: false)
                guard !octets.contains(where: { $0.count > 1 && $0.hasPrefix("0") }) else {
                    return nil
                }
            }
            var found: [UInt8]?
            if family != .six, !string.utf8.contains(0x3A) {
                var address = in_addr()
                if inet_pton(AF_INET, string, &address) == 1 {
                    found = withUnsafeBytes(of: &address) { Array($0) }
                }
            } else if family != .four, string.utf8.contains(0x3A) {
                var address = in6_addr()
                if inet_pton(AF_INET6, string, &address) == 1 {
                    found = withUnsafeBytes(of: &address) { Array($0) }
                }
            }
            guard let found else { return nil }
            self.init(normalizing: found)
        }

        private init(normalizing bytes: [UInt8]) {
            if bytes.count == 16, bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF,
                bytes[11] == 0xFF
            {
                self.bytes = Array(bytes[12...])
            } else {
                self.bytes = bytes
            }
        }

        /// Which families an address may be of.
        enum Family { case four, six, either }

        var isIPv4: Bool { bytes.count == 4 }

        /// The address as `inet_ntop` writes it: lowercase, and IPv6 compressed.
        var text: String {
            var buffer = [CChar](repeating: 0, count: 64)
            let family = isIPv4 ? AF_INET : AF_INET6
            let written = bytes.withUnsafeBytes { inet_ntop(family, $0.baseAddress, &buffer, 64) }
            guard written != nil else { return "" }
            return String(
                decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }

        /// The address of a socket's peer as NIO writes it: an IPv6 zone is dropped.
        init?(peer text: String) {
            let bare = text.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init)
            guard let bare, let address = IPAddress(bare) else { return nil }
            self = address
        }
    }

    /// The reverse proxies a server trusts: addresses and ranges, as `trustedProxies` names them.
    struct TrustedProxies: Sendable {
        /// Why an entry was refused.
        struct Invalid: Error, CustomStringConvertible {
            let entry: String
            let reason: String
            var description: String { "trustedProxies entry \"\(entry)\" \(reason)" }
        }

        private struct Range: Sendable {
            let base: [UInt8]
            let prefix: Int
        }

        private let ranges: [Range]

        /// No proxies: nothing is trusted.
        init() {
            ranges = []
        }

        /// Parses the entries, each an address or `address/prefix`; throws on one that isn't, and
        /// on a range with a prefix of 0, which would trust every client.
        init(_ entries: [String]) throws {
            var ranges: [Range] = []
            for entry in entries {
                let parts = entry.split(
                    separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
                guard let address = IPAddress(parts[0]) else {
                    throw Invalid(entry: entry, reason: "isn't an IP address or a range")
                }
                var bytes = address.bytes
                var prefix = bytes.count * 8
                if parts.count == 2 {
                    let digits = parts[1]
                    guard !digits.isEmpty, digits.count <= 3,
                        digits.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
                        let length = Int(digits), length <= bytes.count * 8
                    else {
                        throw Invalid(entry: entry, reason: "has a prefix length that isn't valid")
                    }
                    guard length > 0 else {
                        throw Invalid(entry: entry, reason: "would trust every address")
                    }
                    prefix = length
                    bytes = Self.masked(bytes, prefix: prefix)
                }
                ranges.append(Range(base: bytes, prefix: prefix))
            }
            self.ranges = ranges
        }

        private static func masked(_ bytes: [UInt8], prefix: Int) -> [UInt8] {
            var result = bytes
            for index in result.indices {
                let bits = min(8, max(0, prefix - index * 8))
                result[index] &= bits == 0 ? 0 : UInt8(truncatingIfNeeded: 0xFF << (8 - bits))
            }
            return result
        }

        /// Whether the address is one of the proxies.
        func contains(_ address: IPAddress) -> Bool {
            ranges.contains { range in
                range.base.count == address.bytes.count
                    && Self.masked(address.bytes, prefix: range.prefix) == range.base
            }
        }

        var isEmpty: Bool { ranges.isEmpty }
    }

    /// Works out the client's address from the connection and, from a trusted proxy, one header.
    enum ClientAddress {
        /// How many entries of a chain the walk takes, from the right.
        static let deepest = 32
        /// The longest entry that is read; a longer one is unusable.
        static let longestEntry = 80

        /// What the server learned of a connection's address.
        struct Resolution: Equatable, Sendable {
            /// The client's address, or `nil` if the connection has none.
            var address: String?
            /// The connection's own address.
            var peer: String?
            /// Whether the connection was a trusted proxy's, and the header it sent had an entry
            /// that couldn't be used, so the address is the last one a trusted proxy vouched for.
            var isMalformed = false
        }

        /// The client's address for a connection from `peer`, with the request's headers.
        ///
        /// With no trusted proxies, or when the peer isn't one, the answer is the peer, and the
        /// forwarding headers are ignored. When it is, the one named header is walked from its
        /// right: each entry is what the proxy before it says it received the connection from, and
        /// the first one that isn't a trusted proxy is the client. An entry that can't be used
        /// stops the walk at the last address a trusted proxy vouched for.
        static func resolve(
            peer: String?, headers: [(name: String, value: String)], trusted: TrustedProxies,
            header: SparServer.ForwardedHeader
        ) -> Resolution {
            guard let peer, let peerAddress = IPAddress(peer: peer) else {
                return Resolution(address: nil, peer: nil)
            }
            let peerText = peerAddress.text
            guard trusted.contains(peerAddress) else {
                return Resolution(address: peerText, peer: peerText)
            }
            let lines = headers.filter {
                $0.name.caseInsensitiveCompare(header.name) == .orderedSame
            }.map(\.value)
            guard !lines.isEmpty else { return Resolution(address: peerText, peer: peerText) }
            let chain: [IPAddress?]
            switch header {
            case .xForwardedFor: chain = forwardedFor(lines)
            case .forwarded: chain = forwarded(lines)
            }
            var verified = peerAddress
            var index = chain.count - 1
            var steps = 0
            while index >= 0 {
                guard steps < deepest, let entry = chain[index] else {
                    return Resolution(address: verified.text, peer: peerText, isMalformed: true)
                }
                verified = entry
                if !trusted.contains(entry) { break }
                index -= 1
                steps += 1
            }
            return Resolution(address: verified.text, peer: peerText)
        }

        // MARK: X-Forwarded-For

        /// The entries of every line, joined in order as one list; `nil` for one that isn't an
        /// address.
        static func forwardedFor(_ lines: [String]) -> [IPAddress?] {
            lines.joined(separator: ",")
                .split(separator: ",", omittingEmptySubsequences: false)
                .suffix(deepest + 1)
                .map { forwardedForEntry($0) }
        }

        /// An address, `a.b.c.d:port`, a bare IPv6 address, or `[v6]` with an optional port.
        static func forwardedForEntry(_ entry: Substring) -> IPAddress? {
            let trimmed = entry.trimmingCharacters(in: Self.blank)
            guard !trimmed.isEmpty, trimmed.utf8.count <= longestEntry else { return nil }
            return node(Substring(trimmed), bareIPv6: true)
        }

        private static let blank = CharacterSet(charactersIn: " \t")

        /// An address, with an optional port that is checked and dropped.
        private static func node(_ text: Substring, bareIPv6: Bool) -> IPAddress? {
            if text.hasPrefix("[") {
                guard let close = text.firstIndex(of: "]") else { return nil }
                let inside = text[text.index(after: text.startIndex)..<close]
                let rest = text[text.index(after: close)...]
                guard let address = IPAddress(inside, allowing: .six),
                    rest.isEmpty || isPort(rest)
                else { return nil }
                return address
            }
            let colons = text.utf8.filter { $0 == 0x3A }.count
            switch colons {
            case 0:
                return IPAddress(text, allowing: .four)
            case 1:
                guard let colon = text.firstIndex(of: ":"),
                    isPort(text[colon...])
                else { return nil }
                return IPAddress(text[..<colon], allowing: .four)
            default:
                return bareIPv6 ? IPAddress(text, allowing: .six) : nil
            }
        }

        /// `:` and one to five digits, at most 65535.
        private static func isPort(_ text: Substring) -> Bool {
            guard text.hasPrefix(":") else { return false }
            let digits = text.dropFirst()
            return (1...5).contains(digits.utf8.count)
                && digits.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
                && (Int(digits) ?? 65536) <= 65535
        }

        // MARK: Forwarded

        /// The `for` node of each element of every line (RFC 7239), joined in order; `nil` for an
        /// element that has no usable one.
        static func forwarded(_ lines: [String]) -> [IPAddress?] {
            var elements: [[(name: String, value: String)]] = []
            var pairs: [(name: String, value: String)] = []
            var current = ""
            var inQuotes = false
            var escaped = false
            var broken = false

            func finishPair() {
                let part = current.trimmingCharacters(in: blank)
                current = ""
                guard !part.isEmpty else {
                    pairs.append((name: "", value: ""))
                    return
                }
                guard let equals = part.firstIndex(of: "=") else {
                    pairs.append((name: "", value: ""))
                    return
                }
                let name = part[..<equals].trimmingCharacters(in: blank).lowercased()
                let value = part[part.index(after: equals)...].trimmingCharacters(in: blank)
                pairs.append((name: name, value: value))
            }

            for character in lines.joined(separator: ",") {
                if inQuotes {
                    current.append(character)
                    if escaped {
                        escaped = false
                    } else if character == "\\" {
                        escaped = true
                    } else if character == "\"" {
                        inQuotes = false
                    }
                    continue
                }
                switch character {
                case "\"":
                    inQuotes = true
                    current.append(character)
                case ";":
                    finishPair()
                case ",":
                    finishPair()
                    elements.append(pairs)
                    pairs = []
                default:
                    current.append(character)
                }
            }
            if inQuotes { broken = true }
            finishPair()
            elements.append(pairs)

            var result = elements.suffix(deepest + 1).map(forwardedElement)
            if broken { result.append(nil) }
            return result
        }

        /// The address of an element's single `for` pair.
        private static func forwardedElement(_ pairs: [(name: String, value: String)]) -> IPAddress?
        {
            let fors = pairs.filter { $0.name == "for" }
            guard fors.count == 1, pairs.allSatisfy({ !$0.name.isEmpty }) else { return nil }
            var value = Substring(fors[0].value)
            if value.hasPrefix("\"") {
                guard value.count >= 2, value.hasSuffix("\"") else { return nil }
                var unescaped = ""
                var escaped = false
                for character in value.dropFirst().dropLast() {
                    if escaped {
                        unescaped.append(character)
                        escaped = false
                    } else if character == "\\" {
                        escaped = true
                    } else {
                        unescaped.append(character)
                    }
                }
                guard !escaped else { return nil }
                value = Substring(unescaped)
                return forwardedNode(value)
            }
            return forwardedNode(value)
        }

        /// A node: an IPv4 address, or a bracketed IPv6 one, with an optional port. `unknown` and
        /// obfuscated identifiers aren't addresses.
        private static func forwardedNode(_ value: Substring) -> IPAddress? {
            guard !value.isEmpty, value.utf8.count <= longestEntry else { return nil }
            if !value.hasPrefix("[") && value.utf8.contains(0x3A)
                && value.utf8.filter({ $0 == 0x3A }).count > 1
            {
                return nil
            }
            return node(value, bareIPv6: false)
        }
    }

    extension SparServer.ForwardedHeader {
        /// The header's name.
        var name: String {
            switch self {
            case .xForwardedFor: "X-Forwarded-For"
            case .forwarded: "Forwarded"
            }
        }
    }
#endif
