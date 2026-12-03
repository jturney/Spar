// The app's own asset folder: the images `Image("logo.png")` names, which every backend outside
// the browser's Wasm build serves from the same place (docs/desktop.md, docs/server.md).

#if !os(WASI)
    import Foundation
    import SparCore

    /// The images an app ships in its `Assets` folder.
    ///
    /// An app keeps the folder in its executable target's source folder and excludes it from
    /// SwiftPM's resources, `exclude: ["Assets"]`, so no resource bundle (and no Foundation, in
    /// the browser's Wasm build) comes with it. Packaging copies the folder beside the
    /// executable, or into a macOS app's `Contents/Resources`, and
    /// ``discover(executable:searching:environment:source:)`` finds it there.
    ///
    /// Every lookup is by a plain file name with an image extension, and the file it names must
    /// resolve, after following symbolic links, to a regular file inside the folder: a name
    /// cannot reach another directory, and a link in the folder cannot reach a file outside it.
    package struct AppAssets: Sendable {
        /// The environment variable that names the folder, ahead of every other place.
        package static let folderVariable = "SPAR_ASSETS"

        /// The source file of the app's type, as `App.assetsSource` gave it, in a debug build. The
        /// folder beside it is the last place a development run looks.
        nonisolated(unsafe) package static var appSourceFile: String?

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

        /// The directories packaging puts `Assets` in: the app's resources folder and the
        /// executable's own.
        private static func packagedDirectories(executable: URL?) -> [URL] {
            [Bundle.main.resourceURL, executable?.deletingLastPathComponent()].compactMap { $0 }
        }

        /// The app's folder, or `nil` if the app has none.
        ///
        /// It looks, in order, at
        /// 1. the folder `SPAR_ASSETS` names in `environment`;
        /// 2. `Assets` in each of `directories` (by default the app's resources folder and the
        ///    executable's own), where packaging puts it;
        /// 3. `Assets` beside the app's source file `source`, which only a debug build has, so a
        ///    development run shows the working tree;
        /// 4. the resource bundle of the executable's target, `<package>_<executable>.bundle` or
        ///    `.resources`, which SwiftPM builds for an app that still declares `Assets` as a
        ///    resource. This last place is a fallback for one release, to be removed.
        package static func discover(
            executable: URL? = Bundle.main.executableURL, searching directories: [URL]? = nil,
            environment: [String: String] = ProcessInfo.processInfo.environment,
            source: String? = AppAssets.appSourceFile
        ) -> AppAssets? {
            if let path = environment[folderVariable], !path.isEmpty,
                let assets = AppAssets(folder: URL(fileURLWithPath: path))
            {
                return assets
            }
            let directories = directories ?? packagedDirectories(executable: executable)
            for directory in directories {
                if let assets = AppAssets(folder: directory.appendingPathComponent("Assets")) {
                    return assets
                }
            }
            if let folder = sourceFolder(of: source), let assets = AppAssets(folder: folder) {
                return assets
            }
            return legacy(executable: executable, searching: directories)
        }

        /// The `Assets` folder beside an app's source file.
        private static func sourceFolder(of source: String?) -> URL? {
            guard let source, !source.isEmpty else { return nil }
            return URL(fileURLWithPath: source).deletingLastPathComponent()
                .appendingPathComponent("Assets")
        }

        /// The places ``discover(executable:searching:environment:source:)`` looks, in order, for
        /// a message that says why an app has no images.
        package static func searchedPlaces(
            executable: URL? = Bundle.main.executableURL, searching directories: [URL]? = nil,
            source: String? = AppAssets.appSourceFile
        ) -> [String] {
            var places = ["$\(folderVariable)"]
            places +=
                (directories ?? packagedDirectories(executable: executable))
                .map { $0.appendingPathComponent("Assets").path }
            places.append(sourceFolder(of: source)?.path ?? "the app's `assetsSource` (not set)")
            return places
        }

        /// To be removed after one release: the resource bundle of an app whose `Assets` is still
        /// a SwiftPM resource, found by the executable's name in each of `directories`.
        private static func legacy(executable: URL?, searching directories: [URL]) -> AppAssets? {
            guard let executable else { return nil }
            let product = executable.deletingPathExtension().lastPathComponent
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

        /// To be removed with the fallback: the `Assets` folder of a resource bundle, in whichever layout the platform's SwiftPM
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
            return regularFile(named: name)
        }

        /// The high-resolution version of a plain image name, `logo@2x.png` for `logo.png`, if
        /// the folder has it. The page never asks for it by that name: only a native host, which
        /// hands the system both versions of an icon, reads it. The same rules for what's inside
        /// the folder apply.
        package func highResolutionFile(for name: String) -> URL? {
            guard AssetName.isPlain(name), ImageType(fileName: name) != nil,
                let dot = name.lastIndex(of: ".")
            else { return nil }
            return regularFile(named: String(name[..<dot]) + "@2x" + String(name[dot...]))
        }

        /// The regular file `name` names inside the folder, with links followed.
        private func regularFile(named name: String) -> URL? {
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
