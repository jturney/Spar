import Foundation
import SparCore
import SparHeadless
import SparProtocol
import SparRuntime
import Testing

/// The zone of the person viewing the app: what the page reports in `hello` and in a `timeZone`
/// message becomes `@Environment(\.timeZone)`, and a page that reports nothing usable gets UTC.
@MainActor
@Suite struct ViewerTimeZoneTests {
    /// What a view shows for UTC: Apple's Foundation names the zone with no offset "GMT".
    static var utcShown: String { "zone: \(ViewerTimeZone.utc.identifier)" }

    @Test func utcIsTheZoneWithNoOffset() {
        #expect(ViewerTimeZone.utc.secondsFromGMT() == 0)
        #expect(["UTC", "GMT"].contains(ViewerTimeZone.utc.identifier))
    }

    struct Clock: View {
        @Environment(\.timeZone) private var zone

        var body: some View {
            Text("zone: \(zone.identifier)")
        }
    }

    struct Overridden: View {
        var body: some View {
            VStack {
                Clock()
                Clock().environment(\.timeZone, TimeZone(identifier: "Asia/Tokyo") ?? .current)
            }
        }
    }

    /// A connection whose frames go to a headless tree.
    @MainActor
    final class Harness {
        var tree = HeadlessTree()
        let scheduler = ManualFrameScheduler()
        var connection: RendererConnection!
        var told: [TimeZone] = []

        init(overridden: Bool = false) {
            connection = RendererConnection(
                scheduler: scheduler,
                send: { [unowned self] bytes in
                    do { try self.tree.apply(bytes) } catch { Issue.record("\(error)") }
                },
                report: { _, _ in },
                mount: { runtime in
                    if overridden {
                        runtime.mount(Overridden())
                    } else {
                        runtime.mount(Clock())
                    }
                })
            connection.onTimeZone = { [unowned self] zone in told.append(zone) }
        }

        func hello(_ fields: String = "") {
            connection.receive(#"{"t":"hello","protocol":[2,8]\#(fields)}"#)
        }

        var shown: String { tree.textContent(of: .root) }
    }

    @Test func aViewSeesTheZoneInHello() {
        let harness = Harness()
        harness.hello(#","timeZone":"Europe/Paris""#)
        #expect(harness.shown == "zone: Europe/Paris")
    }

    @Test func aViewIsUpdatedWhenThePageReportsAnotherZone() {
        let harness = Harness()
        harness.hello(#","timeZone":"Europe/Paris""#)
        harness.connection.receive(#"{"t":"timeZone","timeZone":"Asia/Tokyo"}"#)
        harness.scheduler.runPendingFrames()
        #expect(harness.shown == "zone: Asia/Tokyo")
        harness.connection.receive(#"{"t":"timeZone","timeZone":"America/New_York"}"#)
        harness.scheduler.runPendingFrames()
        #expect(harness.shown == "zone: America/New_York")
    }

    @Test func aReconnectsHelloCarriesTheZoneAgain() {
        let harness = Harness()
        harness.hello(#","timeZone":"Europe/Paris""#)
        harness.hello(#","timeZone":"Asia/Tokyo""#)
        harness.scheduler.runPendingFrames()
        #expect(harness.shown == "zone: Asia/Tokyo")
    }

    @Test func aSubtreeThatSetsItsOwnZoneKeepsIt() {
        let harness = Harness(overridden: true)
        harness.hello(#","timeZone":"Europe/Paris""#)
        #expect(harness.shown == "zone: Europe/Pariszone: Asia/Tokyo")
        harness.connection.receive(#"{"t":"timeZone","timeZone":"America/New_York"}"#)
        harness.scheduler.runPendingFrames()
        #expect(harness.shown == "zone: America/New_Yorkzone: Asia/Tokyo")
    }

    @Test func aZoneThatIsMissingOrUnusableIsUTC() {
        let tooLong = String(repeating: "A", count: 65)
        let rejected = [
            "",  // missing
            #","timeZone":"""#, #","timeZone":"Not/AZone""#, #","timeZone":"America/New_York\n""#,
            #","timeZone":"<script>alert(1)</script>""#, #","timeZone":"../../etc/localtime""#,
            #","timeZone":"Europe/Zürich""#, #","timeZone":"\#(tooLong)""#, #","timeZone":5"#,
            #","timeZone":null"#, #","timeZone":["Europe/Paris"]"#, #","timeZone":{"id":"UTC"}"#,
        ]
        for fields in rejected {
            let harness = Harness()
            harness.hello(fields)
            #expect(harness.shown == Self.utcShown, "hello \(fields)")
            #expect(
                harness.told.map(\.identifier) == [ViewerTimeZone.utc.identifier], "hello \(fields)"
            )
        }
    }

    @Test func aMalformedReportLaterTurnsTheZoneToUTCAndTheConnectionCarriesOn() {
        let harness = Harness()
        harness.hello(#","timeZone":"Europe/Paris""#)
        for report in [
            #"{"t":"timeZone","timeZone":"Not/AZone"}"#, #"{"t":"timeZone","timeZone":7}"#,
            #"{"t":"timeZone"}"#,
        ] {
            harness.connection.receive(#"{"t":"timeZone","timeZone":"Asia/Tokyo"}"#)
            harness.scheduler.runPendingFrames()
            #expect(harness.shown == "zone: Asia/Tokyo")
            harness.connection.receive(report)
            harness.scheduler.runPendingFrames()
            #expect(harness.shown == Self.utcShown, "\(report)")
        }
        #expect(harness.connection.runtime != nil)
    }

    @Test func aReportBeforeHelloChangesNothing() {
        let harness = Harness()
        harness.connection.receive(#"{"t":"timeZone","timeZone":"Asia/Tokyo"}"#)
        #expect(harness.connection.runtime == nil)
        #expect(harness.told.isEmpty)
        harness.hello(#","timeZone":"Europe/Paris""#)
        #expect(harness.shown == "zone: Europe/Paris")
    }

    @Test func theHostIsToldOfEveryZoneThePageReports() {
        let harness = Harness()
        harness.hello(#","timeZone":"Europe/Paris""#)
        harness.connection.receive(#"{"t":"timeZone","timeZone":"Asia/Tokyo"}"#)
        #expect(harness.told.map(\.identifier) == ["Europe/Paris", "Asia/Tokyo"])
    }

    @Test func theNameIsCheckedBeforeItIsUsed() {
        #expect(ViewerTimeZone.resolve("Europe/Paris").identifier == "Europe/Paris")
        #expect(ViewerTimeZone.resolve("Etc/GMT+5").identifier == "Etc/GMT+5")
        #expect(
            ViewerTimeZone.resolve("America/Argentina/Buenos_Aires").identifier.hasSuffix(
                "Buenos_Aires"))
        #expect(ViewerTimeZone.resolve(nil).identifier == ViewerTimeZone.utc.identifier)
        #expect(ViewerTimeZone.resolve("").identifier == ViewerTimeZone.utc.identifier)
        #expect(
            ViewerTimeZone.resolve(String(repeating: "a", count: 65)).identifier
                == ViewerTimeZone.utc.identifier)
        #expect(ViewerTimeZone.resolve("<b>x</b>").identifier == ViewerTimeZone.utc.identifier)
        #expect(
            ViewerTimeZone.resolve("Europe/Paris\u{0}").identifier == ViewerTimeZone.utc.identifier)
        #expect(!ViewerTimeZone.isPlausibleName("Europe/Zürich"))
        #expect(ViewerTimeZone.isPlausibleName("UTC"))
    }

    @Test func beforeAnyHelloAHostSeesTheCurrentZone() throws {
        let host = HeadlessHost(focusedValues: nil)
        try host.mount(Clock())
        #expect(
            host.tree.textContent(of: .root) == "zone: \(TimeZone.current.identifier)")
    }
}
