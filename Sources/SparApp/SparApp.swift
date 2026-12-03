// SparApp: the App protocol and everything an app's views and scenes need, with no host to run
// them, so an app's code can be a library that the browser, the desktop and a server all use;
// and `Extension.main()`, which runs an extension in the browser or as a helper, so an
// extension imports this and links no desktop toolkit. SparUI adds the hosts and `App.main()`.

// Observation too, so `@Observable` models need only this import: on macOS Foundation brings it
// in, but in Wasm and on Linux nothing does.
@_exported import Observation
@_exported import SparCore
import SparMenus
@_exported import SparRuntime

#if DEBUG
    import SparDevTools
#endif

#if os(WASI)
    import SparWasm
#else
    import SparNative
#endif

/// A Spar app: its scenes, and the entry point that runs them.
///
/// ```swift
/// @main
/// struct CounterApp: App {
///     var body: some Scene {
///         WindowGroup("Counter") { Counter() }
///     }
/// }
/// ```
@MainActor
public protocol App {
    /// The type of the app's scenes.
    associatedtype Body: Scene

    /// Creates the app.
    init()

    /// The app's scenes: its kinds of window, and their commands.
    @SceneBuilder var body: Body { get }

    /// The plugin modules the app uses, such as charts; each must be registered for its elements
    /// to show. None by default.
    static var plugins: [any FrameworkPlugin.Type] { get }

    /// The path of the source file the app's type is in, so a development run finds the app's
    /// `Assets` folder beside it and shows the working tree. `nil` by default.
    ///
    /// An app with images adds one debug-only line to its type, and excludes the folder from
    /// SwiftPM's resources in its manifest (`exclude: ["Assets"]`):
    ///
    /// ```swift
    /// @main
    /// struct CounterApp: App {
    ///     #if DEBUG
    ///         static let assetsSource: String? = #filePath
    ///     #endif
    ///     var body: some Scene { WindowGroup("Counter") { Counter() } }
    /// }
    /// ```
    ///
    /// A release build has no such line, so it carries no path from the machine that built it;
    /// packaging copies the folder next to the executable instead. The `SPAR_ASSETS` environment
    /// variable, naming a folder, overrides every other place.
    static var assetsSource: String? { get }
}

extension App {
    /// No plugins.
    public static var plugins: [any FrameworkPlugin.Type] { [] }

    /// No source file: the app's `Assets` folder is found only where packaging puts it, or by
    /// `SPAR_ASSETS`.
    public static var assetsSource: String? { nil }

    /// The type's name without a trailing "App": `CounterApp` is "Counter".
    package static var appName: String {
        let name = "\(Self.self)"
        return name.hasSuffix("App") && name.count > 3 ? String(name.dropLast(3)) : name
    }
}

extension App {
    /// What the app shows in a browser page, whatever runs its Swift (Wasm in the page, or a
    /// server's session): the first ``WindowGroup`` without a value type, with the app's commands
    /// in a menu bar the page shows if the app asks, and whose shortcuts work either way.
    ///
    /// Returns `nil`, having said why, when the app has no such group.
    @MainActor package static func browserRoot() -> (@MainActor (Runtime) -> any View)? {
        let scenes = SceneContents(Self().body)
        MenuBarExtraWarning.warnOnce(about: scenes)
        SettingsSceneWarning.warnOnce(about: scenes)
        guard let group = scenes.windowGroups.first(where: { $0.groupValueType == nil }) else {
            print("[Spar] error: \(Self.self) has no WindowGroup without a value type to show")
            return nil
        }
        let name = Self.appName
        return { runtime in
            // Files open and save through the page: its chooser, and its downloads.
            let content = withPageServices(group.makeView(for: nil) ?? EmptyView(), runtime)
            guard !scenes.commandSources.isEmpty else { return content }
            let page = KeyWindowValues()
            page.follow(runtime)
            let bar = CommandsMenuBar(
                appName: name, commandSources: scenes.commandSources, platform: .web,
                keyWindow: page, isShown: scenes.browserMenuBar == .visible)
            return withMenuBar(bar, content)
        }
    }
}

/// `content` with the actions that open and save files, and open URLs, through a runtime's page.
@MainActor
package func withPageServices(_ content: any View, _ runtime: Runtime) -> any View {
    let (open, save) = runtime.files.actions
    let openURL = runtime.urls.action
    func wrap<Content: View>(_ content: Content) -> any View {
        content
            .environment(\.openFiles, open)
            .environment(\.saveFile, save)
            .environment(\.openURL, openURL)
    }
    return wrap(content)
}

#if !os(WASI)
    extension App {
        /// Tells the native hosts where the app's source is, in a debug build, so they can find
        /// its `Assets` folder (``assetsSource``). Release builds ignore it.
        @MainActor package static func registerAssetsSource() {
            #if DEBUG
                AppAssets.appSourceFile = assetsSource
            #endif
        }
    }
#endif

/// An app's name and scenes, for a server's session, which shows them in a browser tab or in a
/// desktop app's windows.
@MainActor
package struct AppScenes {
    package let name: String
    package let scenes: SceneContents
}

extension App {
    /// The app's name and scenes, read once.
    @MainActor package static func appScenes() -> AppScenes {
        AppScenes(name: appName, scenes: SceneContents(Self().body))
    }
}

extension Extension {
    /// Runs the extension on the current platform's backend.
    ///
    /// In WebAssembly, the module serves every instance of its elements that the page opens. On
    /// macOS, Linux and Windows, it's the helper process a desktop host or a server's session
    /// launches, serving the instances over its standard input and output. It's here, not in
    /// SparUI, so a helper links no desktop toolkit and runs on a server without one.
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
