// The identifier a Linux desktop knows an app by.

#if !os(WASI)
    import Foundation

    /// The identifier a desktop host registers an app under on Linux.
    package enum ApplicationID {
        /// The app's identifier: in a Flatpak, the one it was packaged with (`FLATPAK_ID`), which
        /// names its desktop entry and icon, so the desktop shows its windows with them; anywhere
        /// else, one made from the app's name.
        package static func forApp(
            named name: String,
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> String {
            if let packaged = environment["FLATPAK_ID"], !packaged.isEmpty {
                return packaged
            }
            return "dev.spar.app." + name.filter { $0.isLetter || $0.isNumber }
        }

        /// Whether the app was packaged with its identifier, so an icon of that name is installed.
        package static func isPackaged(
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> Bool {
            environment["FLATPAK_ID"].map { !$0.isEmpty } ?? false
        }
    }
#endif
