import Foundation

/// The page for an app built for the browser, and what it loads.
struct WebPage {
    let product: String
    let module: Data
    let release: Bool
    let logRenders: Bool
    let extensions: [(WebExtension, Data)]
    /// The app's `Assets` folder, copied beside the page as `assets/` with its sizes, or `nil`.
    var assets: URL? = nil

    /// The plugin renderers a release page leaves out: the development tools, which only debug
    /// builds install.
    static let developmentPlugins: Set<String> = ["devtools"]

    /// Writes the page into `directory`, replacing what an earlier build wrote there.
    func write(
        to directory: URL, from spar: SparFiles, copyAssets: (URL, URL) throws -> Void
    ) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        // Only the folders this writes are emptied, so a removed plugin or extension doesn't
        // linger; nothing else in the directory is touched.
        for folder in ["plugins", "extensions", "assets"] {
            let url = directory.appending(component: folder)
            if files.fileExists(atPath: url.path) {
                try files.removeItem(at: url)
            }
        }

        try module.write(to: directory.appending(component: "\(product).wasm"))
        try replace(directory.appending(component: "spar-browser.js"), with: spar.pageScript)
        for name in try files.contentsOfDirectory(atPath: spar.assets.path).sorted()
        where name == "spar.css" || name.hasSuffix(".woff2") {
            try replace(
                directory.appending(component: name), with: spar.assets.appending(component: name))
        }

        var plugins: [String: String] = [:]
        let pluginSources = spar.assets.appending(component: "plugins")
        let pluginDestination = directory.appending(component: "plugins")
        try files.createDirectory(at: pluginDestination, withIntermediateDirectories: true)
        for name in try files.contentsOfDirectory(atPath: pluginSources.path).sorted() {
            let source = pluginSources.appending(component: name)
            var isFolder: ObjCBool = false
            _ = files.fileExists(atPath: source.path, isDirectory: &isFolder)
            if isFolder.boolValue {
                // A plugin's chunks and fonts, which its script and stylesheet load by path.
                if release && Self.developmentPlugins.contains(name) {
                    continue
                }
                try files.copyItem(
                    at: source, to: pluginDestination.appending(component: name))
                continue
            }
            let namespace = String(name.split(separator: ".").first ?? "")
            if release && Self.developmentPlugins.contains(namespace) {
                continue
            }
            try files.copyItem(at: source, to: pluginDestination.appending(component: name))
            // Only a plugin's script is a plugin; its stylesheet goes with it.
            if name.hasSuffix(".js") {
                plugins[namespace] = "plugins/\(name)"
            }
        }

        var index: [String: [String: String]] = [:]
        for (item, extensionModule) in extensions {
            let folder = directory.appending(components: "extensions", item.id)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try extensionModule.write(to: folder.appending(component: "\(item.product).wasm"))
            index[item.id] = [
                "module": "extensions/\(item.id)/\(item.product).wasm",
                "sha256": SHA256.hex(of: extensionModule),
            ]
        }
        let indexURL = directory.appending(component: "extensions.json")
        if extensions.isEmpty {
            if files.fileExists(atPath: indexURL.path) {
                try files.removeItem(at: indexURL)
            }
        } else {
            try json(index, pretty: true).write(to: indexURL)
        }

        var settings: [String: Any] = [
            "module": "\(product).wasm", "plugins": plugins, "logRenders": logRenders,
        ]
        if let assets {
            try copyAssets(assets, directory)
            settings["assets"] = "assets/assets.json"
        }
        if !extensions.isEmpty {
            settings["extensions"] = "extensions.json"
        }
        let page = Self.html(title: product, settings: try json(settings, pretty: false))
        try Data(page.utf8).write(to: directory.appending(component: "index.html"))
    }

    /// Copies a file over whatever is at `destination`.
    private func replace(_ destination: URL, with source: URL) throws {
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
    }

    /// JSON with sorted keys, so the same build writes the same bytes.
    private func json(_ value: Any, pretty: Bool) throws -> Data {
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        if pretty {
            options.insert(.prettyPrinted)
        }
        var data = try JSONSerialization.data(withJSONObject: value, options: options)
        if pretty {
            data.append(0x0A)
        }
        return data
    }

    /// The page: the stylesheet, an `#app` element filling the window, the settings the page
    /// script reads, and the script.
    static func html(title: String, settings: Data) -> String {
        // The settings sit in a script element, so `<` is escaped to keep them from closing it.
        let settingsText = String(decoding: settings, as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c")
        return """
            <!doctype html>
            <html lang="en">
              <head>
                <meta charset="utf-8">
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <title>\(escaped(title))</title>
                <link rel="stylesheet" href="spar.css">
                <style>
                  html, body { margin: 0; height: 100%; background-color: var(--spar-color-bg); }
                  #app { height: 100%; }
                </style>
              </head>
              <body>
                <main id="app"></main>
                <script type="application/json" id="spar-page">\(settingsText)</script>
                <script type="module" src="spar-browser.js"></script>
              </body>
            </html>

            """
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
