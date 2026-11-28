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

extension Extension {
    /// Runs the extension on the current platform's backend.
    ///
    /// In WebAssembly, the module serves every instance of its elements that the page opens. On
    /// macOS, Linux and Windows, it's the helper process the desktop host launches, serving the
    /// instances over its standard input and output.
    @MainActor public static func main() {
        #if os(WASI)
            WasmExtensionHost.run(Self.self)
        #elseif os(macOS) || os(Linux) || os(Windows)
            ExtensionHelper.run(Self.self)
        #else
            print(
                "\(Self.self) is a Spar extension: its app loads it (see docs/extensions.md)")
        #endif
    }
}
