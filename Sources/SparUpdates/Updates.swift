// SparUpdates: software updates for a packaged macOS app, with Sparkle. Elsewhere, such as in
// the browser, its commands are empty.

import SparCore

#if os(macOS)
    import Foundation
    import Observation
    import Sparkle
#endif

/// The app menu's "Check for Updates…" command, for an app packaged with an update feed.
///
/// ```swift
/// WindowGroup("Field Stations") { ... }
///     .commands { UpdateCommands() }
/// ```
///
/// The feed and its EdDSA public key come from the app's `Info.plist` (`SUFeedURL` and
/// `SUPublicEDKey`), which `scripts/package-macos.sh --feed --ed-key` writes; see
/// `docs/packaging.md`. An app without them, such as one started with `swift run`, shows the
/// command disabled and never starts the updater.
public struct UpdateCommands: Commands {
    /// Creates the command.
    public init() {}

    /// The command after "About" in the app menu, on macOS; nothing elsewhere.
    public var body: some Commands {
        #if os(macOS)
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Updates.shared.checkForUpdates() }
                    .disabled(!Updates.shared.canCheckForUpdates)
            }
        #else
            EmptyCommands()
        #endif
    }
}

#if os(macOS)
    /// The app's updater, started the first time the command is shown, if the app has a feed.
    @MainActor
    @Observable
    package final class Updates {
        package static let shared = Updates(bundle: .main)

        /// Whether the updater can check now: the app has a feed, and no check is running.
        package private(set) var canCheckForUpdates = false

        @ObservationIgnored private let controller: SPUStandardUpdaterController?
        @ObservationIgnored private var observation: NSKeyValueObservation?

        /// Whether a bundle names an update feed and the key its updates are signed with.
        package nonisolated static func hasFeed(_ bundle: Bundle) -> Bool {
            bundle.object(forInfoDictionaryKey: "SUFeedURL") is String
                && bundle.object(forInfoDictionaryKey: "SUPublicEDKey") is String
        }

        package init(bundle: Bundle) {
            guard Self.hasFeed(bundle) else {
                controller = nil
                return
            }
            let controller = SPUStandardUpdaterController(
                startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
            self.controller = controller
            canCheckForUpdates = controller.updater.canCheckForUpdates
            observation = controller.updater.observe(\.canCheckForUpdates, options: [.new]) {
                [weak self] _, change in
                let canCheck = change.newValue ?? false
                Task { @MainActor in self?.canCheckForUpdates = canCheck }
            }
        }

        package func checkForUpdates() {
            controller?.checkForUpdates(nil)
        }
    }
#endif
