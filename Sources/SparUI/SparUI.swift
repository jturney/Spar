// SparUI: the umbrella module apps import.

@_exported import SparCore
@_exported import SparRuntime

#if os(WASI)
    import SparWasm
#elseif os(macOS)
    import SparHost
#endif

/// A Spar app: the root view, and the entry point that runs it.
///
/// ```swift
/// @main
/// struct CounterApp: App {
///     var body: some View { Counter() }
/// }
/// ```
@MainActor
public protocol App {
    /// The type of the root view.
    associatedtype Body: View

    /// Creates the app.
    init()

    /// The root view.
    @ViewBuilder var body: Body { get }
}

extension App {
    /// Runs the app on the current platform's backend.
    ///
    /// In WebAssembly, the app mounts in the page that loaded it. On macOS, it opens in a
    /// window of its own. Other platforms' hosts come later; there, `main()` prints how to run
    /// the app instead.
    @MainActor public static func main() {
        #if os(WASI)
            WasmHost.run { Self().body }
        #elseif os(macOS)
            DesktopHost.run(title: Self.windowTitle) { Self().body }
        #else
            print(
                "\(Self.self) runs in the browser: build it with the Swift SDK for WebAssembly "
                    + "(see docs/examples.md)")
        #endif
    }

    /// The type's name without a trailing "App": `CounterApp` opens a window titled "Counter".
    static var windowTitle: String {
        let name = "\(Self.self)"
        return name.hasSuffix("App") && name.count > 3 ? String(name.dropLast(3)) : name
    }
}
