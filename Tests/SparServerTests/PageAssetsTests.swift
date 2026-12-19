#if !os(WASI) && !os(Windows)
    import Foundation
    import NIOCore
    import SparNative
    import Testing

    @testable import SparServer

    /// What a Spar server serves before any session starts: its page, the renderer and the
    /// plugins, under a policy that allows nothing from anywhere else.
    @Suite struct PageAssetsTests {
        private let assets: PageAssets

        init() throws {
            assets = try PageAssets()
        }

        private func text(_ path: String) throws -> String {
            let asset = try #require(assets.asset(at: path))
            return String(buffer: asset.contents)
        }

        @Test func theRootIsTheServersPageWhichLoadsTheServerScript() throws {
            let page = try text("/")
            #expect(page.contains(#"<script type="module" src="spar-server.js"></script>"#))
            #expect(assets.asset(at: "/")?.type == "text/html; charset=utf-8")
            #expect(assets.asset(at: "/spar-server.js")?.type == "text/javascript; charset=utf-8")
            #expect(assets.asset(at: "/spar.css") != nil)
            #expect(assets.asset(at: "/InterVariable.woff2")?.type == "font/woff2")
        }

        @Test func theDesktopHostsPageIsntServed() {
            #expect(assets.asset(at: "/index.html") == nil)
            #expect(assets.asset(at: "/spar-desktop.js") == nil)
            #expect(assets.asset(at: "/server.html") == nil)
        }

        @Test func pluginsAreListedAtPathsOnTheServer() throws {
            let list = try JSONDecoder().decode(
                [String: String].self, from: Data(try text("/plugins.json").utf8))
            #expect(list["charts"] == "/plugins/charts.js")
            #expect(list["math"] == "/plugins/math.js")
            #expect(list["diagrams"] == "/plugins/diagrams.js")
            // Only a plugin's script is a plugin; its stylesheet, fonts and chunks aren't.
            #expect(list.values.allSatisfy { !$0.dropFirst("/plugins/".count).contains("/") })
            for path in list.values {
                #expect(assets.asset(at: path) != nil, "\(path) is listed but not served")
            }
        }

        @Test func aPluginsStylesheetFontsAndChunksAreServedWithTheirTypes() throws {
            #expect(assets.asset(at: "/plugins/math.css")?.type == "text/css; charset=utf-8")
            let fonts = assets.paths.filter { $0.hasPrefix("/plugins/math/") }
            #expect(!fonts.isEmpty)
            for path in fonts {
                #expect(path.hasSuffix(".woff2") && assets.asset(at: path)?.type == "font/woff2")
            }
            let chunks = assets.paths.filter { $0.hasPrefix("/plugins/diagrams/") }
            #expect(chunks.count > 100)
            for path in chunks {
                #expect(
                    path.hasSuffix(".js")
                        && assets.asset(at: path)?.type == "text/javascript; charset=utf-8")
            }
            // The stylesheet names its fonts at the paths the server serves them at.
            let sheet = try text("/plugins/math.css")
            let named = sheet.components(separatedBy: #"url("./"#).dropFirst().compactMap {
                $0.components(separatedBy: #"")"#).first
            }
            #expect(!named.isEmpty)
            for file in named {
                #expect(
                    assets.asset(at: "/plugins/\(file)") != nil, "\(file) is named but not served")
            }
        }

        @Test func nothingOutsideTheAssetsCanBeReached() {
            for path in [
                "/../Package.swift", "/plugins/../server.html", "/plugins", "/Web", "",
                "/plugins/diagrams", "/plugins/diagrams/", "/plugins/math/../server.html",
            ] {
                #expect(assets.asset(at: path) == nil, "\(path)")
            }
        }

        // MARK: The app's images

        /// An `Assets` folder with an image, a file that isn't one, a link out of the folder and
        /// a secret beside it.
        private func appAssets() throws -> (PageAssets, URL) {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("spar-server-assets-\(UUID().uuidString)")
            let folder = root.appendingPathComponent("Assets")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("png bytes".utf8).write(to: folder.appendingPathComponent("logo.png"))
            try Data("<svg/>".utf8).write(to: folder.appendingPathComponent("rule.svg"))
            try Data("notes".utf8).write(to: folder.appendingPathComponent("notes.txt"))
            try Data("secret".utf8).write(to: root.appendingPathComponent("secret.png"))
            try FileManager.default.createSymbolicLink(
                at: folder.appendingPathComponent("escape.png"),
                withDestinationURL: root.appendingPathComponent("secret.png"))
            return (try PageAssets(appAssets: AppAssets(folder: folder)), root)
        }

        @Test func theAppsImagesAreServedUnderAssets() throws {
            let (assets, root) = try appAssets()
            defer { try? FileManager.default.removeItem(at: root) }
            let logo = try #require(assets.asset(at: "/assets/logo.png"))
            #expect(logo.type == "image/png")
            #expect(String(buffer: logo.contents) == "png bytes")
            #expect(assets.asset(at: "/assets/rule.svg")?.type == "image/svg+xml")
            // An image is sandboxed if opened as a document; the page's policy is unchanged.
            #expect(logo.policy?.contains("sandbox") == true)
            #expect(assets.asset(at: "/")?.policy == nil)
            let policy = PageAssets.contentSecurityPolicy(host: nil)
            #expect(policy.contains("img-src 'self' data:;"))
            #expect(!policy.contains("http"))
        }

        @Test func nothingButTheFoldersPlainImagesCanBeAsked() throws {
            let (assets, root) = try appAssets()
            defer { try? FileManager.default.removeItem(at: root) }
            for path in [
                "/assets/escape.png", "/assets/notes.txt", "/assets/../secret.png",
                "/assets/..%2fsecret.png", "/assets/secret.png", "/assets/", "/assets",
                "/assets/../spar.css", "/assets/logo.png/", "/assets//logo.png", "/assets/Logo.PNG",
            ] {
                #expect(assets.asset(at: path) == nil, "\(path)")
            }
        }

        @Test func aServerWithoutAnAssetsFolderServesNone() throws {
            let none = try PageAssets(appAssets: nil)
            #expect(none.asset(at: "/assets/logo.png") == nil)
            #expect(none.asset(at: "/") != nil)
        }

        @Test func thePolicyChangesNothingButTheFramesAPDFViewerNeeds() {
            #expect(
                PageAssets.contentSecurityPolicy(host: nil)
                    == "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; "
                    + "img-src 'self' data:; connect-src 'self'; frame-src 'self' blob:; "
                    + "frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
        }

        @Test func thePolicyAllowsOnlyTheServerItselfAndItsWebSocket() {
            let policy = PageAssets.contentSecurityPolicy(host: "app.example:8443")
            #expect(
                policy.contains(
                    "connect-src 'self' ws://app.example:8443 wss://app.example:8443;"))
            #expect(policy.contains("default-src 'none'"))
            #expect(policy.contains("frame-ancestors 'none'"))
            // A suspended page frames the app's lock page, which is the server's own, and a PDF
            // viewer frames the document the page made from the bytes it was sent.
            #expect(policy.contains("frame-src 'self' blob:;"))
            // A Host header that isn't a plain host name can't add to the policy.
            let hostile = PageAssets.contentSecurityPolicy(host: "evil.example; script-src *")
            #expect(hostile.contains("connect-src 'self';"))
            #expect(!hostile.contains("evil"))
        }
    }
#endif
