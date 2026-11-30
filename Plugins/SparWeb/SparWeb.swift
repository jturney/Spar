import Foundation
import PackagePlugin

/// Builds a product for the browser: compiles it to Wasm and writes a page that runs it.
///
///     swift package --swift-sdk <Wasm SDK> --allow-writing-to-package-directory \
///       spar-web --product <Product> [--release] [--output <directory>]
///       [--extension <Product>=<id> ...] [--log-renders]
///
/// The page is written to `.build/spar-web/<Product>/` in the package, or to `--output`,
/// relative to the package. It holds `index.html`, the module, Spar's page script (the renderer
/// with JavaScriptKit's loader), the stylesheet with its font, and the plugin renderers; a
/// release build leaves out the development tools and the modules' debug information. Each
/// `--extension` product is compiled too, into `extensions/<id>/`, and listed with its SHA-256
/// in `extensions.json`. Any static file server can serve the page; checking an extension's
/// hash needs a secure context, such as `localhost` or HTTPS.
@main
struct SparWeb: CommandPlugin {
    func performCommand(context: PluginContext, arguments: [String]) async throws {
        var extractor = ArgumentExtractor(arguments)
        let products = extractor.extractOption(named: "product")
        let outputs = extractor.extractOption(named: "output")
        let extensionArguments = extractor.extractOption(named: "extension")
        let release = extractor.extractFlag(named: "release") > 0
        let logRenders = extractor.extractFlag(named: "log-renders") > 0
        if let unknown = extractor.remainingArguments.first {
            throw WebError("unknown argument \(unknown)\n\(WebError.usage)")
        }
        guard products.count == 1, let product = products.first else {
            throw WebError("name one product with --product\n\(WebError.usage)")
        }
        guard outputs.count <= 1 else {
            throw WebError("name at most one --output")
        }
        let extensions = try extensionArguments.map(WebExtension.init(argument:))

        let spar = try sparFiles(from: context.package)
        let output =
            outputs.first.map { URL(fileURLWithPath: $0, relativeTo: context.package.directoryURL) }
            ?? context.package.directoryURL
            .appending(components: ".build", "spar-web", product)

        let app = try build(product, release: release)
        var modules: [(WebExtension, Data)] = []
        for item in extensions {
            modules.append((item, try build(item.product, release: release)))
        }

        let page = WebPage(
            product: product, module: app, release: release, logRenders: logRenders,
            extensions: modules,
            assets: try assetsFolder(of: product, in: context.package))
        try page.write(
            to: output.standardizedFileURL, from: spar, copyAssets: AssetFolder.copy)
        let kibibytes = (app.count + 512) / 1024
        print(
            "spar-web: \(product) built in \(output.standardizedFileURL.path) (\(kibibytes) KiB of Wasm)"
        )
    }

    /// The `Assets` folder of the product's executable target, if it has one: the app's images,
    /// which the page serves beside itself at `assets/`.
    private func assetsFolder(of product: String, in package: Package) throws -> URL? {
        guard let item = package.products.first(where: { $0.name == product }) else { return nil }
        for target in item.targets {
            if let module = target as? SourceModuleTarget {
                let folder = module.directoryURL.appending(component: "Assets")
                var isFolder: ObjCBool = false
                if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder),
                    isFolder.boolValue
                {
                    return folder
                }
            }
        }
        return nil
    }

    /// Compiles a product to Wasm and returns its module.
    private func build(_ product: String, release: Bool) throws -> Data {
        var parameters = PackageManager.BuildParameters(
            configuration: release ? .release : .debug, logging: .concise)
        parameters.echoLogs = true
        parameters.otherSwiftcFlags = WasmLink.swiftcFlags
        parameters.otherLinkerFlags = WasmLink.linkerFlags
        let result = try packageManager.build(.product(product), parameters: parameters)
        guard result.succeeded else {
            // The build's errors are above; its log doesn't hold them with every build system,
            // so it can't say which, but a build for this machine fails in a way worth naming.
            throw WebError(
                "building \(product) failed. If the errors above say -static-stdlib isn't "
                    + "supported or an option is unknown, it was built for this machine: "
                    + Self.forWasm(product))
        }
        guard let artifact = result.builtArtifacts.first(where: { $0.kind == .executable }) else {
            throw WebError("building \(product) made no executable; is it an executable product?")
        }
        let module = try Data(contentsOf: artifact.url)
        guard module.starts(with: [0x00, 0x61, 0x73, 0x6D]) else {
            throw WebError(
                "\(product) was built for this machine, not for Wasm: " + Self.forWasm(product))
        }
        // A release build leaves out the debug information, most of an unoptimized module.
        return release ? WasmSections.strippingDebugInfo(module) : module
    }

    /// How to build for Wasm instead.
    private static func forWasm(_ product: String) -> String {
        "pass the Swift SDK for Wasm to swift package, with swift.org's toolchain (Xcode's can't "
            + "link Wasm):\n"
            + "    swift package --swift-sdk <Wasm SDK> --allow-writing-to-package-directory "
            + "spar-web --product \(product)\n"
            + "`swift sdk list` shows the SDKs installed; Spar's docs/examples.md says more."
    }

    /// Finds Spar's files among the package and its dependencies.
    private func sparFiles(from root: Package) throws -> SparFiles {
        var queue = [root]
        var seen: Set<Package.ID> = []
        while !queue.isEmpty {
            let package = queue.removeFirst()
            guard seen.insert(package.id).inserted else { continue }
            if let files = SparFiles(package: package.directoryURL) {
                return files
            }
            queue.append(contentsOf: package.dependencies.map(\.package))
        }
        throw WebError("can't find Spar's page files among the package's dependencies")
    }
}

/// The settings every Spar app is compiled and linked with for the browser.
enum WasmLink {
    /// JavaScriptKit's: the standard library linked in, and a reactor, whose `main` the loader
    /// calls once the module is instantiated.
    static let swiftcFlags = ["-static-stdlib", "-Xclang-linker", "-mexec-model=reactor"]

    /// JavaScriptKit's export of the program's arguments, and Spar's stack. wasm-ld's default
    /// stack is 64 KB with nothing below it, which a deep view tree in a debug build overflowed,
    /// silently corrupting the heap; this one is 1 MB, placed first in memory, so an overflow
    /// traps at once.
    static let linkerFlags = [
        "--export-if-defined=__main_argc_argv",
        "--stack-first", "-z", "stack-size=1048576", "--global-base=1048576",
    ]
}

/// An extension product to compile with the app, and the id the app loads it by.
struct WebExtension {
    let product: String
    let id: String

    init(argument: String) throws {
        let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, Self.isID(parts[1]) else {
            throw WebError(
                "--extension takes <Product>=<id>, with the id its slots are named by: a "
                    + "lowercase letter, then lowercase letters, digits and hyphens: \(argument)")
        }
        product = parts[0]
        id = parts[1]
    }

    /// Whether an id is one a slot can name, `[a-z][a-z0-9-]*`, as the renderer checks.
    private static func isID(_ id: String) -> Bool {
        guard let first = id.unicodeScalars.first, ("a"..."z").contains(first) else { return false }
        return id.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
        }
    }
}

/// Where Spar keeps what a page needs.
struct SparFiles {
    /// Spar's page script for the browser, `spar-browser.js`.
    let pageScript: URL
    /// The stylesheet, its font and the plugin renderers, shared with the desktop hosts.
    let assets: URL

    init?(package: URL) {
        let pageScript = package.appending(
            components: "Plugins", "SparWeb", "Page", "spar-browser.js")
        let assets = package.appending(components: "Sources", "SparNative", "Web")
        guard FileManager.default.fileExists(atPath: pageScript.path),
            FileManager.default.fileExists(atPath: assets.appending(component: "spar.css").path)
        else { return nil }
        self.pageScript = pageScript
        self.assets = assets
    }
}

struct WebError: Error, CustomStringConvertible {
    static let usage =
        "usage: swift package --swift-sdk <Wasm SDK> --allow-writing-to-package-directory "
        + "spar-web --product <Product> [--release] [--output <directory>] "
        + "[--extension <Product>=<id> ...] [--log-renders]"

    let description: String

    init(_ description: String) {
        self.description = "spar-web: \(description)"
    }
}
