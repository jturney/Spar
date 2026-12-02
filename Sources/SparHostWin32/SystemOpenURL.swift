// Handing a URL to Windows, which opens it in the user's default app for it.

#if os(Windows)
    import Foundation
    import SparNative
    import WinSDK

    extension OpenURLService {
        /// A service that opens URLs with `ShellExecuteW`.
        @MainActor
        package static func system() -> OpenURLService {
            OpenURLService { url in
                let result = url.absoluteString.withCString(encodedAs: UTF16.self) { address in
                    "open".withCString(encodedAs: UTF16.self) { verb in
                        ShellExecuteW(nil, verb, address, nil, nil, SW_SHOWNORMAL)
                    }
                }
                // ShellExecuteW answers a value above 32 on success, and an error code below.
                let code = Int(bitPattern: result)
                if code <= 32 {
                    StandardError.write(
                        "[Spar] warning: Windows didn't open the URL: ShellExecuteW answered \(code)\n"
                    )
                }
                return code > 32
            }
        }
    }
#endif
