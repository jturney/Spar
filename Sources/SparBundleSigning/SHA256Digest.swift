// SHA-256 for the rest of the package, which has Crypto here and nowhere else off Apple's platforms.

#if !os(WASI)
    import Crypto
    import Foundation

    /// The SHA-256 of bytes, for what the desktop hosts hash outside bundle signatures, such as a
    /// sign-in's PKCE challenge.
    package enum SHA256Digest {
        /// The digest of `data`.
        package static func of(_ data: Data) -> Data {
            Data(SHA256.hash(data: data))
        }
    }
#endif
