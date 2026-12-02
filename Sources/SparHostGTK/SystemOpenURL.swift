// Handing a URL to the desktop on Linux, through GIO's default handler for it. Where the app is
// sandboxed, GIO falls back to the OpenURI portal, and the async call reports its error.

#if os(Linux)
    import CGtk
    import Foundation
    import SparNative

    extension OpenURLService {
        /// A service that opens URLs with GIO's default handler for their scheme.
        @MainActor
        package static func system() -> OpenURLService {
            OpenURLService { await GtkURIOpener.open($0) }
        }
    }

    /// Calls `g_app_info_launch_default_for_uri_async` and waits for its answer.
    @MainActor
    enum GtkURIOpener {
        /// Each call that's waiting for GIO, by the number its callback carries.
        private static var pending: [Int: CheckedContinuation<Bool, Never>] = [:]
        private static var nextNumber = 1

        /// Whether the desktop took `url`; a failure's message goes to the error output.
        static func open(_ url: URL) async -> Bool {
            let address = url.absoluteString
            return await withCheckedContinuation { done in
                let number = nextNumber
                nextNumber += 1
                pending[number] = done
                spar_open_uri_async(
                    address,
                    { _, result, data in
                        // Addresses, which are Sendable, into the main actor.
                        let number = Int(bitPattern: data)
                        let resultAddress = result.map { UInt(bitPattern: $0) }
                        MainActor.assumeIsolated {
                            GtkURIOpener.finish(number, resultAddress)
                        }
                    }, UnsafeMutableRawPointer(bitPattern: number))
            }
        }

        private static func finish(_ number: Int, _ resultAddress: UInt?) {
            guard let done = pending.removeValue(forKey: number) else { return }
            let message = spar_open_uri_finish(
                resultAddress.flatMap { UnsafeMutableRawPointer(bitPattern: $0) })
            if let message {
                StandardError.write(
                    "[Spar] warning: the desktop didn't open the URL: \(String(cString: message))\n"
                )
                g_free(message)
            }
            done.resume(returning: message == nil)
        }
    }
#endif
