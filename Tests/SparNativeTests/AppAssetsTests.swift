#if !os(WASI)
    import Foundation
    import SparCore
    import Testing

    @testable import SparNative

    /// What an app's `Assets` folder serves: plain image names only, and nothing that leaves the
    /// folder, by name or by link.
    @MainActor
    @Suite(.serialized) struct AppAssetsTests {
        /// A temporary tree: `Assets/` with a few files, and a `secret.png` beside it that no
        /// request may reach.
        private struct Tree {
            let root: URL
            var folder: URL { root.appendingPathComponent("Assets") }

            init() throws {
                root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("spar-app-assets-\(UUID().uuidString)")
                try FileManager.default.createDirectory(
                    at: root.appendingPathComponent("Assets"), withIntermediateDirectories: true)
            }

            func write(_ name: String, _ text: String, in directory: URL? = nil) throws {
                try Data(text.utf8).write(to: (directory ?? folder).appendingPathComponent(name))
            }

            func link(_ name: String, to target: URL) throws {
                try FileManager.default.createSymbolicLink(
                    at: folder.appendingPathComponent(name), withDestinationURL: target)
            }

            func remove() { try? FileManager.default.removeItem(at: root) }
        }

        private static let svg =
            #"<svg xmlns="http://www.w3.org/2000/svg" width="30" height="20"></svg>"#

        @Test func plainImageNamesAreServed() throws {
            let tree = try Tree()
            defer { tree.remove() }
            try tree.write("logo.png", "png bytes")
            try tree.write("Mark_2-x.SVG", Self.svg)
            let assets = try #require(AppAssets(folder: tree.folder))
            #expect(assets.names == ["Mark_2-x.SVG", "logo.png"])
            #expect(assets.contents(of: "logo.png") == Data("png bytes".utf8))
            #expect(AppAssets.mediaType(of: "Mark_2-x.SVG") == "image/svg+xml")
        }

        @Test func theTypesTheTableKnows() {
            let expected = [
                "a.png": "image/png", "a.jpg": "image/jpeg", "a.jpeg": "image/jpeg",
                "a.gif": "image/gif", "a.webp": "image/webp", "a.avif": "image/avif",
                "a.svg": "image/svg+xml",
            ]
            for (name, type) in expected {
                #expect(AppAssets.mediaType(of: name) == type)
                #expect(PageServer.contentType(of: name) == type)
            }
            #expect(AppAssets.mediaType(of: "a.html") == nil)
            #expect(AppAssets.mediaType(of: "a") == nil)
            #expect(AppAssets.mediaType(of: ".png") == nil)
        }

        @Test func aNameThatIsNotPlainReachesNothing() throws {
            let tree = try Tree()
            defer { tree.remove() }
            try tree.write("logo.png", "x")
            try tree.write("secret.png", "secret", in: tree.root)
            try FileManager.default.createDirectory(
                at: tree.folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try tree.write("inner.png", "inner", in: tree.folder.appendingPathComponent("sub"))
            let assets = try #require(AppAssets(folder: tree.folder))
            for name in [
                "../secret.png", "..%2fsecret.png", "sub/inner.png", "/etc/passwd.png",
                "..\\secret.png", ".hidden.png", "", "logo.png/", "logo.png\0.txt", "a b.png",
                "./logo.png",
            ] {
                #expect(assets.file(named: name) == nil, "\(name.debugDescription)")
                #expect(assets.contents(of: name) == nil)
            }
            // A folder named like an image is not a file.
            try FileManager.default.createDirectory(
                at: tree.folder.appendingPathComponent("dir.png"), withIntermediateDirectories: true
            )
            #expect(assets.file(named: "dir.png") == nil)
            #expect(assets.names == ["logo.png"])
        }

        @Test func aLinkOutOfTheFolderIsNotFollowed() throws {
            let tree = try Tree()
            defer { tree.remove() }
            try tree.write("logo.png", "x")
            let secret = tree.root.appendingPathComponent("secret.png")
            try tree.write("secret.png", "secret", in: tree.root)
            try tree.link("escape.png", to: secret)
            // A link to a link, and one through a folder link.
            try tree.link("twice.png", to: tree.folder.appendingPathComponent("escape.png"))
            try tree.link("outside", to: tree.root)
            try tree.link(
                "viafolder.png", to: tree.folder.appendingPathComponent("outside/secret.png"))
            // A link to a missing file.
            try tree.link("dangling.png", to: tree.root.appendingPathComponent("nope.png"))
            let assets = try #require(AppAssets(folder: tree.folder))
            for name in ["escape.png", "twice.png", "viafolder.png", "dangling.png"] {
                #expect(assets.file(named: name) == nil, "\(name)")
                #expect(assets.contents(of: name) == nil)
            }
            #expect(assets.names == ["logo.png"])
        }

        @Test func aLinkWithinTheFolderIsServed() throws {
            let tree = try Tree()
            defer { tree.remove() }
            try tree.write("logo.png", "x")
            try tree.link("alias.png", to: tree.folder.appendingPathComponent("logo.png"))
            let assets = try #require(AppAssets(folder: tree.folder))
            #expect(assets.contents(of: "alias.png") == Data("x".utf8))
        }

        @Test func aFolderThatIsItselfALinkStillServesItsOwnFiles() throws {
            let tree = try Tree()
            defer { tree.remove() }
            try tree.write("logo.png", "x")
            let alias = tree.root.appendingPathComponent("Alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: tree.folder)
            let assets = try #require(AppAssets(folder: alias))
            #expect(assets.contents(of: "logo.png") == Data("x".utf8))
        }

        @Test func aMissingFolderIsNoAssets() {
            #expect(AppAssets(folder: URL(fileURLWithPath: "/nonexistent-spar-assets")) == nil)
        }

        @Test func sizesComeFromTheHeaders() throws {
            let tree = try Tree()
            defer { tree.remove() }
            try tree.write("bar.svg", Self.svg)
            try tree.write("broken.png", "not a png")
            let assets = try #require(AppAssets(folder: tree.folder))
            #expect(assets.info(of: "bar.svg")?.size == ImageHeaderSize(width: 30, height: 20))
            #expect(assets.info(of: "broken.png") != nil)
            #expect(assets.info(of: "broken.png")?.size == nil)
            #expect(assets.info(of: "missing.png") == nil)
            let lookup = assets.catalogLookup()
            #expect(lookup("bar.svg")?.size?.width == 30)
            #expect(lookup("missing.png") == nil)
        }

        @Test func theFolderIsFoundByTheExecutablesName() throws {
            let tree = try Tree()
            defer { tree.remove() }
            let beside = tree.root.appendingPathComponent("bin")
            let ours = beside.appendingPathComponent("Spar_Tool.bundle/Assets")
            let others = beside.appendingPathComponent("Spar_Other.bundle/Assets")
            for folder in [ours, others] {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true)
            }
            try tree.write("ours.png", "x", in: ours)
            try tree.write("others.png", "x", in: others)
            let found = AppAssets.discover(
                executable: beside.appendingPathComponent("Tool"), searching: [beside])
            #expect(found?.names == ["ours.png"])
            // The Windows executable's extension isn't part of the name.
            #expect(
                AppAssets.discover(
                    executable: beside.appendingPathComponent("Tool.exe"), searching: [beside])?
                    .names == ["ours.png"])
            #expect(
                AppAssets.discover(
                    executable: beside.appendingPathComponent("Missing"), searching: [beside])
                    == nil)
        }

        /// Each platform's SwiftPM lays a target's resource bundle out differently; the same app
        /// finds its folder in all of them, built here in a temporary folder.
        @Test(arguments: [
            // macOS: a bundle with Contents/Resources, in the app's Resources folder.
            ("Spar_Tool.bundle/Contents/Resources/Assets", "Tool"),
            // Linux and Windows: a plain folder named .resources, beside the executable.
            ("Spar_Tool.resources/Assets", "Tool"),
            // A flat .bundle, as the other build system writes it.
            ("Spar_Tool.bundle/Assets", "Tool"),
            // Windows: the executable carries .exe, the folder does not.
            ("Spar_Tool.resources/Assets", "Tool.exe"),
            ("Spar_Tool.bundle/Assets", "Tool.exe"),
        ])
        func everyPlatformsLayoutIsFound(layout: String, executable: String) throws {
            let tree = try Tree()
            defer { tree.remove() }
            let beside = tree.root.appendingPathComponent("bin")
            let folder = beside.appendingPathComponent(layout)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try tree.write("mark.png", "x", in: folder)
            // Another module's folder, and the page's own, are never taken for the app's.
            for other in ["Spar_Other.resources/Assets", "Spar_SparNative.resources/Assets"] {
                let otherFolder = beside.appendingPathComponent(other)
                try FileManager.default.createDirectory(
                    at: otherFolder, withIntermediateDirectories: true)
                try tree.write("other.png", "x", in: otherFolder)
            }
            let found = AppAssets.discover(
                executable: beside.appendingPathComponent(executable), searching: [beside])
            #expect(found?.names == ["mark.png"])
        }

        @Test func aBundleWithoutAssetsIsNotAnAppsFolder() throws {
            let tree = try Tree()
            defer { tree.remove() }
            let beside = tree.root.appendingPathComponent("bin")
            try FileManager.default.createDirectory(
                at: beside.appendingPathComponent("Spar_Tool.resources/Other"),
                withIntermediateDirectories: true)
            #expect(
                AppAssets.discover(
                    executable: beside.appendingPathComponent("Tool"), searching: [beside]) == nil)
        }

        @Test func theFolderIsFoundInTheDefaultPlaces() throws {
            // With no directories given, it looks beside the executable.
            let tree = try Tree()
            defer { tree.remove() }
            let folder = tree.root.appendingPathComponent("Spar_Tool.resources/Assets")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try tree.write("mark.png", "x", in: folder)
            #expect(
                AppAssets.discover(executable: tree.root.appendingPathComponent("Tool"))?.names
                    == ["mark.png"])
        }

        // MARK: Through the page server

        private final class Request: SchemeRequest {
            let url: URL?
            private(set) var status: Int?
            private(set) var headers: [String: String] = [:]
            private(set) var body = Data()

            init(_ url: String) { self.url = URL(string: url) }

            func respond(status: Int, headers: [String: String], body: Data) {
                self.status = status
                self.headers = headers
                self.body = body
            }
        }

        @Test func theSchemeServesAssetsWithTheirTypeAndRefusesTheRest() throws {
            let tree = try Tree()
            defer { tree.remove() }
            try tree.write("logo.png", "png bytes")
            try tree.write("secret.png", "secret", in: tree.root)
            try tree.link("escape.png", to: tree.root.appendingPathComponent("secret.png"))
            let server = PageServer(
                focusedValues: nil, appAssets: AppAssets(folder: tree.folder)
            ) { EmptyView() }
            func get(_ path: String) -> Request {
                let request = Request("app://spar/\(path)")
                server.start(request)
                return request
            }
            let logo = get("assets/logo.png")
            #expect(logo.status == 200)
            #expect(logo.headers["Content-Type"] == "image/png")
            #expect(logo.body == Data("png bytes".utf8))
            // The page's own policy is unchanged; an image carries its own, sandboxed.
            #expect(PageServer.contentSecurityPolicy.contains("img-src app: data:"))
            #expect(!PageServer.contentSecurityPolicy.contains("http"))
            #expect(logo.headers["Content-Security-Policy"]?.contains("sandbox") == true)
            for path in [
                "assets/escape.png", "assets/missing.png", "assets/..%2fsecret.png",
                "assets/%2e%2e/secret.png", "assets/sub%2flogo.png", "assets/", "assets/logo.html",
                "assets/index.html", "assets/plugins%2fcharts.js",
            ] {
                #expect(get(path).status == 404, "\(path)")
            }
            // A server with no assets serves none.
            let empty = PageServer(focusedValues: nil, appAssets: nil) { EmptyView() }
            let request = Request("app://spar/assets/logo.png")
            empty.start(request)
            #expect(request.status == 404)
        }
    }
#endif
