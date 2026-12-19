// swift-tools-version: 6.4

import PackageDescription

// The Wasm bridge's only dependency: the browser event loop and JS interop. Left out when the
// package is built on Windows: its build plugin doesn't compile there (it takes `stderr` only
// from Darwin, Glibc, Musl and Android), and nothing builds for WebAssembly from Windows.
#if os(Windows)
    let javaScriptKit: [Package.Dependency] = []
    let wasmBridge: [Target.Dependency] = []
#else
    let javaScriptKit: [Package.Dependency] = [
        .package(url: "https://github.com/swiftwasm/JavaScriptKit.git", exact: "0.63.0")
    ]
    let wasmBridge: [Target.Dependency] = [
        .product(
            name: "JavaScriptKit", package: "JavaScriptKit", condition: .when(platforms: [.wasi])),
        .product(
            name: "JavaScriptEventLoop", package: "JavaScriptKit",
            condition: .when(platforms: [.wasi])),
    ]
#endif

// The Linux host's C module: GTK 4 and WebKitGTK 6.0, which pkg-config finds. Declared only when
// building on Linux, so builds elsewhere don't ask pkg-config for libraries they never use.
#if os(Linux)
    let gtk: [Target] = [
        .systemLibrary(
            name: "CGtk", pkgConfig: "gtk4 webkitgtk-6.0 libsoup-3.0",
            providers: [.apt(["libgtk-4-dev", "libwebkitgtk-6.0-dev"])])
    ]
    let gtkModule: [Target.Dependency] = [
        .target(name: "CGtk", condition: .when(platforms: [.linux]))
    ]
#else
    let gtk: [Target] = []
    let gtkModule: [Target.Dependency] = []
#endif

// Software updates for packaged macOS apps, in SparUpdates only; Jet approved Sparkle for that
// module. Declared only when the package is built on macOS: Sparkle is a binary target, and
// SwiftPM downloads a binary target for every build that declares it, which on Linux and Windows
// only adds a download that can fail.
#if os(macOS)
    let sparkle: [Package.Dependency] = [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.10.1")
    ]
    let sparkleModule: [Target.Dependency] = [
        .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS]))
    ]
#else
    let sparkle: [Package.Dependency] = []
    let sparkleModule: [Target.Dependency] = []
#endif

// Server mode (SparServer, docs/server.md): SwiftNIO for its HTTP server and WebSockets, which Jet
// approved for that module. Servers run on Linux, and on macOS for development; it's left out on
// Windows, where SwiftNIO's support is partial.
#if os(Windows)
    let nio: [Package.Dependency] = []
    let serverProducts: [Product] = []
    let serverTargets: [Target] = []
#else
    let nio: [Package.Dependency] = [
        .package(url: "https://github.com/apple/swift-nio.git", exact: "2.105.2")
    ]
    let serverProducts: [Product] = [
        .library(name: "SparServer", targets: ["SparServer"]),
        .executable(name: "WorkspaceServer", targets: ["WorkspaceServer"]),
        .executable(name: "AtlasServer", targets: ["AtlasServer"]),
        // For the server tests in Renderer/server-test/.
        .executable(name: "ServerFixture", targets: ["ServerFixture"]),
    ]
    let serverTargets: [Target] = [
        .target(
            name: "SparServer",
            dependencies: [
                // SparApp, not SparUI: a server has no desktop host, and doesn't link one.
                "SparApp", "SparNative", "SparRuntime", "SparDevTools", "SparBundleSigning",
                "SparMenus",
                // SHA-256, for PKCE in the sign-in a desktop app's window completes.
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOConcurrencyHelpers", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
            ]),
        .testTarget(
            name: "SparServerTests",
            dependencies: [
                "SparServer", "SparHeadless", "SparNative",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOEmbedded", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
            ]),
        // A small app whose server's authentication and limits the server tests set.
        .executableTarget(
            name: "ServerFixture",
            dependencies: ["SparServer", "SparApp", "SparMath", "SparDiagrams"],
            path: "Tests/ServerFixture", exclude: ["Assets"]),
        // Atlas with its Swift on a server, and its Stamps extension's helper there too.
        .executableTarget(
            name: "AtlasServer", dependencies: ["SparServer", "AtlasCore"],
            path: "Examples/AtlasServer"),
        // Workspace with its Swift on a server.
        .executableTarget(
            name: "WorkspaceServer", dependencies: ["SparServer", "WorkspaceCore"],
            path: "Examples/WorkspaceServer"),
    ]
#endif

let package = Package(
    name: "Spar",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SparUI", targets: ["SparUI"]),
        .library(name: "SparApp", targets: ["SparApp"]),
        .library(name: "SparHeadless", targets: ["SparHeadless"]),
        .library(name: "SparWasm", targets: ["SparWasm"]),
        .library(name: "SparForms", targets: ["SparForms"]),
        .library(name: "SparDataGrid", targets: ["SparDataGrid"]),
        .library(name: "SparCharts", targets: ["SparCharts"]),
        .library(name: "SparMath", targets: ["SparMath"]),
        .library(name: "SparDiagrams", targets: ["SparDiagrams"]),
        .library(name: "SparDevTools", targets: ["SparDevTools"]),
        .library(name: "SparUpdates", targets: ["SparUpdates"]),
        .plugin(name: "SparWeb", targets: ["SparWeb"]),
        .executable(name: "Counter", targets: ["Counter"]),
        .executable(name: "FormDemo", targets: ["FormDemo"]),
        .executable(name: "Atlas", targets: ["Atlas"]),
        .executable(name: "Stamps", targets: ["Stamps"]),
        .executable(name: "Ledger", targets: ["Ledger"]),
        .executable(name: "Workspace", targets: ["Workspace"]),
        .executable(name: "WorkspaceRemote", targets: ["WorkspaceRemote"]),
    ] + serverProducts,
    dependencies: javaScriptKit + nio + sparkle + [
        // Ed25519 for extension bundles' signatures off Apple's platforms, in SparBundleSigning
        // only; Jet approved it for that. SparServer uses its SHA-256 for the sign-in PKCE
        // challenge, which Jet approved too. On Apple's platforms it's CryptoKit.
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "5.1.1")
    ],
    targets: [
        // Framework modules. Dependencies only point downward.
        .target(name: "SparProtocol"),
        .target(name: "SparCore"),
        .target(name: "SparRuntime", dependencies: ["SparCore", "SparProtocol"]),
        // The App protocol and what an app's views and scenes need, with no host, so an app's
        // code can be a library that a server uses too.
        // It also runs extensions, in the page or as helpers, which need no toolkit either.
        .target(
            name: "SparApp",
            dependencies: [
                "SparCore", "SparRuntime", "SparMenus", "SparDevTools",
                .target(name: "SparWasm", condition: .when(platforms: [.wasi])),
                .target(
                    name: "SparNative", condition: .when(platforms: [.macOS, .linux, .windows])),
            ]),
        // SparApp with the hosts that run an app in the browser and on the desktop.
        .target(
            name: "SparUI",
            dependencies: [
                "SparApp",
                .target(name: "SparWasm", condition: .when(platforms: [.wasi])),
                .target(
                    name: "SparNative", condition: .when(platforms: [.macOS, .linux, .windows])),
                .target(name: "SparHostAppKit", condition: .when(platforms: [.macOS])),
                .target(name: "SparHostGTK", condition: .when(platforms: [.linux])),
                .target(name: "SparHostWin32", condition: .when(platforms: [.windows])),
            ]),
        // Native hosts. SparNative is what every one does, whatever its toolkit: serving the page
        // from app://, the frames, the renderer connection, extensions; Web/ holds the page and
        // the renderer assets that `npm run build` writes. SparWebKit is the WKWebView that
        // macOS (and later iOS) shows it in; SparHostAppKit is the macOS app around it.
        .target(
            name: "SparNative",
            dependencies: [
                "SparCore", "SparRuntime", "SparProtocol", "SparDevTools", "SparMenus",
                "SparBundleSigning",
            ],
            resources: [.copy("Web")]),
        .target(name: "SparWebKit", dependencies: ["SparNative"]),
        // How an extension bundle is sealed off Apple's platforms: every file's SHA-256, signed
        // with the publisher's Ed25519 key. The hosts check it; `spar-sign` makes it.
        .target(
            name: "SparBundleSigning",
            dependencies: [
                // Native only: the browser checks extensions by their modules' hashes, and
                // BoringSSL would double a Wasm app's size.
                .product(
                    name: "Crypto", package: "swift-crypto",
                    condition: .when(platforms: [.macOS, .linux, .windows]))
            ]),
        .executableTarget(
            name: "spar-sign", dependencies: ["SparBundleSigning"], path: "Tools/spar-sign"),
        // The menu bar's layout, which every host shows: the native hosts with their toolkits,
        // and the browser and Windows in the page.
        .target(name: "SparMenus", dependencies: ["SparCore", "SparRuntime", "SparDevTools"]),
        // The Linux host: GTK 4 and WebKitGTK 6.0, through the CGtk module above.
        .target(
            name: "SparHostGTK",
            dependencies: ["SparCore", "SparRuntime", "SparNative", "SparMenus"] + gtkModule),
        // The Windows host: Win32 windows and WebView2, through a C shim over WebView2's COM
        // API. The shim's header is plain C; only its source includes the WebView2 SDK, which
        // scripts/fetch-webview2.ps1 puts in Vendor/WebView2. WebView2Loader.dll is loaded at
        // run time, so nothing is linked from the SDK.
        .target(
            name: "CWebView2",
            cSettings: [
                .headerSearchPath("../../Vendor/WebView2/include", .when(platforms: [.windows]))
            ],
            linkerSettings: [
                .linkedLibrary("ole32", .when(platforms: [.windows])),
                .linkedLibrary("user32", .when(platforms: [.windows])),
                .linkedLibrary("shlwapi", .when(platforms: [.windows])),
                .linkedLibrary("uuid", .when(platforms: [.windows])),
                .linkedLibrary("oleaut32", .when(platforms: [.windows])),
                .linkedLibrary("dwmapi", .when(platforms: [.windows])),
                .linkedLibrary("advapi32", .when(platforms: [.windows])),
                .linkedLibrary("gdi32", .when(platforms: [.windows])),
                .linkedLibrary("shell32", .when(platforms: [.windows])),
                .linkedLibrary("shcore", .when(platforms: [.windows])),
            ]),
        .target(
            name: "SparHostWin32",
            dependencies: [
                "SparCore", "SparRuntime", "SparNative", "SparMenus",
                .target(name: "CWebView2", condition: .when(platforms: [.windows])),
            ]),
        .target(
            name: "SparHostAppKit",
            dependencies: [
                "SparCore", "SparRuntime", "SparNative", "SparWebKit", "SparDevTools", "SparMenus",
            ]),
        .target(name: "SparHeadless", dependencies: ["SparRuntime", "SparProtocol"]),
        // The graph inspector, which the hosts install in debug builds only; nothing references
        // it in a release build, so it isn't linked there.
        .target(name: "SparDevTools", dependencies: ["SparCore", "SparRuntime", "SparProtocol"]),
        // Updates for packaged macOS apps, opt-in; empty commands elsewhere.
        .target(
            name: "SparUpdates",
            dependencies: ["SparCore"] + sparkleModule),
        // Plugin modules: their Swift views, and renderers in Renderer/src/plugins/.
        .target(name: "SparForms", dependencies: ["SparCore", "SparRuntime"]),
        .target(name: "SparDataGrid", dependencies: ["SparCore", "SparRuntime"]),
        .target(name: "SparCharts", dependencies: ["SparCore", "SparRuntime", "SparProtocol"]),
        .target(name: "SparMath", dependencies: ["SparCore", "SparRuntime"]),
        .target(name: "SparDiagrams", dependencies: ["SparCore", "SparRuntime"]),
        .target(
            name: "SparWasm",
            dependencies: ["SparRuntime", "SparProtocol", "SparDevTools", "SparMenus"] + wasmBridge),

        // `swift package spar-web`: builds a product for the browser, with the page that runs it
        // (docs/examples.md). Page/ holds the page script that `npm run build` writes.
        .plugin(
            name: "SparWeb",
            capability: .command(
                intent: .custom(
                    verb: "spar-web",
                    description: "Builds a product for the browser, with the page that runs it"),
                permissions: [
                    .writeToPackageDirectory(reason: "Writes the page to .build/spar-web/")
                ]),
            exclude: ["Page"]),

        // Examples.
        // Its Assets folder is the app's images, which `Image("name")` draws; it is excluded from
        // SwiftPM's resources, so the Wasm build links no resource bundle (docs/desktop.md).
        .executableTarget(
            name: "Counter", dependencies: ["SparUI"], path: "Examples/Counter",
            exclude: ["Assets"]),
        .executableTarget(
            name: "FormDemo", dependencies: ["SparUI", "SparForms"], path: "Examples/FormDemo"),
        // Atlas's app is a library, so the browser and desktop app and the server share it.
        .target(name: "AtlasCore", dependencies: ["SparApp"], path: "Examples/AtlasCore"),
        .executableTarget(
            name: "Atlas", dependencies: ["SparUI", "AtlasCore"], path: "Examples/Atlas"),
        .executableTarget(
            name: "Ledger", dependencies: ["SparUI", "SparDataGrid", "SparCharts"],
            path: "Examples/Ledger"),
        // Workspace's app is a library, so the browser and desktop app and the server share it.
        .target(
            name: "WorkspaceCore",
            dependencies: ["SparApp", "SparForms", "SparDataGrid", "SparCharts", "SparUpdates"],
            path: "Examples/WorkspaceCore"),
        .executableTarget(
            name: "Workspace", dependencies: ["SparUI", "WorkspaceCore"], path: "Examples/Workspace"
        ),
        // Workspace as a desktop app whose page comes from a Spar server: none of its own code.
        .executableTarget(
            name: "WorkspaceRemote", dependencies: ["SparUI"], path: "Examples/WorkspaceRemote"),
        // An extension Atlas loads at run time.
        .executableTarget(name: "Stamps", dependencies: ["SparApp"], path: "Examples/Stamps"),

        // Tests.
        .testTarget(name: "SparCoreTests", dependencies: ["SparCore"]),
        .testTarget(
            name: "SparRuntimeTests",
            dependencies: ["SparCore", "SparProtocol", "SparRuntime", "SparHeadless"]),
        .testTarget(name: "SparProtocolTests", dependencies: ["SparProtocol"]),
        .testTarget(
            name: "SparChartsTests",
            dependencies: ["SparCharts", "SparCore", "SparRuntime", "SparHeadless", "SparProtocol"]),
        .testTarget(
            name: "SparMathTests",
            dependencies: ["SparMath", "SparCore", "SparRuntime", "SparHeadless", "SparProtocol"]),
        .testTarget(
            name: "SparDiagramsTests",
            dependencies: [
                "SparDiagrams", "SparCore", "SparRuntime", "SparHeadless", "SparProtocol",
            ]),
        .testTarget(
            name: "SparDataGridTests",
            dependencies: [
                "SparDataGrid", "SparCore", "SparRuntime", "SparHeadless", "SparProtocol",
            ]),
        .testTarget(
            name: "SparFormsTests",
            dependencies: ["SparForms", "SparCore", "SparRuntime", "SparHeadless", "SparProtocol"]),
        .testTarget(
            name: "SparDevToolsTests",
            dependencies: [
                "SparDevTools", "SparCore", "SparRuntime", "SparHeadless", "SparProtocol",
            ]),
        .testTarget(name: "SparBundleSigningTests", dependencies: ["SparBundleSigning"]),
        .testTarget(
            name: "SparMenusTests",
            dependencies: ["SparMenus", "SparCore", "SparRuntime", "SparHeadless", "SparProtocol"]),
        .testTarget(
            name: "SparNativeTests",
            dependencies: [
                "SparNative", "SparCore", "SparRuntime", "SparBundleSigning",
                .product(name: "Crypto", package: "swift-crypto"),
            ]),
        // The Linux host's tests. This is an executable that runs swift-testing itself, because
        // GTK and WebKitGTK belong to the thread that initialized them: the test runner parks
        // its real main thread, so the main actor would run on whichever Dispatch worker was
        // free. Here the real main thread runs GTK's loop and the main queue, as in an app, and
        // every test of the main actor runs on it. `swift run SparGtkTests --filter <name>`.
        // It does nothing elsewhere.
        .executableTarget(
            name: "SparGtkTests",
            dependencies: [
                "SparCore", "SparRuntime", "SparNative", "SparApp", "SparMenus", "SparForms",
                "SparBundleSigning",
                .product(name: "Crypto", package: "swift-crypto"),
                .target(name: "SparHostGTK", condition: .when(platforms: [.linux])),
            ] + gtkModule,
            path: "Tests/SparHostGTKTests"),
        // The Linux host's scenarios that need an app's threading, each run as a process of
        // its own by SparGtkTests, which finds it next to itself. It does nothing elsewhere.
        .executableTarget(
            name: "SparGtkScenarios",
            dependencies: [
                "SparCore", "SparRuntime", "SparNative", "SparApp", "SparBundleSigning",
                .product(name: "Crypto", package: "swift-crypto"),
                .target(name: "SparHostGTK", condition: .when(platforms: [.linux])),
            ] + gtkModule,
            path: "Tests/SparGtkScenarios"),
        // The Windows host's end-to-end scenarios, each run as a process of its own by
        // SparHostWin32Tests, which finds it next to itself: a test target that depended on it
        // would link its code in. It does nothing elsewhere.
        .executableTarget(
            name: "SparWin32Scenarios",
            dependencies: [
                "SparCore", "SparRuntime", "SparNative", "SparApp", "SparForms",
                "SparBundleSigning",
                .product(name: "Crypto", package: "swift-crypto"),
                .target(name: "SparHostWin32", condition: .when(platforms: [.windows])),
                .target(name: "CWebView2", condition: .when(platforms: [.windows])),
            ],
            path: "Tests/SparWin32Scenarios"),
        .testTarget(
            name: "SparHostWin32Tests"),
        .testTarget(
            name: "SparUpdatesTests", dependencies: ["SparUpdates", "SparCore", "SparHostAppKit"]),
        // A macOS app for SparHostAppKitTests to signal, so a quit goes through AppKit's own
        // terminate path; the tests find it next to themselves. It does nothing elsewhere.
        .executableTarget(
            name: "SparQuitFixture",
            dependencies: [
                "SparNative", "SparApp",
                .target(name: "SparHostAppKit", condition: .when(platforms: [.macOS])),
            ],
            path: "Tests/SparQuitFixture"),
        .testTarget(
            name: "SparHostAppKitTests",
            dependencies: [
                "SparCore", "SparRuntime", "SparNative", "SparApp", "SparHostAppKit",
                "WorkspaceCore",
            ]),
    ] + gtk + serverTargets,
    swiftLanguageModes: [.v6]
)
