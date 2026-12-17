// URLs the app opens through its page, where the app's Swift runs apart from the user's machine:
// in the browser, and on a server (docs/protocol.md, "Opening a URL"). The page opens the tab,
// or hands the request to the desktop app it's in, and says whether it was opened.

import SparCore
import SparProtocol

/// A runtime's requests to open URLs, answered by its page.
///
/// Each request is a root `call` named `openURL` with an id and the URL, which the page answers
/// with a `sparopen` event on the root whose detail is `{"id":<n>,"opened":<bool>}`. The page
/// decides what may open (`docs/protocol.md`, "Opening a URL"), so this sends every request.
@MainActor
package final class PageURLs {
    /// Sends a call to the page's root.
    private let call: @MainActor (String, [PatchBatchBuilder.Value]) -> Void
    private var nextRequest = 1
    /// Requests waiting for their answers, by id.
    private var waiting: [Int: CheckedContinuation<Bool, Never>] = [:]
    /// Whether the page is gone, so nothing more will be answered.
    private var isFinished = false

    package init(call: @escaping @MainActor (String, [PatchBatchBuilder.Value]) -> Void) {
        self.call = call
    }

    /// The action a view's environment gets.
    package var action: OpenURLAction {
        OpenURLAction(platform: { [weak self] url in
            await self?.open(url.absoluteString) ?? false
        })
    }

    private func open(_ address: String) async -> Bool {
        guard !isFinished else { return false }
        let id = nextRequest
        nextRequest += 1
        return await withCheckedContinuation { continuation in
            waiting[id] = continuation
            call("openURL", [.int(Int64(id)), .string(address)])
        }
    }

    /// An answer from the page: the JSON text of a `sparopen` event. One that isn't valid, or
    /// that answers nothing asked, is ignored.
    package func receive(_ text: String) {
        guard case .object(let answer)? = try? JSONValue(parsing: text),
            case .number(let number)? = answer["id"], let id = Int(exactly: number),
            case .bool(let opened)? = answer["opened"],
            let continuation = waiting.removeValue(forKey: id)
        else { return }
        continuation.resume(returning: opened)
    }

    /// The page or session is gone: every request still waiting is answered as not opened, and
    /// so is any made later, so no call is left waiting for an answer that can't come.
    package func finish() {
        isFinished = true
        let pending = waiting
        waiting = [:]
        for (_, continuation) in pending {
            continuation.resume(returning: false)
        }
    }
}
