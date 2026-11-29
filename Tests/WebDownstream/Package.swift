// swift-tools-version: 6.4

import PackageDescription

// A package that depends on Spar, as an app's own package does, for the `spar-web` test: an app
// that shows an extension's card, and the extension. The browser test builds both with
// `swift package spar-web` and opens the page (Renderer/browser/web-downstream.spec.ts).
let package = Package(
    name: "WebDownstream",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "Spar", path: "../..")],
    targets: [
        .executableTarget(
            name: "Greeter", dependencies: [.product(name: "SparUI", package: "Spar")]),
        .executableTarget(
            name: "Badges", dependencies: [.product(name: "SparApp", package: "Spar")]),
    ]
)
