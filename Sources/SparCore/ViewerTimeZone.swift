// The time zone of the person looking at the app, as a view reads it.

// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

private struct TimeZoneKey: EnvironmentKey {
    static var defaultValue: TimeZone { .current }
}

extension EnvironmentValues {
    /// The time zone of the person viewing the app, as their page reports it.
    ///
    /// Read it with `@Environment(\.timeZone)` to show times and calendar days where the viewer
    /// is, not where the app runs: on a Spar server, a view's code runs on the server, whose
    /// `TimeZone.current` is the server's. A view that reads it is updated when the viewer's
    /// zone changes; a page notices a change when its window gets the focus and when its tab
    /// becomes visible (see "The viewer's time zone" in `docs/server.md`).
    ///
    /// Before the page has said what its zone is, as in a headless test or a preview, it is
    /// `TimeZone.current`. A page that reports a zone this runtime can't use, or none, as an older
    /// page does, gives UTC, so what an app shows doesn't depend on where it's deployed.
    ///
    /// Setting it with ``View/environment(_:_:)`` changes it for a subtree only.
    public var timeZone: TimeZone {
        get { self[TimeZoneKey.self] }
        set { self[TimeZoneKey.self] = newValue }
    }
}

/// How a page's report of its time zone becomes a `TimeZone`.
package enum ViewerTimeZone {
    /// The zone a page that reports none, or a zone this runtime can't use, gets: UTC, so
    /// output doesn't depend on where the app runs.
    package static var utc: TimeZone {
        TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? .current
    }

    /// The longest zone name taken for one; the longest IANA names are under 40 bytes.
    package static let maxNameLength = 64

    /// The zone a page's report names: `utc` when it is missing, isn't a short name of the
    /// characters IANA names have (ASCII letters, digits, `/`, `_`, `-` and `+`), or isn't a
    /// zone `TimeZone(identifier:)` knows.
    ///
    /// The page's text is checked here and never used again: what follows uses the returned
    /// zone's own identifier.
    package static func resolve(_ name: String?) -> TimeZone {
        guard let name, isPlausibleName(name) else { return utc }
        return TimeZone(identifier: name) ?? utc
    }

    /// Whether `name` is short and made only of the characters an IANA zone name has.
    package static func isPlausibleName(_ name: String) -> Bool {
        let bytes = name.utf8
        guard (1...maxNameLength).contains(bytes.count) else { return false }
        return bytes.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "/"), UInt8(ascii: "_"),
                UInt8(ascii: "-"), UInt8(ascii: "+"):
                return true
            default:
                return false
            }
        }
    }
}
