// The app's own asset folder: the images `Image("logo.png")` names, which every backend outside
// the browser's Wasm build serves from the same place (docs/desktop.md, docs/server.md).

#if !os(WASI)
    import Foundation
    import SparCore

    /// The images an app ships in its `Assets` folder.
    ///
    /// An app declares the folder as a resource of its executable target,
    /// `resources: [.copy("Assets")]`, and SwiftPM builds it into `<package>_<target>.bundle`
    /// beside the executable (`<package>_<target>.resources` on Linux and Windows, where the
    /// folder holds `Assets` directly). ``discover(executable:searching:)`` finds that bundle by the
    /// executable's name, so packaging only has to carry the bundle, as it does the page's.
    ///
    /// Every lookup is by a plain file name with an image extension, and the file it names must
    /// resolve, after following symbolic links, to a regular file inside the folder: a name
    /// cannot reach another directory, and a link in the folder cannot reach a file outside it.
    package struct AppAssets: Sendable {
        /// The folder, with its own symbolic links resolved.
        package let folder: URL

        /// Wraps a folder, or returns `nil` if there is no directory at `folder`.
        package init?(folder: URL) {
            let resolved = folder.resolvingSymlinksInPath().standardizedFileURL
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isFolder),
                isFolder.boolValue
            else { return nil }
            self.folder = resolved
        }

        /// The folder of the executable target that built `executable`, or `nil` if the app has
        /// none.
        ///
        /// It looks in each of `directories` (by default the app's resources folder and the
        /// executable's own) for a resource bundle or folder named `<package>_<executable>`, with
        /// a `.bundle` or `.resources` extension, and in it for `Assets`.
        package static func discover(
            executable: URL? = Bundle.main.executableURL, searching directories: [URL]? = nil
        ) -> AppAssets? {
            guard let executable else { return nil }
            let product = executable.deletingPathExtension().lastPathComponent
            let directories =
                directories
                ?? [Bundle.main.resourceURL, executable.deletingLastPathComponent()].compactMap {
                    $0
                }
            for directory in directories {
                let entries =
                    (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
                for entry in entries.sorted() {
                    let name = URL(fileURLWithPath: entry)
                    guard ["bundle", "resources"].contains(name.pathExtension),
                        name.deletingPathExtension().lastPathComponent.hasSuffix("_" + product)
                    else { continue }
                    if let assets = Self.assets(inBundle: directory.appendingPathComponent(entry)) {
                        return assets
                    }
                }
            }
            return nil
        }

        /// The `Assets` folder of a resource bundle, in whichever layout the platform's SwiftPM
        /// builds: `Assets` directly inside a plain folder (`<package>_<target>.resources` on Linux
        /// and Windows, and a flat `.bundle`), or inside the Apple bundle's `Contents/Resources`.
        package static func assets(inBundle bundle: URL) -> AppAssets? {
            let candidates = [
                bundle.appendingPathComponent("Assets"),
                bundle.appendingPathComponent("Contents/Resources/Assets"),
                Bundle(url: bundle)?.url(forResource: "Assets", withExtension: nil),
            ]
            for case let candidate? in candidates {
                if let assets = AppAssets(folder: candidate) {
                    return assets
                }
            }
            return nil
        }

        /// The file for an asset name, or `nil` unless the name is plain, has an image
        /// extension, and names a regular file that, with links followed, is inside the folder.
        package func file(named name: String) -> URL? {
            guard AssetName.isPlain(name), ImageType(fileName: name) != nil else { return nil }
            let candidate = folder.appendingPathComponent(name)
            let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
            let prefix = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
            guard resolved.path.hasPrefix(prefix),
                (try? resolved.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            else { return nil }
            return resolved
        }

        /// The names of the images the folder serves, in order.
        package var names: [String] {
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return entries.filter { file(named: $0) != nil }.sorted()
        }

        /// An asset's bytes.
        package func contents(of name: String) -> Data? {
            file(named: name).flatMap { try? Data(contentsOf: $0) }
        }

        /// The media type an asset is served with, or `nil` for a name that is not served.
        package static func mediaType(of name: String) -> String? {
            ImageType(fileName: name)?.mimeType
        }

        /// What the runtime needs of an asset: whether it exists and the size in its header.
        package func info(of name: String) -> ImageAssetCatalog.Info? {
            guard let file = file(named: name), let type = ImageType(fileName: name) else {
                return nil
            }
            // An SVG's header is its opening tag, which is well within the first 8 KiB; the
            // bitmaps' headers within the first 64 KiB.
            let head = (try? FileHandle(forReadingFrom: file)).flatMap { handle -> Data? in
                defer { try? handle.close() }
                return try? handle.read(upToCount: 1 << 16)
            }
            return ImageAssetCatalog.Info(size: head.flatMap { type.headerSize(of: $0) })
        }

        /// A lookup for the runtime that remembers what it has read.
        @MainActor
        package func catalogLookup() -> @MainActor (String) -> ImageAssetCatalog.Info? {
            let cache = InfoCache()
            return { name in
                if let known = cache.infos[name] {
                    return known
                }
                let info = self.info(of: name)
                cache.infos[name] = .some(info)
                return info
            }
        }

        /// Installs this folder as the app's assets in the runtime, which the images that name
        /// them read their sizes from.
        @MainActor
        package func installCatalog() {
            ImageAssetCatalog.lookup = catalogLookup()
        }
    }

    @MainActor
    private final class InfoCache {
        var infos: [String: ImageAssetCatalog.Info?] = [:]
    }
#endif
