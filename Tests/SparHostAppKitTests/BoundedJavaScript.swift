#if os(macOS)
    import Foundation
    import WebKit

    /// A script that didn't answer in time: the page's web content process is stalled, or the
    /// web view went away before WebKit called back.
    struct JavaScriptTimeout: Error, CustomStringConvertible {
        let seconds: Double
        let script: String

        var description: String {
            "the page didn't answer a script within \(seconds) s: \(script.prefix(200))"
        }
    }

    /// A script's answer, which WebKit hands over once and the test only reads.
    private struct ScriptAnswer: @unchecked Sendable {
        let value: Any?
    }

    /// Settles a bounded script once, with whichever of its answer or its deadline comes first.
    private final class ScriptGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<ScriptAnswer, any Error>?
        private var deadline: Task<Void, Never>?

        init(_ continuation: CheckedContinuation<ScriptAnswer, any Error>) {
            self.continuation = continuation
        }

        func setDeadline(_ task: Task<Void, Never>) {
            lock.lock()
            defer { lock.unlock() }
            deadline = task
            if continuation == nil {
                task.cancel()
            }
        }

        func finish(_ result: Result<ScriptAnswer, any Error>) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            let deadline = self.deadline
            lock.unlock()
            guard let continuation else { return }
            deadline?.cancel()
            continuation.resume(with: result)
        }
    }

    extension WKWebView {
        /// `callAsyncJavaScript(_:arguments:in:contentWorld:)` with a deadline: a call WebKit
        /// never answers, such as when a busy machine stalls the web content process, fails with
        /// ``JavaScriptTimeout`` naming the script, instead of hanging the test, and with it a
        /// whole run's job, until the job's own limit. A task waiting for an answer WebKit
        /// doesn't give can't be woken by cancellation, so the test's own time limit can't
        /// rescue it either.
        @MainActor
        func callAsyncJavaScriptBounded(
            _ functionBody: String, arguments: [String: Any] = [:], in frame: WKFrameInfo? = nil,
            contentWorld: WKContentWorld, seconds: Double = 30
        ) async throws -> Any? {
            let answer = try await withCheckedThrowingContinuation { continuation in
                let gate = ScriptGate(continuation)
                gate.setDeadline(
                    Task {
                        try? await Task.sleep(for: .seconds(seconds))
                        gate.finish(
                            .failure(JavaScriptTimeout(seconds: seconds, script: functionBody)))
                    })
                callAsyncJavaScript(
                    functionBody, arguments: arguments, in: frame, in: contentWorld
                ) { result in
                    switch result {
                    case .success(let value): gate.finish(.success(ScriptAnswer(value: value)))
                    case .failure(let error): gate.finish(.failure(error))
                    }
                }
            }
            return answer.value
        }
    }
#endif
