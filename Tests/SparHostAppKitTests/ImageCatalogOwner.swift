#if os(macOS)
    import Testing

    /// Lets one test at a time own the process's image catalog.
    ///
    /// A `PageServer` made with an assets folder installs that folder's file sizes as
    /// `ImageAssetCatalog.lookup`, which is process-wide: an app has one folder, so its other
    /// servers don't replace it. Tests that make servers with folders of their own run in
    /// suites that run at the same time, so one's catalog could replace another's while it waits
    /// for its page. Tests that read image sizes through such a folder take this lock for their
    /// whole run, as every suite that installs a folder of its own must.
    actor ImageCatalogLock {
        static let shared = ImageCatalogLock()

        private var held = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func acquire() async {
            if held {
                await withCheckedContinuation { waiting.append($0) }
            } else {
                held = true
            }
        }

        func release() {
            if waiting.isEmpty {
                held = false
            } else {
                waiting.removeFirst().resume()
            }
        }
    }

    /// Runs each test it marks holding ``ImageCatalogLock``.
    struct OwnsImageCatalog: SuiteTrait, TestTrait, TestScoping {
        var isRecursive: Bool { true }

        func provideScope(
            for test: Test, testCase: Test.Case?,
            performing function: @Sendable () async throws -> Void
        ) async throws {
            // A suite is scoped around its tests, which are scoped on their own.
            guard testCase != nil else { return try await function() }
            await ImageCatalogLock.shared.acquire()
            do {
                try await function()
            } catch {
                await ImageCatalogLock.shared.release()
                throw error
            }
            await ImageCatalogLock.shared.release()
        }
    }

    extension Trait where Self == OwnsImageCatalog {
        /// The test, or each test of the suite, owns the image catalog while it runs.
        static var ownsImageCatalog: Self { Self() }
    }
#endif
