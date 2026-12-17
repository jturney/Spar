// Not full Foundation: on Wasm it links FoundationInternationalization and ICU data into every app.
#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

/// Opens a URL in the user's default app for it, from ``EnvironmentValues/openURL``.
///
/// ```swift
/// @Environment(\.openURL) private var openURL
/// ...
/// Button("Help") {
///     Task {
///         if await !openURL(helpAddress) {
///             showAddress = true
///         }
///     }
/// }
/// ```
///
/// Where SwiftUI's `openURL(url)` returns at once and says nothing, this is `async` and says
/// whether the URL was handed over, because a server's answer can't come sooner, and an app that
/// is refused has something to do, such as showing the address as text.
/// `Task { await openURL(url) }` is the migration, and the result is discardable.
///
/// - `http`, `https` and `mailto` URLs open everywhere. On the desktop that is the system's
///   default browser or mail app.
/// - A `file` URL opens only in an app that runs on the user's own machine, and only for a file
///   that exists. Anywhere else it isn't opened: a server's app would name a file on the server's
///   machine, not the user's.
/// - Any other scheme isn't opened, so an app can't be used to start an arbitrary handler.
///
/// In a browser, a page may open a new tab only soon after the user's click, so the call must
/// come from the handler of a click or a key press, and, on a server, soon enough after it that
/// the browser still counts it. A call without that answers `false` rather than trigger the
/// browser's popup blocker.
///
/// An app decides what URLs do itself by setting its own action, as in SwiftUI:
///
/// ```swift
/// NoteView(note: note)
///     .environment(\.openURL, OpenURLAction { url in
///         guard url.scheme == "app" else { return .systemAction }
///         open(noteAt: url)
///         return .handled
///     })
/// ```
///
/// That action runs for a link inside a ``Text`` and for every call of the action below it. Its
/// ``Result/systemAction`` hands the URL on to the platform's own action, as if the app had set
/// none.
public struct OpenURLAction: Sendable {
    /// What an app's own action did with a URL; see ``OpenURLAction/init(handler:)``.
    public struct Result: Sendable {
        package enum Kind: Sendable {
            case handled
            case discarded
            case systemAction(URL?)
        }

        package let kind: Kind

        private init(_ kind: Kind) {
            self.kind = kind
        }

        /// The app opened the URL itself, and nothing more happens.
        public static let handled = Result(.handled)
        /// The app chose not to open the URL, and nothing more happens.
        public static let discarded = Result(.discarded)
        /// The app hands the URL to the platform's own action, which opens it under its usual
        /// rules: in a browser, only an `http`, `https` or `mailto` URL, and only soon after the
        /// user's click.
        public static let systemAction = Result(.systemAction(nil))

        /// The app hands another URL to the platform's own action in place of the one it was
        /// given.
        ///
        /// - Parameter url: The URL to open.
        public static func systemAction(_ url: URL) -> Result {
            Result(.systemAction(url))
        }
    }

    package let handler: @MainActor @Sendable (_ url: URL) async -> Bool
    /// The app's own handler, or `nil` for the platform's action.
    package let appHandler: (@MainActor @Sendable (URL) -> Result)?
    /// The platform's action, which an app's action hands a URL on to; set when the action is read
    /// from the environment.
    package var platformHandler: (@MainActor @Sendable (URL) async -> Bool)?

    /// The platform's action: opens a URL and says whether it was handed over.
    package init(platform handler: @escaping @MainActor @Sendable (URL) async -> Bool) {
        self.handler = handler
        self.appHandler = nil
    }

    /// Creates an action that decides what each URL does.
    ///
    /// Set it with `.environment(\.openURL, OpenURLAction { url in ... })`. It runs when the user
    /// activates a link inside a ``Text`` below it, of any scheme, and for every call of
    /// `openURL(url)` below it.
    ///
    /// - Parameter handler: Called with the URL, on the main actor. Return ``Result/handled`` once
    ///   the app has opened it, ``Result/discarded`` to do nothing, or
    ///   ``Result/systemAction`` to let the platform open it, as if the app had set no action.
    public init(handler: @escaping @MainActor (URL) -> Result) {
        let appHandler: @MainActor @Sendable (URL) -> Result = { handler($0) }
        self.appHandler = appHandler
        self.handler = { _ in false }
    }

    /// Whether this is the platform's own action rather than one the app set.
    package var isPlatform: Bool { appHandler == nil }

    /// Opens `url`.
    ///
    /// With an app's own action, it is the app's handler that decides: ``Result/handled`` returns
    /// `true`, ``Result/discarded`` returns `false`, and ``Result/systemAction`` returns what the
    /// platform's action answers.
    ///
    /// - Returns: Whether the URL was handed over to the system or the browser. It doesn't say
    ///   that the app that handles it started: only that the request was made and not refused.
    @MainActor @discardableResult
    public func callAsFunction(_ url: URL) async -> Bool {
        guard let appHandler else {
            return await handler(url)
        }
        return await finish(appHandler(url), for: url)
    }

    /// Hands a link's URL to the app's handler, then to the platform's action if the handler
    /// says so. Doesn't wait for the platform, so the user's click is still fresh when it asks.
    @MainActor package func activateLink(_ url: URL) {
        guard let appHandler else {
            Task { await handler(url) }
            return
        }
        let result = appHandler(url)
        Task { await finish(result, for: url) }
    }

    @MainActor private func finish(_ result: Result, for url: URL) async -> Bool {
        switch result.kind {
        case .handled:
            return true
        case .discarded:
            return false
        case .systemAction(let other):
            guard let platformHandler else { return false }
            return await platformHandler(other ?? url)
        }
    }
}

private struct OpenURLKey: EnvironmentKey {
    static let defaultValue = OpenURLAction(platform: unavailable)
}

/// The platform's action, kept apart from one the app sets, so an app's action can hand a URL on.
private struct PlatformOpenURLKey: EnvironmentKey {
    static let defaultValue = OpenURLAction(platform: unavailable)
}

/// The action where the platform has none.
@MainActor @Sendable private func unavailable(_ url: URL) async -> Bool {
    print("[Spar] warning: opening a URL isn't available on this platform")
    return false
}

extension EnvironmentValues {
    /// Opens a URL in the user's default app for it; see ``OpenURLAction``.
    ///
    /// An app's own action, set with `.environment(\.openURL, OpenURLAction { ... })`, hands a
    /// URL on to the platform's action when it returns ``OpenURLAction/Result/systemAction``.
    public var openURL: OpenURLAction {
        get {
            var action = self[OpenURLKey.self]
            if !action.isPlatform {
                action.platformHandler = self[PlatformOpenURLKey.self].handler
            }
            return action
        }
        set {
            self[OpenURLKey.self] = newValue
            if newValue.isPlatform {
                self[PlatformOpenURLKey.self] = newValue
            }
        }
    }
}
