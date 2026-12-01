// SparUI: the umbrella module apps import: SparApp, and the hosts that run an app in the
// browser and on the desktop, with `App.main()` to pick one.

@_exported import SparApp

#if os(WASI)
    import SparWasm
#elseif os(macOS)
    import SparHostAppKit
    import SparNative
#elseif os(Linux)
    import SparHostGTK
    import SparNative
#elseif os(Windows)
    import SparHostWin32
    import SparNative
#endif

extension App {
    /// Runs the app on the current platform's backend.
    ///
    /// In WebAssembly, the page shows the first ``WindowGroup`` without a value type. On macOS,
    /// the app opens that group's window and the others on request, with the app's commands in
    /// the menu bar. On Linux, it does the same with GTK and WebKitGTK, and on Windows with Win32
    /// and WebView2.
    @MainActor public static func main() {
        #if os(WASI)
            guard let root = browserRoot() else { return }
            WasmHost.run(plugins: Self.plugins, withRuntime: root)
        #elseif os(macOS)
            registerAssetsSource()
            DesktopApplication.run(name: Self.appName, plugins: Self.plugins) { Self().body }
        #elseif os(Linux)
            registerAssetsSource()
            GtkApplicationHost.run(name: Self.appName, plugins: Self.plugins) { Self().body }
        #elseif os(Windows)
            registerAssetsSource()
            Win32ApplicationHost.run(name: Self.appName, plugins: Self.plugins) { Self().body }
        #else
            print(
                "\(Self.self) runs in the browser: build it with the Swift SDK for WebAssembly "
                    + "(see docs/examples.md)")
        #endif
    }
}

// Not in the browser's Wasm build, which has no desktop to run on.
#if !os(WASI)
    import Foundation

    /// A desktop app whose page, and the app behind it, come from a Spar server: it has none of the
    /// app's own code, only the server's address (`docs/server.md`, "Desktop apps on a server").
    ///
    /// ```swift
    /// RemoteApp.run(name: "Field Stations", server: URL(string: "https://stations.example")!)
    /// ```
    ///
    /// Its window loads the server's page and signs in on the server's own pages, as a browser
    /// does; `allowedNavigation` names the other origins the user may need, such as a single-sign-on
    /// provider's, as `https://login.example`. Every other link opens in the user's browser. When
    /// the server can't be reached, the window says so, with a button that tries again.
    public enum RemoteApp {
        /// Runs the app until the user quits. Doesn't return.
        @MainActor public static func run(
            name: String, server: URL, allowedNavigation: [String] = []
        ) -> Never {
            let policy = RemotePolicy(server: server, allowedOrigins: allowedNavigation)
            #if os(macOS)
                RemoteApplication.run(name: name, policy: policy)
            #elseif os(Linux)
                GtkRemoteApplication.run(name: name, policy: policy)
            #else
                Win32RemoteApplication.run(name: name, policy: policy)
            #endif
        }
    }
#endif
