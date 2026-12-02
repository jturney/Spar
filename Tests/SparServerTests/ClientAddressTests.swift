#if !os(WASI) && !os(Windows)
    import Foundation
    import Testing

    @testable import SparServer

    /// How a client's address is worked out from the connection and a trusted proxy's header.
    @Suite struct ClientAddressTests {
        private let attacker = "198.51.100.1"

        private func resolve(
            peer: String? = "127.0.0.1", trusting: [String] = ["127.0.0.1", "::1"],
            header: SparServer.ForwardedHeader = .xForwardedFor,
            _ lines: [(String, String)] = []
        ) throws -> ClientAddress.Resolution {
            ClientAddress.resolve(
                peer: peer, headers: lines.map { (name: $0.0, value: $0.1) },
                trusted: try TrustedProxies(trusting), header: header)
        }

        private func forwardedFor(
            _ value: String, peer: String = "127.0.0.1", trusting: [String] = ["127.0.0.1"]
        ) throws -> String? {
            try resolve(peer: peer, trusting: trusting, [("X-Forwarded-For", value)]).address
        }

        // MARK: The peer

        @Test func withoutTrustedProxiesTheAddressIsThePeersWhateverTheHeaders() throws {
            let result = try resolve(
                trusting: [],
                [("X-Forwarded-For", "203.0.113.7"), ("Forwarded", "for=203.0.113.8")])
            #expect(result == .init(address: "127.0.0.1", peer: "127.0.0.1"))
        }

        @Test func anUntrustedPeerIsTheClientWhateverItSends() throws {
            let result = try resolve(
                peer: "192.0.2.50", trusting: ["10.0.0.0/8"],
                [("X-Forwarded-For", "203.0.113.7"), ("Forwarded", "for=203.0.113.8")])
            #expect(result.address == "192.0.2.50")
            #expect(result.peer == "192.0.2.50")
            #expect(!result.isMalformed)
        }

        @Test func aTrustedPeerWithoutTheHeaderIsItsOwnAddress() throws {
            let result = try resolve([])
            #expect(result.address == "127.0.0.1")
            #expect(!result.isMalformed)
            let other = try resolve([("Forwarded", "for=203.0.113.8")])
            #expect(other.address == "127.0.0.1")
        }

        @Test func aPeerInARangeIsTrusted() throws {
            #expect(
                try forwardedFor("203.0.113.7", peer: "10.20.30.40", trusting: ["10.0.0.0/8"])
                    == "203.0.113.7")
            #expect(
                try forwardedFor("203.0.113.7", peer: "11.0.0.1", trusting: ["10.0.0.0/8"])
                    == "11.0.0.1")
            #expect(
                try forwardedFor("203.0.113.7", peer: "fd00::5", trusting: ["fd00::/8"])
                    == "203.0.113.7")
            #expect(
                try forwardedFor("203.0.113.7", peer: "fe80::5", trusting: ["fd00::/8"])
                    == "fe80::5")
            // A range with host bits set still covers its network.
            #expect(
                try forwardedFor("203.0.113.7", peer: "192.168.1.9", trusting: ["192.168.1.77/24"])
                    == "203.0.113.7")
        }

        @Test func anIPv4MappedPeerMatchesAnIPv4EntryAndIsWrittenAsIPv4() throws {
            #expect(
                try forwardedFor("203.0.113.7", peer: "::ffff:127.0.0.1", trusting: ["127.0.0.1"])
                    == "203.0.113.7")
            let result = try resolve(
                peer: "::FFFF:192.0.2.9", trusting: [], [])
            #expect(result.address == "192.0.2.9")
            #expect(result.peer == "192.0.2.9")
        }

        @Test func aZoneOnThePeerIsDropped() throws {
            let result = try resolve(peer: "fe80::1%en0", trusting: [])
            #expect(result.address == "fe80::1")
        }

        @Test func aConnectionWithoutAnIPAddressHasNone() throws {
            let result = try resolve(peer: nil, [("X-Forwarded-For", "203.0.113.7")])
            #expect(result == .init(address: nil, peer: nil))
            #expect(try resolve(peer: "not an address").address == nil)
        }

        @Test func addressesAreWrittenInTheirCanonicalForm() throws {
            #expect(
                try forwardedFor("2001:0DB8:0:0:0:0:0:7") == "2001:db8::7")
            #expect(try forwardedFor("[2001:DB8::7]") == "2001:db8::7")
            #expect(try resolve(peer: "2001:DB8::0:1", trusting: []).address == "2001:db8::1")
        }

        // MARK: X-Forwarded-For

        @Test func theNearestUntrustedAddressIsTheClient() throws {
            #expect(try forwardedFor("203.0.113.7") == "203.0.113.7")
            #expect(try forwardedFor("203.0.113.7, 127.0.0.1") == "203.0.113.7")
            #expect(
                try forwardedFor("203.0.113.7, 10.0.0.2", trusting: ["127.0.0.1", "10.0.0.0/8"])
                    == "203.0.113.7")
            // Every hop trusted: the leftmost is the client.
            #expect(
                try forwardedFor("10.0.0.3, 10.0.0.2", trusting: ["127.0.0.1", "10.0.0.0/8"])
                    == "10.0.0.3")
        }

        @Test func theLeftOfTheChainIsNeverReadPastAnUntrustedAddress() throws {
            #expect(try forwardedFor("\(attacker), 203.0.113.7") == "203.0.113.7")
            #expect(
                try forwardedFor(
                    "\(attacker), 203.0.113.7, 10.0.0.2",
                    trusting: ["127.0.0.1", "10.0.0.0/8"]) == "203.0.113.7")
            // A spoofed trusted address on the left changes nothing either.
            #expect(try forwardedFor("203.0.113.7, \(attacker)") == attacker)
            #expect(try forwardedFor("127.0.0.1, 203.0.113.7") == "203.0.113.7")
        }

        @Test func portsBracketsAndMappedAddressesAreNormalized() throws {
            #expect(try forwardedFor("203.0.113.7:4711") == "203.0.113.7")
            #expect(try forwardedFor("[2001:db8::7]:5000") == "2001:db8::7")
            #expect(try forwardedFor("[2001:db8::7]") == "2001:db8::7")
            #expect(try forwardedFor("2001:db8::7") == "2001:db8::7")
            #expect(try forwardedFor("::ffff:203.0.113.7") == "203.0.113.7")
            #expect(try forwardedFor("[::ffff:203.0.113.7]:80") == "203.0.113.7")
            #expect(try forwardedFor("  203.0.113.7 \t") == "203.0.113.7")
            // A mapped trusted address is trusted as its IPv4 address.
            #expect(try forwardedFor("203.0.113.7, ::ffff:127.0.0.1") == "203.0.113.7")
        }

        @Test func anEntryThatIsNotAnAddressStopsTheWalkAtTheLastVerifiedOne() throws {
            let garbage = [
                "garbage", "unknown", "", ",", " ", "203.0.113.7:99999", "203.0.113.7:0x10",
                "203.0.113.7:abc", "203.0.113.7:", "203.0.113.7%eth0", "203.0.113.7/24",
                "0x7f.1", "1.2.3", "1.2.3.4.5", "256.1.1.1", "01.02.03.04", "[203.0.113.7]",
                "[2001:db8::7", "2001:db8::7]", "[2001:db8::7]x", "[2001:db8::7%eth0]",
                "[::1]:99999", "1.2.3.4\u{0}evil", "1.2.3.4 evil", "\u{1F600}", "example.com",
                "203.0.113.7:4711:1", "::g", ":::", "1:2:3:4:5:6:7:8:9",
            ]
            for value in garbage {
                for header in [value, "\(attacker), \(value)", "203.0.113.7, \(value)"] {
                    let result = try resolve([("X-Forwarded-For", header)])
                    #expect(result.address == "127.0.0.1", "\(header.debugDescription)")
                    #expect(result.isMalformed, "\(header.debugDescription)")
                }
            }
        }

        @Test func aBadEntryAfterATrustedHopKeepsThatHop() throws {
            let result = try resolve(
                trusting: ["127.0.0.1", "10.0.0.0/8"], [("X-Forwarded-For", "garbage, 10.0.0.2")])
            #expect(result.address == "10.0.0.2")
            #expect(result.isMalformed)
        }

        @Test func linesOfTheHeaderAreOneChainInOrder() throws {
            let lines = [
                ("X-Forwarded-For", attacker), ("x-forwarded-for", "203.0.113.7"),
                ("X-FORWARDED-FOR", "10.0.0.2"),
            ]
            let trusting = ["127.0.0.1", "10.0.0.0/8"]
            let split = try resolve(trusting: trusting, lines)
            let joined = try resolve(
                trusting: trusting,
                [("X-Forwarded-For", "\(attacker), 203.0.113.7, 10.0.0.2")])
            #expect(split == joined)
            #expect(split.address == "203.0.113.7")
            // Another header's lines in between don't count.
            let mixed = try resolve(
                trusting: trusting,
                [
                    ("X-Forwarded-For", "203.0.113.7"), ("Via", "1.1 proxy"),
                    ("X-Forwarded-For", "10.0.0.2"),
                ])
            #expect(mixed.address == "203.0.113.7")
        }

        @Test func aClientCantPassTheHeaderThePolicyDoesNotRead() throws {
            let forwarded = [("Forwarded", "for=\(attacker)")]
            #expect(try resolve(header: .xForwardedFor, forwarded).address == "127.0.0.1")
            let xff = [("X-Forwarded-For", attacker)]
            #expect(try resolve(header: .forwarded, xff).address == "127.0.0.1")
            // Both present: only the configured one.
            let both = [("X-Forwarded-For", attacker), ("Forwarded", "for=203.0.113.7")]
            #expect(try resolve(header: .forwarded, both).address == "203.0.113.7")
            #expect(try resolve(header: .xForwardedFor, both).address == attacker)
        }

        @Test func theWalkTakesAtMost32EntriesFromTheRight() throws {
            let trusting = ["127.0.0.1", "10.0.0.0/8"]
            let chain = (1...33).map { "10.0.0.\($0)" }
            let result = try resolve(
                trusting: trusting,
                [("X-Forwarded-For", "203.0.113.7, " + chain.joined(separator: ", "))])
            // The 32nd entry from the right is the last one read; the client past it is not.
            #expect(result.address == "10.0.0.2")
            #expect(result.isMalformed)
            let shorter = try resolve(
                trusting: trusting,
                [("X-Forwarded-For", "203.0.113.7, " + chain.suffix(31).joined(separator: ", "))])
            #expect(shorter.address == "203.0.113.7")
            #expect(!shorter.isMalformed)
        }

        @Test func anEntryOver80BytesIsUnusable() throws {
            let long = String(repeating: "0", count: 70) + "1.2.3.4"
            #expect(try forwardedFor(long) == "127.0.0.1")
            #expect(
                try forwardedFor("203.0.113.7, \(String(repeating: " ", count: 100))")
                    == "127.0.0.1")
        }

        @Test func hostileSizesAreAnsweredQuickly() throws {
            let huge = String(repeating: "1.1.1.1, ", count: 50_000) + "203.0.113.7"
            #expect(try forwardedFor(huge) == "203.0.113.7")
            let manyLines = (0..<5000).map { _ in ("X-Forwarded-For", "10.0.0.9") }
            let result = try resolve(trusting: ["127.0.0.1", "10.0.0.0/8"], manyLines)
            #expect(result.address == "10.0.0.9")
            let noise = String(repeating: "\"", count: 100_000)
            #expect(try resolve(header: .forwarded, [("Forwarded", noise)]).address == "127.0.0.1")
            let commas = String(repeating: ",", count: 100_000)
            #expect(try forwardedFor(commas) == "127.0.0.1")
            #expect(
                try resolve([("X-Forwarded-For", String(repeating: "9", count: 200_000))]).address
                    == "127.0.0.1")
        }

        // MARK: Forwarded

        private func forwarded(_ value: String, trusting: [String] = ["127.0.0.1"]) throws
            -> ClientAddress.Resolution
        {
            try resolve(trusting: trusting, header: .forwarded, [("Forwarded", value)])
        }

        @Test func forwardedIsReadThroughItsForParameters() throws {
            #expect(try forwarded("for=203.0.113.7").address == "203.0.113.7")
            #expect(
                try forwarded("FOR=203.0.113.7;Proto=https;by=203.0.113.43").address
                    == "203.0.113.7")
            #expect(try forwarded("proto=https;for=203.0.113.7").address == "203.0.113.7")
            #expect(try forwarded("for=\"203.0.113.7:4711\"").address == "203.0.113.7")
            #expect(try forwarded("for=203.0.113.7:4711").address == "203.0.113.7")
            #expect(
                try forwarded("for=\"[2001:db8:cafe::17]:4711\"").address == "2001:db8:cafe::17")
            #expect(try forwarded("for=\"[2001:DB8::7]\"").address == "2001:db8::7")
            #expect(
                try forwarded("for=203.0.113.7;proto=https, for=\"[2001:db8::7]:4711\"")
                    .address == "2001:db8::7")
            #expect(
                try forwarded(
                    "for=203.0.113.7, for=127.0.0.1", trusting: ["127.0.0.1"]
                ).address
                    == "203.0.113.7")
        }

        @Test func forwardedIsWalkedFromTheRightAndLinesAreOneChain() throws {
            #expect(try forwarded("for=\(attacker), for=203.0.113.7").address == "203.0.113.7")
            let result = try resolve(
                trusting: ["127.0.0.1", "10.0.0.0/8"], header: .forwarded,
                [("Forwarded", "for=\(attacker)"), ("Forwarded", "for=203.0.113.7, for=10.0.0.2")])
            #expect(result.address == "203.0.113.7")
        }

        @Test func quotedValuesMayHoldCommasAndSemicolons() throws {
            // The comma and semicolon are in a quoted string, so there is one element, with
            // an address that isn't one: unusable.
            let hidden = try forwarded("for=\"203.0.113.7,for=\(attacker);x\"")
            #expect(hidden.address == "127.0.0.1")
            #expect(hidden.isMalformed)
            // A quoted pair that hides a comma doesn't split the element before the address.
            let other = try forwarded("by=\"a,b;c\";for=203.0.113.7")
            #expect(other.address == "203.0.113.7")
            // A backslash escapes a quote inside a quoted string.
            let escaped = try forwarded("by=\"a\\\",for=\(attacker)\";for=203.0.113.7")
            #expect(escaped.address == "203.0.113.7")
        }

        @Test func forwardedEntriesThatAreNotAddressesAreUnusable() throws {
            let bad = [
                "for=_hidden", "for=unknown", "proto=https", "for=", "for=\"\"",
                "for=203.0.113.7;for=\(attacker)",
                "for=2001:db8::7", "for=\"2001:db8::7\"", "for=\"[2001:db8::7]:_port\"",
                "for=203.0.113.7:_port", "for=\"203.0.113.7", "for=203.0.113.7\"", "for", "=",
                "for=203.0.113.7;", ";for=203.0.113.7", "for=203.0.113.7;;proto=https",
                "for=\"unterminated", "\"", "for=1.2.3", "for=example.com",
            ]
            for value in bad {
                for header in [value, "for=\(attacker), \(value)"] {
                    let result = try forwarded(header)
                    #expect(result.address == "127.0.0.1", "\(header)")
                    #expect(result.isMalformed, "\(header)")
                }
            }
        }

        // MARK: Configuration

        @Test func trustedProxiesAreAddressesAndRanges() throws {
            let proxies = try TrustedProxies([
                "127.0.0.1", "::1", "10.0.0.0/8", "fd00::/8", "192.0.2.0/24",
            ])
            func trusted(_ text: String) -> Bool {
                IPAddress(text).map(proxies.contains) ?? false
            }
            #expect(trusted("127.0.0.1"))
            #expect(!trusted("127.0.0.2"))
            #expect(trusted("::1"))
            #expect(trusted("10.255.255.255"))
            #expect(!trusted("11.0.0.0"))
            #expect(trusted("fdff::1"))
            #expect(!trusted("fe00::1"))
            #expect(trusted("192.0.2.200"))
            #expect(!trusted("192.0.3.1"))
            #expect(trusted("::ffff:10.1.2.3"))
            #expect(TrustedProxies().isEmpty)
            #expect(!TrustedProxies().contains(IPAddress("127.0.0.1")!))
            let host = try TrustedProxies(["10.0.0.1/32"])
            #expect(host.contains(IPAddress("10.0.0.1")!))
            #expect(!host.contains(IPAddress("10.0.0.2")!))
        }

        @Test func anEntryThatIsNotAnAddressOrRangeIsRefused() {
            for entry in [
                "", "localhost", "10.0.0.0/", "/8", "10.0.0.0/33", "::/129", "10.0.0.0/-1",
                "10.0.0.0/8/8", "10.0.0.0/x", "1.2.3", "10.0.0.1:80", "[::1]", "::1%lo",
                "0x7f.0.0.1", " 127.0.0.1", "10.0.0.0/ 8", "10.0.0.0/0008",
            ] {
                #expect(throws: TrustedProxies.Invalid.self, "\(entry.debugDescription)") {
                    _ = try TrustedProxies([entry])
                }
            }
        }

        @Test func aRangeThatCoversEveryAddressIsRefused() {
            for entry in ["0.0.0.0/0", "::/0", "10.0.0.0/0", "127.0.0.1/0"] {
                #expect(throws: TrustedProxies.Invalid.self, "\(entry)") {
                    _ = try TrustedProxies([entry])
                }
            }
        }

        @Test func aRequestsPeerIsItsRemoteAddressUnlessGiven() {
            let request = ServerRequest(uri: "/session", headers: [], remoteAddress: "1.2.3.4")
            #expect(request.peerAddress == "1.2.3.4")
            let proxied = ServerRequest(
                uri: "/session", headers: [], remoteAddress: "1.2.3.4", peerAddress: "127.0.0.1")
            #expect(proxied.remoteAddress == "1.2.3.4")
            #expect(proxied.peerAddress == "127.0.0.1")
            #expect(
                ServerRequest(uri: "/session", headers: [], remoteAddress: nil).peerAddress == nil)
        }

        @Test func theRegistryResolvesWithItsConfiguration() throws {
            let registry = SessionRegistry(
                launcher: SessionLauncher(
                    executable: URL(fileURLWithPath: "/bin/false"), arguments: []),
                configuration: .init(
                    trustedProxies: ["127.0.0.1"], forwardedHeader: .forwarded),
                replayLimit: 1 << 20)
            let result = registry.resolveAddress(
                peer: "127.0.0.1",
                headers: [("Forwarded", "for=203.0.113.7"), ("X-Forwarded-For", attacker)])
            #expect(result.address == "203.0.113.7")
            #expect(result.peer == "127.0.0.1")
        }

        @Test func theDefaultsTrustNothingAndReadXForwardedFor() {
            let configuration = SparServer.Configuration()
            #expect(configuration.trustedProxies.isEmpty)
            #expect(configuration.forwardedHeader == .xForwardedFor)
            #expect(SparServer.ForwardedHeader.xForwardedFor.name == "X-Forwarded-For")
            #expect(SparServer.ForwardedHeader.forwarded.name == "Forwarded")
        }
    }
#endif
