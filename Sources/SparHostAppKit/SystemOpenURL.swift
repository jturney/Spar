// Handing a URL to macOS, which opens it in the user's default app for it.

#if os(macOS)
    import AppKit
    import SparNative

    extension OpenURLService {
        /// A service that opens URLs with `NSWorkspace`.
        @MainActor
        package static func system() -> OpenURLService {
            OpenURLService { NSWorkspace.shared.open($0) }
        }
    }
#endif
