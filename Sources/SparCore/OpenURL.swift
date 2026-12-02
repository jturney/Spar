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
public struct OpenURLAction: Sendable {
    package let handler: @MainActor @Sendable (_ url: URL) async -> Bool

    package init(handler: @escaping @MainActor @Sendable (URL) async -> Bool) {
        self.handler = handler
    }

    /// Opens `url`.
    ///
    /// - Returns: Whether the URL was handed over to the system or the browser. It doesn't say
    ///   that the app that handles it started: only that the request was made and not refused.
    @MainActor @discardableResult
    public func callAsFunction(_ url: URL) async -> Bool {
        await handler(url)
    }
}

private struct OpenURLKey: EnvironmentKey {
    static let defaultValue = OpenURLAction { _ in
        print("[Spar] warning: opening a URL isn't available on this platform")
        return false
    }
}

extension EnvironmentValues {
    /// Opens a URL in the user's default app for it; see ``OpenURLAction``.
    public var openURL: OpenURLAction {
        get { self[OpenURLKey.self] }
        set { self[OpenURLKey.self] = newValue }
    }
}
