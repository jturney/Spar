#if !os(WASI) && !os(Windows)
    import Foundation
    import Observation
    import SparApp
    import Testing

    @testable import SparServer

    /// The session's view of its client's time zone. The session's zone is one per process, so
    /// these run one at a time.
    @MainActor @Suite(.serialized) struct SessionTimeZoneTests {
        private let session = ServerSession(
            id: "abc", user: ServerUser(id: "u", name: "U"), client: .browser)

        @Test func theZoneIsTheCurrentOneUntilAPageSays() {
            ServerSession.connection.timeZone = .current
            #expect(session.timeZone == TimeZone.current)
        }

        @Test func everySessionValueReportsTheZoneTheLatestReportNamed() throws {
            let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
            let paris = try #require(TimeZone(identifier: "Europe/Paris"))
            ServerSession.connection.timeZone = tokyo
            #expect(session.timeZone == tokyo)
            let other = ServerSession(id: "other", user: .anonymous, client: .desktop)
            ServerSession.connection.timeZone = paris
            #expect(session.timeZone == paris)
            #expect(other.timeZone == paris)
            ServerSession.connection.timeZone = .current
        }

        @Test func aChangeUpdatesWhatReadIt() throws {
            let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
            let paris = try #require(TimeZone(identifier: "Europe/Paris"))
            ServerSession.connection.timeZone = tokyo
            let fired = Fired()
            withObservationTracking {
                _ = session.timeZone
            } onChange: {
                MainActor.assumeIsolated { fired.count += 1 }
            }
            ServerSession.connection.timeZone = paris
            #expect(fired.count == 1)
            ServerSession.connection.timeZone = .current
        }

        @MainActor private final class Fired {
            var count = 0
        }
    }
#endif
