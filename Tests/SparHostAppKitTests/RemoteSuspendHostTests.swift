#if os(macOS)
    import AppKit
    import Foundation
    import SparNative
    import Testing
    import WebKit

    @testable import SparHostAppKit

    extension RemoteWindowGroupTests {
        /// The text of the page the suspended window shows in its frame, or empty without one.
        func frameText(of webView: WKWebView) async -> String {
            let text =
                try? await webView.callAsyncJavaScript(
                    """
                    const frame = document.querySelector('iframe.spar-suspended');
                    return frame && frame.contentDocument ? frame.contentDocument.body.innerText : '';
                    """, arguments: [:], in: nil, contentWorld: .page) as? String
            return text ?? ""
        }

        func waitForFrameText(_ text: String, in webView: WKWebView) async throws {
            for _ in 0..<600 {
                if await frameText(of: webView).contains(text) { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            let said = await frameText(of: webView)
            Issue.record("timed out waiting for \"\(text)\" in the lock page; it says: \(said)")
        }

        @Test func aLockedWindowShowsTheLockPageInAFrameAndComesBackWhenItResumes() async throws {
            let port = freePort()
            try await startServer(port: port, arguments: ["--open", "--lock"])
            let remote = try remote(port: port)
            remote.openInitialWindow()
            try await waitForText("Count 0", in: remote)
            let webView = try remote.webView
            try await click("Count 0", in: webView)
            try await waitForText("Count 1", in: remote)

            try await click("Lock", in: webView)
            try await waitForFrameText("The fixture is locked", in: webView)
            // The app is gone from the window; the lock page is in a frame of the same window.
            #expect(!(await text(of: webView)).contains("Count 1"))
            // The desktop bridge is the top frame's, which the lock page reaches through its
            // parent.
            try await waitForFrameText("Hand-off available", in: webView)

            _ = try await webView.callAsyncJavaScript(
                "document.querySelector('iframe.spar-suspended').contentDocument"
                    + ".getElementById('unlock').click();",
                arguments: [:], in: nil, contentWorld: .page)
            try await waitForText("Count 1", in: remote)
            try await waitForText("Suspended no", in: remote)
            #expect(await frameText(of: webView).isEmpty)
        }
    }
#endif
