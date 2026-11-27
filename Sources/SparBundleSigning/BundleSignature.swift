// A Spar bundle signature: how an extension bundle is sealed off Apple's platforms, where no OS
// code signature covers a folder. `signature.json` in the bundle lists every other file with
// its SHA-256, and holds an Ed25519 signature over that list, made with the publisher's key.
// Desktop only: the browser loads extensions by their modules' hashes instead.

#if !os(WASI)
    import Crypto
    import Foundation

    /// A bundle's `signature.json`: every file in the bundle but itself, by its path relative to the
    /// bundle with `/` between folders, with its SHA-256 in hex; and the Ed25519 signature over the
    /// list, base64.
    package struct BundleSignature: Codable, Equatable, Sendable {
        /// The format, so a later one can be told apart.
        package var version: Int
        package var files: [String: String]
        package var signature: String

        /// The file a bundle's signature is in.
        package static let fileName = "signature.json"

        /// The bytes the signature is over: a fixed first line, then one line per file, sorted by
        /// path: its SHA-256, two spaces, and its path.
        package static func signedBytes(files: [String: String]) -> Data {
            var text = "spar-bundle-signature-v1\n"
            for path in files.keys.sorted() {
                text += "\(files[path] ?? "")  \(path)\n"
            }
            return Data(text.utf8)
        }
    }

    /// Why a bundle can't be signed or isn't trusted.
    package enum BundleSigningError: Error, Equatable, CustomStringConvertible {
        case unreadable(String)
        case notARegularFile(String)
        case invalidKey

        package var description: String {
            switch self {
            case .unreadable(let path): "\(path) can't be read"
            case .notARegularFile(let path): "\(path) isn't a regular file"
            case .invalidKey: "the key isn't an Ed25519 key"
            }
        }
    }

    /// Signs and checks bundles.
    package enum BundleSigning {
        /// Every file in the bundle but its signature, with its SHA-256 in hex. A link, or anything
        /// else that isn't a regular file or a folder, is refused: the signature covers files'
        /// contents, and a link could point anywhere.
        package static func hashes(of bundle: URL) throws(BundleSigningError) -> [String: String] {
            var files: [String: String] = [:]
            try collect(bundle, prefix: "", into: &files)
            files[BundleSignature.fileName] = nil
            return files
        }

        /// Walks a folder, building each path itself rather than from what the file system
        /// reports, and never following a link.
        private static func collect(
            _ folder: URL, prefix: String, into files: inout [String: String]
        ) throws(BundleSigningError) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
            else {
                throw .unreadable(prefix.isEmpty ? folder.path : prefix)
            }
            for name in names.sorted() {
                let path = prefix.isEmpty ? name : "\(prefix)/\(name)"
                let url = folder.appendingPathComponent(name)
                // attributesOfItem doesn't follow links, so a link is seen as one.
                guard
                    let type = try? FileManager.default.attributesOfItem(atPath: url.path)[.type]
                        as? FileAttributeType
                else { throw .unreadable(path) }
                switch type {
                case .typeDirectory:
                    try collect(url, prefix: path, into: &files)
                case .typeRegular:
                    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                        throw .unreadable(path)
                    }
                    files[path] = SHA256.hash(data: data).map { String(format: "%02x", $0) }
                        .joined()
                default:
                    throw .notARegularFile(path)
                }
            }
        }

        /// Signs a bundle: writes its `signature.json` over every other file in it.
        package static func sign(
            _ bundle: URL, with key: Curve25519.Signing.PrivateKey
        ) throws -> BundleSignature {
            let files = try hashes(of: bundle)
            let signature = try key.signature(for: BundleSignature.signedBytes(files: files))
            let sealed = BundleSignature(
                version: 1, files: files, signature: signature.base64EncodedString())
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(sealed).write(
                to: bundle.appendingPathComponent(BundleSignature.fileName), options: .atomic)
            return sealed
        }

        /// Why the bundle isn't sealed by `key`, or `nil` when it is: its signature must be valid
        /// for its list, and the list must name exactly the files in the bundle, each with its
        /// contents' hash. Nothing in the bundle is interpreted before this passes.
        package static func problem(
            with bundle: URL, publicKey key: Curve25519.Signing.PublicKey
        ) -> String? {
            let file = bundle.appendingPathComponent(BundleSignature.fileName)
            guard let data = try? Data(contentsOf: file) else {
                return "isn't signed: it has no \(BundleSignature.fileName)"
            }
            guard let sealed = try? JSONDecoder().decode(BundleSignature.self, from: data),
                sealed.version == 1, let signature = Data(base64Encoded: sealed.signature)
            else { return "has a signature this app can't read" }
            guard
                key.isValidSignature(
                    signature, for: BundleSignature.signedBytes(files: sealed.files))
            else { return "isn't signed by this app's publisher" }
            let present: [String: String]
            do {
                present = try hashes(of: bundle)
            } catch {
                return "has an invalid signature: \(error)"
            }
            for path in present.keys.sorted() where sealed.files[path] == nil {
                return "has an invalid signature: \(path) was added after it was signed"
            }
            for path in sealed.files.keys.sorted() {
                guard let hash = present[path] else {
                    return "has an invalid signature: \(path) was removed after it was signed"
                }
                if hash != sealed.files[path] {
                    return "has an invalid signature: \(path) changed after it was signed"
                }
            }
            return nil
        }

        // MARK: Keys

        /// A public key from its base64 text, as `spar-sign keys` prints it.
        package static func publicKey(base64 text: String) throws(BundleSigningError)
            -> Curve25519.Signing.PublicKey
        {
            guard
                let data = Data(
                    base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                let key = try? Curve25519.Signing.PublicKey(rawRepresentation: data)
            else { throw .invalidKey }
            return key
        }

        /// A private key from its base64 text, as `spar-sign keys` writes it.
        package static func privateKey(base64 text: String) throws(BundleSigningError)
            -> Curve25519.Signing.PrivateKey
        {
            guard
                let data = Data(
                    base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data)
            else { throw .invalidKey }
            return key
        }
    }

    /// A publisher's public key, as a host holds it to check its extensions.
    package struct BundlePublicKey: Sendable {
        private let key: Curve25519.Signing.PublicKey

        /// The key from its base64 text, as `spar-sign keys` prints it.
        package init(base64 text: String) throws(BundleSigningError) {
            key = try BundleSigning.publicKey(base64: text)
        }

        /// Why the bundle isn't sealed by this key, or `nil` when it is.
        package func problem(with bundle: URL) -> String? {
            BundleSigning.problem(with: bundle, publicKey: key)
        }
    }
#endif
