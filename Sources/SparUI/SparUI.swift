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
            DesktopApplication.run(name: Self.appName, plugins: Self.plugins) { Self().body }
        #elseif os(Linux)
            GtkApplicationHost.run(name: Self.appName, plugins: Self.plugins) { Self().body }
        #elseif os(Windows)
            Win32ApplicationHost.run(name: Self.appName, plugins: Self.plugins) { Self().body }
        #else
            print(
                "\(Self.self) runs in the browser: build it with the Swift SDK for WebAssembly "
                    + "(see docs/examples.md)")
        #endif
    }
}
