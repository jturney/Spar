#if !os(WASI) && !os(Windows)
    import Foundation
    import SparCore
    import SparHeadless
    import SparRuntime
    import Testing

    @testable import SparServer

    /// What a server keeps of a session for a client that comes back holds no secret: the frames
    /// of an app with a secure field, kept in the same log the server uses.
    @MainActor
    @Suite struct SecureFieldReplayTests {
        private struct SignIn: View {
            @State private var password = ""

            var body: some View {
                VStack {
                    SecureField("Password", text: $password)
                    Button("Clear") { password = "" }
                    Text(password.isEmpty ? "empty" : "typed \(password.count)")
                }
            }
        }

        @Test func theReplayLogOfASessionWithATypedPasswordHoldsNoPassword() {
            let secret = "replay-CANARY-90417"
            let scheduler = ManualFrameScheduler()
            var log = ReplayLog(byteLimit: 8 << 20)
            var tree = HeadlessTree()
            let connection = RendererConnection(
                scheduler: scheduler, diagnostics: .development, logRenders: true,
                send: { bytes in
                    log.append(.binary(bytes))
                    try? tree.apply(bytes)
                },
                report: { _, _ in },
                mount: { runtime in runtime.mount(SignIn()) })
            connection.receive(#"{"t":"hello","protocol":[2,5]}"#)
            let field = tree.descendants().first { $0.kind == "input" }
            guard let handler = field?.listeners["input"]?.rawValue else {
                Issue.record("the field listens for input")
                return
            }
            // The user types the password a character at a time, as the page reports it.
            for count in 1...secret.count {
                let typed = String(secret.prefix(count))
                connection.receive(
                    #"{"t":"event","h":\#(handler),"kind":"input","value":"\#(typed)","seq":\#(count)}"#
                )
                scheduler.runPendingFrames()
            }
            #expect(log.sent > 1, "the session sent its first frame and the update")
            let replayed = log.messages(after: 0) ?? []
            #expect(!replayed.isEmpty)
            for message in replayed {
                guard case .binary(let bytes) = message else { continue }
                let text = String(decoding: bytes, as: UTF8.self)
                #expect(!text.contains(secret))
                #expect(!text.contains(String(secret.prefix(6))))
            }
        }
    }
#endif
