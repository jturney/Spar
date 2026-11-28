// The page and renderer assets every backend outside the browser's own Wasm build serves.

#if !os(WASI)
    import Foundation

    /// The `Web` folder of SparNative's resources: the pages, the renderer scripts, the
    /// stylesheets, the font and the plugin renderers that `npm run build` writes.
    package enum WebAssets {
        /// The folder, or `nil` if the app was packaged without it.
        package static var folder: URL? {
            Bundle.module.url(forResource: "Web", withExtension: nil)
        }
    }
#endif
