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

        /// Waiting past this, the holder is stuck: the waiter fails, naming it, rather than
        /// waiting out the job.
        static let patience: Duration = .seconds(120)

        struct Stuck: Error, CustomStringConvertible {
            let holder: String
            var description: String {
                "waited over two minutes for the image catalog, held by \(holder)"
            }
        }

        private var holder: String?
        private var waiting:
            [(id: Int, name: String, continuation: CheckedContinuation<Bool, Never>)] = []
        private var nextID = 0

        func acquire(as name: String) async throws {
            guard holder != nil else {
                holder = name
                return
            }
            let id = nextID
            nextID += 1
            let granted = await withCheckedContinuation { continuation in
                waiting.append((id, name, continuation))
                Task {
                    try? await Task.sleep(for: Self.patience)
                    self.expire(id)
                }
            }
            if !granted {
                throw Stuck(holder: holder ?? "no one")
            }
        }

        private func expire(_ id: Int) {
            guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
            waiting.remove(at: index).continuation.resume(returning: false)
        }

        func release() {
            if waiting.isEmpty {
                holder = nil
            } else {
                let next = waiting.removeFirst()
                holder = next.name
                next.continuation.resume(returning: true)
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
            try await ImageCatalogLock.shared.acquire(as: test.name)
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
