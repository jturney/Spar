// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "Spar",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SparUI", targets: ["SparUI"]),
        .library(name: "SparHeadless", targets: ["SparHeadless"]),
        .library(name: "SparWasm", targets: ["SparWasm"]),
        .library(name: "SparForms", targets: ["SparForms"]),
        .library(name: "SparDataGrid", targets: ["SparDataGrid"]),
        .library(name: "SparCharts", targets: ["SparCharts"]),
        .library(name: "SparDevTools", targets: ["SparDevTools"]),
        .library(name: "SparUpdates", targets: ["SparUpdates"]),
        .executable(name: "Counter", targets: ["Counter"]),
        .executable(name: "FormDemo", targets: ["FormDemo"]),
        .executable(name: "Atlas", targets: ["Atlas"]),
        .executable(name: "Stamps", targets: ["Stamps"]),
        .executable(name: "Ledger", targets: ["Ledger"]),
        .executable(name: "Workspace", targets: ["Workspace"]),
    ],
    dependencies: [
        // The Wasm bridge's only dependency: the browser event loop and JS interop.
        .package(url: "https://github.com/swiftwasm/JavaScriptKit.git", exact: "0.63.0"),
        // Software updates for packaged macOS apps, in SparUpdates only; Jet approved it for
        // that module.
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.10.1"),
    ],
    targets: [
        // Framework modules. Dependencies only point downward.
        .target(name: "SparProtocol"),
        .target(name: "SparCore"),
        .target(name: "SparRuntime", dependencies: ["SparCore", "SparProtocol"]),
        .target(
            name: "SparUI",
            dependencies: [
                "SparCore", "SparRuntime",
                .target(name: "SparWasm", condition: .when(platforms: [.wasi])),
                .target(
                    name: "SparNative", condition: .when(platforms: [.macOS, .linux, .windows])),
                .target(name: "SparHostAppKit", condition: .when(platforms: [.macOS])),
                .target(name: "SparHostGTK", condition: .when(platforms: [.linux])),
            ]),
        // Native hosts. SparNative is what every one does, whatever its toolkit: serving the page
        // from app://, the frames, the renderer connection, extensions; Web/ holds the page and
        // the renderer assets that `npm run build` writes. SparWebKit is the WKWebView that
        // macOS (and later iOS) shows it in; SparHostAppKit is the macOS app around it.
        .target(
            name: "SparNative",
            dependencies: ["SparCore", "SparRuntime", "SparProtocol", "SparDevTools"],
            resources: [.copy("Web")]),
        .target(name: "SparWebKit", dependencies: ["SparNative"]),
        // The Linux host: GTK 4 and WebKitGTK 6.0, through a small C module that pkg-config finds.
        .systemLibrary(
            name: "CGtk", pkgConfig: "gtk4 webkitgtk-6.0 libsoup-3.0",
            providers: [.apt(["libgtk-4-dev", "libwebkitgtk-6.0-dev"])]),
        .target(
            name: "SparHostGTK",
            dependencies: [
                "SparCore", "SparRuntime", "SparNative",
                .target(name: "CGtk", condition: .when(platforms: [.linux])),
            ]),
        .target(
            name: "SparHostAppKit",
            dependencies: ["SparCore", "SparRuntime", "SparNative", "SparWebKit", "SparDevTools"]),
        .target(name: "SparHeadless", dependencies: ["SparRuntime", "SparProtocol"]),
        // The graph inspector, which the hosts install in debug builds only; nothing references
        // it in a release build, so it isn't linked there.
        .target(name: "SparDevTools", dependencies: ["SparCore", "SparRuntime", "SparProtocol"]),
        // Updates for packaged macOS apps, opt-in; empty commands elsewhere.
        .target(
            name: "SparUpdates",
            dependencies: [
                "SparCore",
                .product(
                    name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS])),
            ]),
        // Plugin modules: their Swift views, and renderers in Renderer/src/plugins/.
        .target(name: "SparForms", dependencies: ["SparCore", "SparRuntime"]),
        .target(name: "SparDataGrid", dependencies: ["SparCore", "SparRuntime"]),
        .target(name: "SparCharts", dependencies: ["SparCore", "SparRuntime", "SparProtocol"]),
        .target(
            name: "SparWasm",
            dependencies: [
                "SparRuntime", "SparProtocol", "SparDevTools",
                .product(
                    name: "JavaScriptKit", package: "JavaScriptKit",
                    condition: .when(platforms: [.wasi])),
                .product(
                    name: "JavaScriptEventLoop", package: "JavaScriptKit",
                    condition: .when(platforms: [.wasi])),
            ]),

        // Examples.
        .executableTarget(name: "Counter", dependencies: ["SparUI"], path: "Examples/Counter"),
        .executableTarget(
            name: "FormDemo", dependencies: ["SparUI", "SparForms"], path: "Examples/FormDemo"),
        .executableTarget(name: "Atlas", dependencies: ["SparUI"], path: "Examples/Atlas"),
        .executableTarget(
            name: "Ledger", dependencies: ["SparUI", "SparDataGrid", "SparCharts"],
            path: "Examples/Ledger"),
        .executableTarget(
            name: "Workspace",
            dependencies: ["SparUI", "SparForms", "SparDataGrid", "SparCharts", "SparUpdates"],
            path: "Examples/Workspace"),
        // An extension Atlas loads at run time.
        .executableTarget(name: "Stamps", dependencies: ["SparUI"], path: "Examples/Stamps"),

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
        .testTarget(
            name: "SparNativeTests", dependencies: ["SparNative", "SparCore", "SparRuntime"]),
        .testTarget(
            name: "SparHostGTKTests",
            dependencies: [
                "SparCore", "SparRuntime", "SparNative", "SparForms",
                .target(name: "SparHostGTK", condition: .when(platforms: [.linux])),
                .target(name: "CGtk", condition: .when(platforms: [.linux])),
            ]),
        .testTarget(
            name: "SparUpdatesTests", dependencies: ["SparUpdates", "SparCore", "SparHostAppKit"]),
        .testTarget(
            name: "SparHostAppKitTests",
            dependencies: [
                "SparCore", "SparRuntime", "SparNative", "SparHostAppKit", "Workspace",
            ]),
    ],
    swiftLanguageModes: [.v6]
)
