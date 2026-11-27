#if !os(WASI)
    import SparCore
    import Testing

    @testable import SparNative

    /// `SPAR_START_LINK` starts a desktop app on a deep link, as a page opened at it in the browser.
    @MainActor
    @Suite struct StartLinkTests {
        private let path = #"[{"station":{"_0":3}}]"#

        /// The path the page reads from the URL's fragment.
        private func pathThePageReads(_ startLink: String?) throws -> String? {
            let url = try #require(PageServer.pageURL(startLink: startLink)).absoluteString
            let parts = url.split(separator: "#", maxSplits: 1)
            #expect(parts.first == "app://spar/index.html")
            return parts.count == 2 ? NavigationHistory.path(fromFragment: "#" + parts[1]) : nil
        }

        @Test func withoutALinkThePageStartsAtItsRoot() throws {
            #expect(PageServer.pageURL(startLink: nil)?.absoluteString == "app://spar/index.html")
            #expect(try pathThePageReads("") == nil)
        }

        @Test func aFragmentAsTheAddressBarShowsItStartsOnItsPath() throws {
            #expect(try pathThePageReads(NavigationHistory.fragment(for: path)) == path)
        }

        @Test func aBarePathStartsOnItself() throws {
            #expect(try pathThePageReads(path) == path)
            #expect(try pathThePageReads("#" + path) == path)
        }

        @Test func aPathWithAPercentSignIsKept() throws {
            #expect(try pathThePageReads(#"["50% off"]"#) == #"["50% off"]"#)
        }
    }
#endif
