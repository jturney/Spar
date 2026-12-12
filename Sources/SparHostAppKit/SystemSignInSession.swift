// Signing a remote window in through `ASWebAuthenticationSession`, which has the user's passkeys,
// password manager and browser sign-ins (docs/desktop.md, "Signing in to a server").

#if os(macOS)
    import AppKit
    import AuthenticationServices
    import Foundation
    import SparNative

    /// The system's authentication session for one sign-in attempt.
    ///
    /// The session captures the callback itself, on a custom scheme only this app is given it
    /// for, so the scheme needs no registration in the app's `Info.plist` and no other app can
    /// receive it. It isn't ephemeral, so the user's own sign-ins and passkeys are available, and
    /// it's presented over the window that asked.
    @MainActor
    final class SystemSignInSession: NSObject, RemoteSignInSession,
        ASWebAuthenticationPresentationContextProviding
    {
        /// Why there's no session to make.
        struct Unavailable: Error, LocalizedError {
            var errorDescription: String? { "The app has no remote windows." }
        }

        let redirectURI: String
        private let scheme: String
        private weak var anchor: NSWindow?
        private var session: ASWebAuthenticationSession?
        private var continuation: CheckedContinuation<RemoteSignInResult, Never>?
        private(set) var result: RemoteSignInResult?

        init(scheme: String, anchor: NSWindow?) {
            self.scheme = scheme
            self.anchor = anchor
            redirectURI = "\(scheme):/signin"
        }

        func run(_ url: URL) async -> RemoteSignInResult {
            let session = ASWebAuthenticationSession(
                url: url, callbackURLScheme: scheme, completionHandler: Self.completion(for: self))
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() {
                finish(.failed("The system couldn't open the sign-in."))
            }
            if let result { return result }
            return await withCheckedContinuation { continuation = $0 }
        }

        func cancel() {
            session?.cancel()
            finish(.cancelled)
        }

        func bringForward() {
            // The system's sheet is already in front of the window it was shown over.
            anchor?.makeKeyAndOrderFront(nil)
        }

        private func finish(_ result: RemoteSignInResult) {
            guard self.result == nil else { return }
            self.result = result
            session = nil
            continuation?.resume(returning: result)
            continuation = nil
        }

        /// The handler the system's session calls when the sign-in ends, on a queue of its own.
        ///
        /// It's made outside the main actor so it isn't isolated to it: a closure formed in a
        /// main-actor method would be, and the runtime's isolation check would fire when the
        /// system called it. It hops to the main actor itself to finish.
        nonisolated static func completion(for session: SystemSignInSession)
            -> @Sendable (URL?, (any Error)?) -> Void
        {
            { [weak session] callback, error in
                let outcome = outcome(callback: callback, error: error)
                Task { @MainActor in session?.finish(outcome) }
            }
        }

        nonisolated private static func outcome(callback: URL?, error: (any Error)?)
            -> RemoteSignInResult
        {
            if let callback { return .callback(callback) }
            let code = (error as NSError?).flatMap {
                error -> ASWebAuthenticationSessionError.Code? in
                error.domain == ASWebAuthenticationSessionError.errorDomain
                    ? ASWebAuthenticationSessionError.Code(rawValue: error.code) : nil
            }
            if code == .canceledLogin { return .cancelled }
            return .failed(error?.localizedDescription ?? "The sign-in didn't finish.")
        }

        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            anchor ?? NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first
                ?? ASPresentationAnchor()
        }
    }
#endif
